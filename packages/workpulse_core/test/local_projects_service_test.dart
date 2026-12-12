import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

const shop = Project(id: 'shop', name: 'shop', repo: RepoRef('acme', 'shop'));
const home = Project(id: 'home', name: 'home', repo: RepoRef('acme', 'home'));

LocalFolder folder(String path, {String? repo, String? root, bool compose = true, String? declared}) =>
    LocalFolder(
      path: path,
      composeFile: compose ? '$path/compose.yaml' : null,
      repoRoot: root,
      repo: repo == null ? null : RepoRef('acme', repo),
      declaredName: declared,
    );

/// `home` has its compose folder nested under a root without one.
final folders = [
  folder('/w/home', repo: 'home', root: '/w/home', compose: false),
  folder('/w/home/infra', repo: 'home', root: '/w/home'),
  folder('/w/shop', repo: 'shop', root: '/w/shop'),
  folder('/w/old/shop', repo: 'shop', root: '/w/old/shop'),
  folder('/w/scratch'),
];

void main() {
  late FakeWorkspaceSource source;
  late FakeRuntimeStore store;

  LocalProjectsService service() => LocalProjectsService(
    linked: FakeProjectRegistry(const [shop, home]),
    source: source,
    store: store,
    roots: () => const ['/w'],
  );

  setUp(() {
    source = FakeWorkspaceSource(folders);
    store = FakeRuntimeStore();
  });

  test('a nested compose folder belongs to its repo, whose folder is the root', () async {
    final s = await service().snapshot();
    final p = s.projects.singleWhere((p) => p.id == 'home');
    expect(p.localPath, '/w/home');
    expect(p.stacks.single.dir, '/w/home/infra');
    expect(p.stacks.single.label, 'infra');
    expect(p.composeProjects, ['infra']);
  });

  test('only one clone of a repo is used', () async {
    final s = await service().snapshot();
    expect(s.projects.first.stacks.map((x) => x.dir), ['/w/old/shop']);
    expect(s.others.map((f) => f.path), ['/w/scratch', '/w/shop']);
  });

  test('a folder keeps the name its containers or volumes already carry', () async {
    source.evidence = const ComposeEvidence(byDir: {'/w/home/infra': 'legacy-infra'});
    expect((await service().snapshot()).projects.last.composeProjects, ['legacy-infra']);

    source = FakeWorkspaceSource([folder('/w/my-shop', repo: 'shop', root: '/w/my-shop')]);
    source.evidence = const ComposeEvidence(withVolumes: {'shop'});
    store = FakeRuntimeStore();
    expect((await service().snapshot()).projects.first.composeProjects, ['shop']);
  });

  test('two folders with one name do not share a compose project', () async {
    source.folders = [folder('/w/home/infra', repo: 'home', root: '/w/home'), folder('/w/x/infra')];
    final s = service();
    await s.add('/w/x/infra');
    final snap = await s.snapshot();
    expect(snap.all.expand((p) => p.composeProjects), ['infra', 'infra-infra']);
  });

  test('add, hide, untick and restore survive a relaunch', () async {
    final s = service();
    expect(await s.add('/w/scratch'), isA<Ok<void, AppFailure>>());
    await s.hideProjects(['home']);
    await s.setTicked('/w/old/shop', false);

    final again = await service().snapshot();
    expect(again.localOnly.single.id, 'local:/w/scratch');
    expect(again.visible.map((p) => p.id), ['shop', 'local:/w/scratch']);
    expect(again.projects.first.hasLocalStack, isFalse);
    expect(again.projects.first.stacks, hasLength(1));

    final third = service();
    await third.restore(again.hidden.single.key);
    expect((await third.snapshot()).visible.map((p) => p.id), ['shop', 'home', 'local:/w/scratch']);
  });

  test('a chosen folder can be attached to a linked project', () async {
    final s = service();
    await s.add('/w/scratch', projectId: 'shop');
    final snap = await s.snapshot();
    expect(snap.projects.first.stacks.map((x) => x.dir), ['/w/old/shop', '/w/scratch']);
    expect(snap.localOnly, isEmpty);
  });

  test('adding a folder that does not exist fails', () async {
    expect(await service().add('/nope'), isA<Err<void, AppFailure>>());
  });

  test('a local-only project is still active after a relaunch', () async {
    final engine = FakeDockerEngine(running: const {});
    ProjectSwitchService switcher(LocalProjectsService local) => ProjectSwitchService(
      compose: FakeComposeRunner(engine),
      engine: engine,
      store: store,
      projects: () async => (await local.snapshot()).all,
    );
    engine.seed('scratch', [
      const ContainerInfo(
        id: 'c1',
        name: 'scratch-app-1',
        service: 'app',
        image: 'app',
        project: 'scratch',
        state: ContainerState.exited,
      ),
    ]);
    final first = service();
    await first.add('/w/scratch');
    final project = (await first.snapshot()).localOnly.single;
    expect(await switcher(first).activate(project), isA<Ok<void, AppFailure>>());

    final relaunched = switcher(service());
    await relaunched.recover();
    expect(relaunched.current, isA<SwitchActive>());
  });

  test('every ticked folder of a project starts and stops together', () async {
    const project = Project(
      id: 'shop',
      name: 'shop',
      stacks: [
        ComposeStack(dir: '/w/shop/api', composeFile: '/w/shop/api/compose.yaml', name: 'api'),
        ComposeStack(dir: '/w/shop/web', composeFile: '/w/shop/web/compose.yaml', name: 'web'),
        ComposeStack(dir: '/w/shop/qa', composeFile: '/w/shop/qa/compose.yaml', name: 'qa', enabled: false),
      ],
    );
    final engine = FakeDockerEngine(running: const {});
    for (final name in ['api', 'web', 'qa']) {
      engine.seed(name, [
        ContainerInfo(
          id: name,
          name: '$name-1',
          service: name,
          image: name,
          project: name,
          state: ContainerState.exited,
        ),
      ]);
    }
    final switcher = ProjectSwitchService(
      compose: FakeComposeRunner(engine),
      engine: engine,
      store: FakeRuntimeStore(),
      projects: () async => [project],
    );
    expect(await switcher.activate(project), isA<Ok<void, AppFailure>>());
    expect(await engine.watchRunningProjects().first, {'api', 'web'});
    expect(await switcher.stopActive(), isA<Ok<void, AppFailure>>());
    expect(await engine.watchRunningProjects().first, isEmpty);
  });

  test('a chosen clone replaces the other one and brings its nested folders', () async {
    source.folders = [...folders, folder('/w/old/shop/infra', repo: 'shop', root: '/w/old/shop')];
    final s = service();
    await s.add('/w/shop', projectId: 'shop');
    final p = (await s.snapshot()).projects.first;
    expect(p.localPath, '/w/shop');
    expect(p.stacks.map((x) => x.dir), ['/w/shop']);
  });

  test('only a name Docker shows in use is remembered', () async {
    source.evidence = const ComposeEvidence(withVolumes: {'infra'});
    await service().snapshot();
    expect(store.values[LocalProjectsService.key], contains('"names":{"/w/home/infra":"infra"}'));
  });
}
