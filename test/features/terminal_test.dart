import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/features/terminal/presentation/terminal_controller.dart';
import 'package:workpulse_core/workpulse_core.dart';
import 'package:xterm/xterm.dart' show TerminalKey;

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
    expect(find.descendant(of: api, matching: find.textContaining('connected')), findsOneWidget);

    await tester.tap(find.text('Disconnect'));
    await tester.pump();
    expect(find.text('PRODUCTION'), findsNothing);
    expect(find.text('No sessions open'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1)); // let pending fake timers finish
  });
}
