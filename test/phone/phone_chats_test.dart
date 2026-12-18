import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/platform/capabilities.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/router/router.dart';
import 'package:workpulse/core/router/routes.dart';
import 'package:workpulse/core/secure_storage.dart';
import 'package:workpulse/core/settings_store.dart';
import 'package:workpulse/features/agents/data/agent_relay.dart';
import 'package:workpulse/features/agents/relay_providers.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../helpers/pump_app.dart';

void main() {
  const phone = Size(390, 844);
  late MemoryRelayDrive drive;
  late AgentRelayHost host;
  late AgentRun run;
  final approved = <String>[];
  final replies = <String>[];

  setUp(() {
    drive = MemoryRelayDrive();
    approved.clear();
    replies.clear();
    final t0 = DateTime.now().subtract(const Duration(minutes: 5));
    run = AgentRun(
      id: 'run-1',
      projectId: 'nestofar',
      title: 'S3 uploads',
      roleId: 'dev',
      step: WorkflowStep.review,
      status: AgentRunStatus.waiting,
      gate: Gate.merge,
      prNumber: 71,
      createdAt: t0,
      updatedAt: t0,
    );
    final thread = AgentThread(
      id: 'thread-run-1',
      projectId: 'nestofar',
      kind: ThreadKind.task,
      title: 'S3 uploads',
      runId: 'run-1',
      updatedAt: t0,
    );
    host = AgentRelayHost(
      drive: drive,
      keyring: MemorySecureStore(),
      store: MemorySettingsStore(),
      desktopName: 'laptop',
      agents: RelayAgents(
        runs: () async => [run],
        threads: () async => [thread],
        messages: (_) async => [
          AgentMessage(
            id: 'm1',
            threadId: thread.id,
            from: 'reviewer',
            text: 'Ready to merge',
            createdAt: t0,
          ),
        ],
        approve: (r) async {
          approved.add(r.id);
          run = run.copyWith(status: AgentRunStatus.running, updatedAt: DateTime.now());
        },
        reject: (r, reason) async {},
        reply: (thread, text) async => replies.add(text),
      ),
    );
  });

  Future<ProviderContainer> openChats(WidgetTester tester, {FakeDeviceAuth? auth}) async {
    final c = await pumpApp(
      tester,
      size: phone,
      capabilities: Capabilities.android,
      overrides: [
        relayDriveProvider.overrideWithValue(drive),
        deviceAuthProvider.overrideWithValue(auth ?? FakeDeviceAuth()),
      ],
    );
    c.read(routerProvider).go(AppRoute.chats.path);
    await settle(tester);
    return c;
  }

  /// Runs the relay's async work (crypto, fake drive), then redraws.
  Future<void> desk(WidgetTester tester, Future<void> Function() f) async {
    await tester.runAsync(f);
    await settle(tester);
  }

  Future<void> refresh(WidgetTester tester, ProviderContainer c) =>
      desk(tester, () => c.read(relayViewProvider.notifier).refresh());

  testWidgets('phone: no desktop, then the approval code, then gates and chats', (tester) async {
    final auth = FakeDeviceAuth();
    final c = await openChats(tester, auth: auth);
    expect(find.text('No desktop shares its agents'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await desk(tester, () async {
      await host.save((await host.config()).copyWith(share: true, control: true));
      await host.tick();
    });
    await refresh(tester, c);
    expect(find.byKey(const Key('relay.code')), findsOneWidget);
    final code = c.read(relayViewProvider).value!.code;

    // The desktop sees the phone with the same code and approves it.
    await desk(tester, () async {
      await host.tick();
      final pending = (await host.config()).phones.single;
      expect(pending.code, code);
      await host.approve(pending.id);
      await host.tick();
    });
    await refresh(tester, c);
    expect(find.byKey(const Key('relay.banner')), findsOneWidget);
    expect(find.byKey(const Key('relay.gate.run-1')), findsOneWidget);
    expect(find.text('Merge the PR?'), findsOneWidget);
    expect(find.byKey(const Key('relay.open.thread-run-1')), findsOneWidget);
    expect(tester.takeException(), isNull);

    // A merge needs the fingerprint, then waits for the desktop.
    await tester.tap(find.byKey(const Key('relay.approve.run-1')));
    await desk(tester, () async {});
    expect(auth.asked, hasLength(1));
    expect(find.text('Sent, waiting for the desktop…'), findsOneWidget);

    await desk(tester, () async => host.tick());
    expect(approved, ['run-1']);
    await refresh(tester, c);
    expect(find.byKey(const Key('relay.gate.run-1')), findsNothing, reason: 'the run moved on');

    // A reply from the thread reaches the desktop chat.
    await tester.tap(find.byKey(const Key('relay.open.thread-run-1')));
    await settle(tester);
    expect(find.text('Ready to merge'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('relay.reply')), 'Thanks, ship it');
    await tester.pump();
    await tester.tap(find.byKey(const Key('relay.send')));
    await desk(tester, () async {});
    expect(find.text('Sending to the desktop…'), findsOneWidget);
    await desk(tester, () async => host.tick());
    expect(replies, ['Thanks, ship it']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone: control off is read only; a cancelled fingerprint sends nothing', (tester) async {
    final auth = FakeDeviceAuth(result: DeviceAuthResult.cancelled);
    final c = await openChats(tester, auth: auth);
    await desk(tester, () async {
      await host.save((await host.config()).copyWith(share: true));
      await host.tick();
    });
    await refresh(tester, c);
    await desk(tester, () async {
      await host.tick();
      await host.approve((await host.config()).phones.single.id);
      await host.tick();
    });
    await refresh(tester, c);
    expect(find.textContaining('read only'), findsOneWidget);
    expect(find.byKey(const Key('relay.approve.run-1')), findsNothing);

    await desk(tester, () async {
      await host.save((await host.config()).copyWith(control: true));
      await host.tick();
    });
    await refresh(tester, c);
    await tester.tap(find.byKey(const Key('relay.approve.run-1')));
    await desk(tester, () async {});
    expect(find.text('Not approved: the check was cancelled.'), findsOneWidget);
    expect(c.read(relayViewProvider).value!.pending, isEmpty);
  });

  testWidgets('desktop: Settings → Agents → Phones approves a phone by its code', (tester) async {
    final c = await pumpApp(
      tester,
      overrides: [agentsEnabledProvider.overrideWithValue(true), relayDriveProvider.overrideWithValue(drive)],
    );
    c.read(routerProvider).go(AppRoute.settings.path);
    await settle(tester);
    await tester.tap(find.byKey(const Key('settings.tab.agents')));
    await settle(tester);
    await tester.ensureVisible(find.byKey(const Key('relay.share')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('relay.share')));
    await settle(tester);
    expect(find.byKey(const Key('relay.noPhones')), findsOneWidget);

    // A phone signs in and publishes its file.
    final phoneClient = AgentRelayClient(
      drive: drive,
      keyring: MemorySecureStore(),
      store: MemorySettingsStore(),
      phoneName: 'Pixel',
    );
    final view = (await tester.runAsync(phoneClient.load))!;
    expect(view.approved, isFalse);
    await desk(tester, () async {
      final host = c.read(relayHostProvider)!;
      await host.tick();
      c.invalidate(relayHostControllerProvider);
    });
    await desk(tester, () async => c.read(relayHostControllerProvider.future));
    final approve = find.text('Approve ${view.code}');
    await tester.ensureVisible(approve);
    await tester.tap(approve);
    await desk(tester, () async => Future<void>.delayed(const Duration(milliseconds: 50)));
    expect(find.text('Approved'), findsOneWidget);
    expect((await tester.runAsync(phoneClient.load))!.approved, isTrue);
    expect(tester.takeException(), isNull);
  });
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 400));
  }
}
