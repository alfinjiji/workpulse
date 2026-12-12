import 'dart:typed_data';
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/features/terminal/presentation/terminal_controller.dart';
import 'package:workpulse_core/workpulse_core.dart';
import 'package:xterm/xterm.dart' show CellAttr, Terminal, TerminalKey;

import '../helpers/pump_app.dart';

String screen(TerminalTab t) => t.terminal.buffer.getText();

void main() {
  group('TerminalTabsController', () {
    late ProviderContainer c;
    setUp(() => c = ProviderContainer(overrides: [githubDemoProvider.overrideWithValue(true)]));
    tearDown(() => c.dispose());

    test('a container tab pipes keystrokes to the session and output back', () async {
      final tab = await c
          .read(terminalTabsProvider.notifier)
          .openContainer(Seed.containers(Seed.nestofar, running: true).first);
      await Future<void>.delayed(Duration.zero);
      expect(screen(tab), contains('root@nestofar-app:/app#'));
      tab.terminal.textInput('ls -la');
      tab.terminal.keyInput(TerminalKey.enter);
      await Future<void>.delayed(Duration.zero);
      expect(screen(tab), contains('fake: ls -la'));
    });

    test('opening the same container twice reuses the tab', () async {
      final ctl = c.read(terminalTabsProvider.notifier);
      final ctr = Seed.containers(Seed.nestofar, running: true).first;
      final a = await ctl.openContainer(ctr);
      final b = await ctl.openContainer(ctr);
      expect(identical(a, b), isTrue);
      expect(c.read(terminalTabsProvider).tabs, hasLength(1));
    });

    test('exit ends the session and marks the tab closed', () async {
      final tab = await c.read(terminalTabsProvider.notifier).openHost(Seed.nestofar);
      tab.terminal.textInput('exit');
      tab.terminal.keyInput(TerminalKey.enter);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(tab.status, TabStatus.closed);
      expect(screen(tab), contains('[session ended]'));
    });

    test('restarting a container reconnects its tab', () async {
      final ctl = c.read(terminalTabsProvider.notifier);
      final ctr = Seed.containers(Seed.nestofar, running: true).first;
      final tab = await ctl.openContainer(ctr);
      expect(await ctl.restartContainer(ctr), isNull);
      await Future<void>.delayed(Duration.zero);
      expect(tab.status, TabStatus.open);
      expect(screen(tab), contains('[container restarted · reconnecting…]'));
      tab.terminal.textInput('pwd');
      tab.terminal.keyInput(TerminalKey.enter);
      await Future<void>.delayed(Duration.zero);
      expect(screen(tab), contains('fake: pwd'));
    });

    test('a container started outside WorkPulse reconnects its tab', () async {
      final ctl = c.read(terminalTabsProvider.notifier);
      final ctr = Seed.containers(Seed.nestofar, running: true).first;
      final tab = await ctl.openContainer(ctr);
      final before = tab.connectedAt;
      (c.read(dockerEngineProvider) as FakeDockerEngine).emit(
        DockerEvent(
          kind: DockerEventKind.start,
          containerId: ctr.id,
          containerName: ctr.name,
          project: ctr.project,
          at: DateTime.now().add(const Duration(seconds: 1)),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(tab.connectedAt.isAfter(before), isTrue);
      expect(screen(tab), contains('reconnecting'));
      expect(ctl.liveCount, 1);
    });

    test('close and next', () async {
      final ctl = c.read(terminalTabsProvider.notifier);
      final a = await ctl.openHost(Seed.nestofar);
      final b = await ctl.openSsh(Seed.servers().first);
      expect(c.read(terminalTabsProvider).active, b);
      ctl.next();
      expect(c.read(terminalTabsProvider).active, a);
      await ctl.close(a.id);
      expect(c.read(terminalTabsProvider).tabs, [b]);
      expect(b.isProd, isTrue);
    });
  });

  testWidgets('empty state opens a host shell; tabs survive navigation', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byKey(const Key('nav.terminal')));
    await tester.pump();
    expect(find.text('No sessions open'), findsOneWidget);

    await tester.tap(find.text('Host shell in nestofar'));
    await tester.pump();
    await tester.pump();
    expect(find.text('host · ~/projects/nestofar'), findsOneWidget);

    await tester.tap(find.byKey(const Key('nav.board')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('nav.terminal')));
    await tester.pump();
    expect(find.text('host · ~/projects/nestofar'), findsOneWidget);
    expect(find.text('No sessions open'), findsNothing);
  });

  testWidgets('the + menu opens a host shell in any project, not just the selected one', (tester) async {
    final container = await pumpApp(tester);
    await tester.tap(find.byKey(const Key('nav.terminal')));
    await tester.pump();
    await tester.tap(find.text('Host shell in nestofar'));
    await tester.pump();
    await tester.pump();

    await tester.tap(find.byKey(const Key('terminal.new')));
    await tester.pumpAndSettle();
    expect(find.text('AMIP'), findsOneWidget); // every project has a section
    await tester.tap(find.byKey(const Key('terminal.new.amip')));
    await tester.pumpAndSettle();
    expect(find.text('host · ~/projects/amip'), findsOneWidget);
    expect(container.read(selectedProjectProvider), 'nestofar'); // selection unchanged
  });

  test('private SGR sequences no longer underline the terminal', () {
    const output = '\x1b[>4;2mplain';
    bool underlined(String text) {
      final terminal = Terminal()..write(text);
      final flags = terminal.buffer.lines[0].getAttributes(0);
      return flags & CellAttr.underline != 0;
    }

    expect(underlined(output), isTrue, reason: 'xterm itself still misreads it');
    expect(underlined(PrivateSgrFilter().add(output)), isFalse);
  });

  testWidgets('a project without a folder asks for one instead of opening home', (tester) async {
    await pumpApp(
      tester,
      overrides: [
        localProjectsProvider.overrideWithValue(const [Project(id: 'nestofar', name: 'nestofar')]),
      ],
    );
    await tester.tap(find.byKey(const Key('nav.terminal')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set folder for nestofar…'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('add.path')), findsOneWidget);
  });

  testWidgets('connecting to a prod server shows the red PRODUCTION banner', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byKey(const Key('nav.terminal')));
    await tester.pumpAndSettle();
    final api = find.byKey(const Key('server.nestofar-api-1'));
    await tester.tap(find.descendant(of: api, matching: find.text('Connect')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connect to prod')); // prod asks first (task 05)
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400)); // dialog fades out

    expect(find.text('PROD · api-1'), findsOneWidget);
    expect(find.byKey(const Key('terminal.sshBanner')), findsOneWidget);
    expect(find.text('PRODUCTION'), findsOneWidget);
    expect(find.text('deploy@api-1.nestofar.com:22'), findsOneWidget);
    expect(find.textContaining('read-only by default'), findsOneWidget);
    expect(find.descendant(of: api, matching: find.textContaining('connected')), findsOneWidget);

    await tester.tap(find.text('Disconnect'));
    await tester.pump();
    expect(find.text('PRODUCTION'), findsNothing);
    expect(find.text('No sessions open'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1)); // let pending fake timers finish
  });

  group('SSH reconnect', () {
    late ProviderContainer c;
    late _DroppingConnector ssh;
    setUp(() {
      ssh = _DroppingConnector();
      c = ProviderContainer(
        overrides: [
          githubDemoProvider.overrideWithValue(true),
          sshConnectorProvider.overrideWithValue(ssh),
          sshRetryDelaysProvider.overrideWithValue(const [Duration.zero, Duration.zero]),
        ],
      );
    });
    tearDown(() => c.dispose());

    ServerProfile server(VaultEnv env) =>
        Seed.servers().firstWhere((s) => s.env == env, orElse: () => Seed.servers().first);

    test('a dropped staging connection reconnects on its own', () async {
      final s = server(VaultEnv.staging);
      expect(s.isProd, isFalse);
      final tab = await c.read(terminalTabsProvider.notifier).openSsh(s);
      ssh.sessions.last.drop();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ssh.opened, 2);
      expect(tab.status, TabStatus.open);
      expect(screen(tab), contains('[connection lost]'));
    });

    test('a dropped prod connection waits for Reconnect', () async {
      final s = server(VaultEnv.prod);
      expect(s.isProd, isTrue);
      final ctl = c.read(terminalTabsProvider.notifier);
      final tab = await ctl.openSsh(s);
      ssh.sessions.last.drop();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ssh.opened, 1);
      expect(tab.connectionLost, isTrue);
      expect(tab.status, TabStatus.closed);
      expect(await ctl.reconnect(tab.id), isTrue);
      expect(ssh.opened, 2);
      expect(tab.status, TabStatus.open);
      expect(tab.connectionLost, isFalse);
    });

    test('auto-reconnect gives up after the retries', () async {
      final tab = await c.read(terminalTabsProvider.notifier).openSsh(server(VaultEnv.staging));
      ssh.fail = true;
      ssh.sessions.last.drop();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ssh.opened, 3); // first open + 2 retries
      expect(screen(tab), contains('gave up'));
      expect(tab.connectionLost, isTrue);
    });
  });
}

class _DroppableSession implements TerminalSession {
  final _out = StreamController<Uint8List>.broadcast();
  final _exit = Completer<int>();
  void drop() => _exit.complete(kConnectionLost);
  @override
  Stream<Uint8List> get output => _out.stream;
  @override
  Future<int> get exitCode => _exit.future;
  @override
  void write(Uint8List input) {}
  @override
  void resize(int cols, int rows) {}
  @override
  Future<void> close() async {
    if (!_exit.isCompleted) _exit.complete(0);
  }
}

class _DroppingConnector implements SshConnector {
  final sessions = <_DroppableSession>[];
  var opened = 0;
  var fail = false;
  @override
  Future<AppResult<TerminalSession>> open(ServerProfile server) async {
    opened++;
    if (fail) return const Err(SshFailure('host unreachable'));
    final s = _DroppableSession();
    sessions.add(s);
    return Ok(s);
  }

  @override
  Future<AppResult<SshExecResult>> exec(
    ServerProfile server,
    String command, {
    Duration timeout = const Duration(seconds: 20),
    List<int>? stdin,
  }) async => const Err(SshFailure('not used'));

  @override
  Future<AppResult<HostKey>> probe(String host, int port) async =>
      const Ok(HostKey(type: 'ssh-ed25519', fingerprint: 'SHA256:x'));

  @override
  Future<AppResult<HostKey>> test(ServerProfile server, String secret) => probe(server.host, server.port);
}
