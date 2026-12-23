import 'dart:convert';

import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

const a = Project(id: 'alpha', name: 'alpha', localPath: '/w/alpha', composeFile: '/w/alpha/compose.yaml');
const b = Project(id: 'beta', name: 'beta', localPath: '/w/beta', composeFile: '/w/beta/compose.yaml');
const noStack = Project(id: 'gamma', name: 'gamma');
const c = Project(id: 'delta', name: 'delta', localPath: '/w/delta', composeFile: '/w/delta/compose.yaml');

/// Compose runner over [FakeDockerEngine] that can fail or leave a stack half up.
class _Compose implements ComposeRunner {
  _Compose(this.engine);
  final FakeDockerEngine engine;
  final calls = <String>[];
  final failDown = <String>{};
  final failUp = <String>{};

  /// `up` succeeds but the containers never reach running.
  final stuck = <String>{};

  @override
  Stream<String> get output => const Stream.empty();

  @override
  Future<AppResult<void>> up(Project p) async {
    calls.add('up ${p.id}');
    if (failUp.contains(p.id)) return const Err(DockerFailure('up failed'));
    if (!stuck.contains(p.id)) engine.setProjectRunning(p.composeProject, true);
    return const Ok(null);
  }

  @override
  Future<AppResult<void>> down(Project p) async {
    calls.add('down ${p.id}');
    if (failDown.contains(p.id)) return const Err(DockerFailure('down failed'));
    // Like the real command, finishing takes at least a turn of the event loop.
    await Future<void>.delayed(Duration.zero);
    engine.setProjectRunning(p.composeProject, false);
    return const Ok(null);
  }
}

FakeDockerEngine _engine({Set<String> running = const {}, FakeDockerEngine? engine}) {
  final e = engine ?? FakeDockerEngine(running: const {});
  // One container per project; `setProjectRunning` flips its state.
  for (final p in [a, b, c]) {
    e.seed(p.composeProject, [
      ContainerInfo(
        id: '${p.id}-1',
        name: '${p.id}-app-1',
        service: 'app',
        image: 'busybox',
        project: p.composeProject,
        state: ContainerState.exited,
      ),
    ]);
    if (running.contains(p.id)) e.setProjectRunning(p.composeProject, true);
  }
  return e;
}

/// The first [blips] container reads come back empty, as the real engine's
/// polls do when a request to the daemon fails.
class _BlipEngine extends FakeDockerEngine {
  _BlipEngine(this.blips) : super(running: const {});
  int blips;

  @override
  Stream<List<ContainerInfo>> watchProject(String composeProject) =>
      blips-- > 0 ? Stream.value(const []) : super.watchProject(composeProject);
}

void main() {
  late FakeDockerEngine engine;
  late _Compose compose;
  late FakeRuntimeStore store;
  late ProjectSwitchService svc;

  ProjectSwitchService make({
    Set<String> running = const {},
    List<Project> projects = const [a, b, noStack],
    FakeDockerEngine? base,
    Future<Set<String>> Function()? hosted,
  }) {
    engine = _engine(running: running, engine: base);
    compose = _Compose(engine);
    return svc = ProjectSwitchService(
      compose: compose,
      engine: engine,
      store: store,
      projects: () async => projects,
      startTimeout: () => const Duration(milliseconds: 50),
      hosted: hosted,
    );
  }

  Future<Set<String>> running() => engine.watchRunningProjects().first;

  setUp(() => store = FakeRuntimeStore());

  test('switching downs the old stack before the new one comes up', () async {
    make();
    expect(await svc.activate(a), isA<Ok<void, AppFailure>>());
    expect(svc.current, isA<SwitchActive>());
    await svc.activate(b);
    expect(compose.calls, ['up alpha', 'down alpha', 'up beta']);
    expect(await running(), {'beta'});
    expect(store.values, {ProjectSwitchService.activeKey: 'beta', ProjectSwitchService.lastKey: 'beta'});
  });

  test('a second switch while one runs is rejected', () async {
    make();
    final first = svc.activate(a);
    expect((await svc.activate(b)).errorOrNull, isA<ConflictFailure>());
    await first;
  });

  test('a project without a compose file is refused', () async {
    make();
    expect((await svc.activate(noStack)).errorOrNull, isA<NotFoundFailure>());
    expect(compose.calls, isEmpty);
  });

  test('a failed down marks the old project failed and never starts the new one', () async {
    make();
    await svc.activate(a);
    compose.failDown.add('alpha');
    expect((await svc.activate(b)).errorOrNull, isA<DockerFailure>());
    expect(compose.calls, isNot(contains('up beta')));
    expect((svc.current as SwitchFailed).project, a);
    expect(store.values.containsKey(ProjectSwitchService.switchKey), isFalse);
  });

  test('a failed up is reported and the next switch still downs that stack', () async {
    make();
    compose.failUp.add('alpha');
    expect((await svc.activate(a)).errorOrNull, isA<DockerFailure>());
    expect((svc.current as SwitchFailed).project, a);
    await svc.activate(b);
    expect(compose.calls, ['up alpha', 'down alpha', 'up beta']);
  });

  test('containers that never all run time out as failed', () async {
    make();
    compose.stuck.add('alpha');
    final r = await svc.activate(a);
    expect(r.errorOrNull, isA<DockerFailure>());
    expect(svc.current, isA<SwitchFailed>());
  });

  test('stopActive downs the stack and goes idle', () async {
    make();
    await svc.activate(a);
    await svc.stopActive();
    expect(svc.current, isA<SwitchIdle>());
    expect(await running(), isEmpty);
    expect(store.values[ProjectSwitchService.lastKey], 'alpha');
  });

  test('stopActive reports Stopping (with progress) before Idle', () async {
    make();
    await svc.activate(a);
    final states = <SwitchState>[];
    final sub = svc.state.listen(states.add);
    await Future<void>.delayed(Duration.zero); // subscribed, as the UI is long before Down
    await svc.stopActive();
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();

    final stopping = states.whereType<SwitchStopping>().toList();
    expect(stopping, isNotEmpty);
    expect(stopping.every((s) => s.from == a && s.to == null), isTrue);
    expect(stopping.last.total, 1);
    expect(states.last, isA<SwitchIdle>());
    expect(states.indexOf(stopping.first), lessThan(states.length - 1));
  });

  test('a failed stopActive leaves the project failed, not stopping', () async {
    make();
    await svc.activate(a);
    compose.failDown.add('alpha');
    expect((await svc.stopActive()).isOk, isFalse);
    expect(svc.current, isA<SwitchFailed>());
  });

  test('stopOthers stops every stack except the active one', () async {
    make(running: {'beta'});
    await svc.activate(a);
    await svc.stopOthers();
    expect(await running(), {'alpha'});
  });

  test('stopOthers retries when a container read comes back empty', () async {
    make(running: {'beta'}, base: _BlipEngine(0));
    await svc.activate(a);
    (engine as _BlipEngine).blips = 1;
    expect((await svc.stopOthers()).isOk, isTrue);
    expect(await running(), {'alpha'});
  });

  test('stopOthers reports a stack it could not stop', () async {
    make(running: {'beta'}, base: _BlipEngine(0));
    await svc.activate(a);
    (engine as _BlipEngine).blips = 99;
    final r = await svc.stopOthers();
    expect(r.errorOrNull?.message, 'Still running: beta');
  });

  group('hosted apps', () {
    const app = Project(
      id: 'social-connector',
      name: 'social-connector',
      localPath: '/w/s',
      composeFile: '/w/s/compose.yaml',
    );

    void seedApp() {
      engine.seed('social-connector', [
        const ContainerInfo(
          id: 's-1',
          name: 's-app-1',
          service: 'app',
          image: 'busybox',
          project: 'social-connector',
          state: ContainerState.exited,
        ),
      ]);
      engine.setProjectRunning('social-connector', true);
    }

    test('stopOthers leaves them running', () async {
      make(running: {'beta'});
      seedApp();
      await svc.activate(a);
      expect((await svc.stopOthers()).isOk, isTrue);
      expect(await running(), {'alpha', 'social-connector'});
    });

    test('switching away from one does not down it', () async {
      make(projects: [a, app]);
      seedApp();
      await svc.activate(app);
      expect((await svc.activate(a)).isOk, isTrue);
      expect(compose.calls, isNot(contains('down social-connector')));
      expect(await running(), {'alpha', 'social-connector'});
    });

    test('Down on the hosted project itself still stops it', () async {
      make(projects: [a, app]);
      await svc.activate(app);
      await svc.stopActive();
      expect(compose.calls, contains('down social-connector'));
    });
  });

  test('an installed hosted app is also left running', () async {
    make(running: {'beta'}, hosted: () async => {'beta'});
    await svc.activate(a);
    expect((await svc.stopOthers()).isOk, isTrue);
    expect(await running(), {'alpha', 'beta'});
  });

  group('recover', () {
    test('picks up a stack that is still running', () async {
      store.values[ProjectSwitchService.activeKey] = 'alpha';
      make(running: {'alpha'});
      await svc.recover();
      expect((svc.current as SwitchActive).project, a);
    });

    test('forgets an active project whose stack is gone', () async {
      store.values[ProjectSwitchService.activeKey] = 'alpha';
      make();
      await svc.recover();
      expect(svc.current, isA<SwitchIdle>());
      expect(store.values, isEmpty);
    });

    test('finishes a switch killed before the old stack went down', () async {
      store.values[ProjectSwitchService.switchKey] = jsonEncode({'from': 'alpha', 'to': 'beta'});
      make(running: {'alpha'});
      await svc.recover();
      expect(compose.calls, ['down alpha', 'up beta']);
      expect(await running(), {'beta'});
      expect(store.values.containsKey(ProjectSwitchService.switchKey), isFalse);
    });

    test('finishes a switch killed between down and up', () async {
      store.values[ProjectSwitchService.switchKey] = jsonEncode({'from': 'alpha', 'to': 'beta'});
      make();
      await svc.recover();
      expect(await running(), {'beta'});
      expect((svc.current as SwitchActive).project, b);
    });

    test('rolls back to the old project when the target is gone', () async {
      store.values[ProjectSwitchService.switchKey] = jsonEncode({'from': 'alpha', 'to': 'beta'});
      make(projects: const [a]);
      await svc.recover();
      expect(compose.calls, ['up alpha']);
      expect((svc.current as SwitchActive).project, a);
    });

    test('drops an unreadable marker', () async {
      store.values[ProjectSwitchService.switchKey] = 'not json';
      make();
      await svc.recover();
      expect(svc.current, isA<SwitchIdle>());
      expect(store.values, isEmpty);
    });
  });

  group('combined project', () {
    final fe = a.copyWith(group: () => 'Duo');
    final be = b.copyWith(group: () => 'Duo');

    test('starting one repo brings up every repo; switching away downs them all', () async {
      make(projects: [fe, be, c]);
      expect((await svc.activate(be)).isOk, isTrue);
      expect(compose.calls, ['up beta', 'up alpha']);
      expect(await running(), {'alpha', 'beta'});
      final s = svc.current as SwitchActive;
      expect(s.project.id, 'beta');
      expect([for (final p in s.also) p.id], ['alpha']);

      // Starting the other repo of it is a no-op; Stop others keeps both.
      await svc.activate(fe);
      expect(compose.calls, hasLength(2));
      engine.setProjectRunning(c.composeProject, true); // outside WorkPulse
      expect((await svc.stopOthers()).isOk, isTrue);
      expect(await running(), {'alpha', 'beta'});

      await svc.activate(c);
      expect(compose.calls.skip(2), ['down beta', 'down alpha', 'up delta']);
      expect(await running(), {'delta'});

      await svc.activate(fe);
      await svc.stopActive();
      expect(await running(), isEmpty);
      expect(svc.current, isA<SwitchIdle>());
    });

    test('after a restart the running combined project is picked up whole', () async {
      make(projects: [fe, be, c], running: {'alpha', 'beta'});
      await store.write(ProjectSwitchService.activeKey, 'alpha');
      await svc.recover();
      expect(svc.current.stack.map((p) => p.id), ['alpha', 'beta']);
      expect((await svc.stopOthers()).isOk, isTrue);
      expect(await running(), {'alpha', 'beta'});
    });
  });
}
