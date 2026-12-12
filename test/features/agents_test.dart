import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse/core/app_settings.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/router/router.dart';
import 'package:workpulse/core/router/routes.dart';
import 'package:workpulse/core/settings_store.dart';
import 'package:workpulse/core/widgets/agent_avatar.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../helpers/pump_app.dart';

void main() {
  String location(ProviderContainer c) => c.read(routerProvider).state.uri.path;

  /// The app with Agents (beta) on and fresh agent fakes the test can read.
  Future<(ProviderContainer, FakeAgentRunRepo, FakeAgentChatRepo, FakeGitHubBoardRepo)> pumpAgents(
    WidgetTester tester, {
    MemorySettingsStore? settings,
  }) async {
    final runs = FakeAgentRunRepo();
    final chat = FakeAgentChatRepo();
    final board = FakeGitHubBoardRepo();
    final c = await pumpApp(
      tester,
      settings: settings,
      overrides: [
        agentsEnabledProvider.overrideWithValue(true),
        agentRunRepoProvider.overrideWithValue(runs),
        agentChatRepoProvider.overrideWithValue(chat),
        boardRepoProvider.overrideWithValue(board),
      ],
    );
    return (c, runs, chat, board);
  }

  Future<void> go(WidgetTester tester, ProviderContainer c, AppRoute r) async {
    c.read(routerProvider).go(r.path);
    await tester.pumpAndSettle();
  }

  /// Lets the fakes' zero-length timers run, then redraws.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
    }
  }

  group('flag off (the default)', () {
    testWidgets('no agent screens, routes or board controls', (tester) async {
      final c = await pumpApp(tester);
      expect(find.byKey(const Key('nav.agents')), findsNothing);
      expect(find.byKey(const Key('nav.chats')), findsNothing);
      expect(find.byKey(const Key('board.askRequirement')), findsNothing);
      expect(find.byKey(const Key('board.autoPick')), findsNothing);
      expect(find.byKey(const Key('board.addRequirement')), findsNothing);
      expect(find.byTooltip('Assign agent'), findsNothing);

      for (final r in [AppRoute.agents, AppRoute.chats, AppRoute.requirement]) {
        await go(tester, c, r);
        expect(location(c), AppRoute.board.path, reason: r.path);
      }
    });

    testWidgets('turning it on in Settings shows Agents and Chats and is saved', (tester) async {
      final store = MemorySettingsStore();
      await pumpApp(tester, settings: store);
      await tester.tap(find.byKey(const Key('nav.settings')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings.tab.updates')));
      await tester.pumpAndSettle();
      final toggle = find.byKey(const Key('switch.Agents beta'));
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('nav.agents')), findsOneWidget);
      expect(find.byKey(const Key('nav.chats')), findsOneWidget);
      expect(find.byKey(const Key('settings.tab.agents')), findsOneWidget);
      expect(AppSettings.fromJson(store.values[AppSettingsController.key]).agentsEnabled, isTrue);
    });
  });

  group('flag on', () {
    testWidgets('sidebar badge counts runs waiting for the user', (tester) async {
      final (_, runs, _, _) = await pumpAgents(tester);
      await settle(tester);
      final waiting = runs.all.where((r) => r.status == AgentRunStatus.waiting).length;
      expect(waiting, 2);
      expect(
        find.descendant(of: find.byKey(const Key('sidebar.agentsBadge')), matching: find.text('$waiting')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('sidebar.chatsBadge')), findsOneWidget);
    });

    testWidgets('Agents page: team sorted by urgency, and the tabs switch', (tester) async {
      final (c, _, _, _) = await pumpAgents(tester);
      await go(tester, c, AppRoute.agents);
      await settle(tester);
      expect(find.text('Team · 7 agents'), findsOneWidget);
      // The architect waits at the plan gate: its card offers Review first.
      expect(find.byKey(const Key('agentCard.arch.action')), findsOneWidget);
      expect(find.byKey(const Key('agentCard.ops')), findsOneWidget);

      await tester.tap(find.byKey(const Key('agents.tab.queue')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('queue.run-62')), findsOneWidget);
      expect(find.text('Team · 7 agents'), findsNothing);

      await tester.tap(find.byKey(const Key('agents.tab.lessons')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('lesson.lesson-1.edit')), findsOneWidget);

      await tester.tap(find.byKey(const Key('agents.tab.ledger')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ledger.run-59')), findsOneWidget);
    });

    testWidgets('Chats: filters and switching threads', (tester) async {
      final (c, _, _, _) = await pumpAgents(tester);
      await go(tester, c, AppRoute.chats);
      await settle(tester);
      expect(find.byKey(const Key('thread.thread-62')), findsOneWidget);

      await tester.tap(find.byKey(const Key('chats.filter.needsYou')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('thread.thread-62')), findsNothing);
      expect(find.byKey(const Key('thread.thread-64')), findsOneWidget);

      await tester.tap(find.byKey(const Key('chats.filter.tasks')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('thread.thread-req-1')), findsNothing);
      await tester.tap(find.byKey(const Key('thread.thread-62')));
      await settle(tester);
      expect(tester.widget<Text>(find.byKey(const Key('chats.title'))).data, 'Face-grouping job queue');
      expect(find.byKey(const Key('chats.gateBar')), findsNothing);
    });

    testWidgets('approving the plan in its thread moves the run on', (tester) async {
      final (c, runs, _, _) = await pumpAgents(tester);
      await go(tester, c, AppRoute.chats);
      await settle(tester);
      await tester.tap(find.byKey(const Key('thread.thread-64')));
      await settle(tester);
      expect(find.byKey(const Key('chats.gateBar')), findsOneWidget);

      await tester.tap(find.byKey(const Key('chats.approve')));
      await settle(tester);
      final run = runs.all.firstWhere((r) => r.id == 'run-64');
      expect(run.status, AgentRunStatus.queued);
      expect(run.step, WorkflowStep.design, reason: 'a UI task designs before coding');
      expect(find.byKey(const Key('chats.gateBar')), findsNothing);
      expect(find.text('You approved the plan'), findsWidgets);
      // The run loop gets the transition to carry out its effects.
      final loop = c.read(agentLoopProvider) as FakeAgentLoop;
      expect(loop.handled.single.run.id, 'run-64');
    });

    testWidgets('requesting changes sends the feedback back to planning', (tester) async {
      final (c, runs, _, _) = await pumpAgents(tester);
      await go(tester, c, AppRoute.chats);
      await settle(tester);
      await tester.tap(find.byKey(const Key('thread.thread-64')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('chats.reject')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(find.byKey(const Key('reject.reason')), 'Lazy-load the QR library');
      await tester.pump();
      await tester.tap(find.byKey(const Key('reject.send')));
      await settle(tester);
      final run = runs.all.firstWhere((r) => r.id == 'run-64');
      expect(
        (run.step, run.status, run.feedback),
        (WorkflowStep.plan, AgentRunStatus.queued, 'Lazy-load the QR library'),
      );
    });

    testWidgets('board: cards show their agent run and open the run drawer', (tester) async {
      await pumpAgents(tester);
      await settle(tester);
      expect(find.byKey(const Key('board.askRequirement')), findsOneWidget);
      final strip = find.byKey(const Key('card.agent.nestofar-64'));
      expect(strip, findsOneWidget);
      await tester.ensureVisible(strip);
      await tester.tap(strip);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('runDrawer')), findsOneWidget);
      expect(find.byKey(const Key('runDrawer.approve')), findsOneWidget);
      expect(find.text('Approve plan'), findsWidgets);
      expect(find.byKey(const Key('runDrawer.log')), findsNothing, reason: 'nothing streamed yet');
    });

    testWidgets('the run drawer shows what a running agent streams', (tester) async {
      await pumpAgents(tester);
      await settle(tester);
      final strip = find.byKey(const Key('card.agent.nestofar-62'));
      await tester.ensureVisible(strip);
      await tester.tap(strip);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('runDrawer.log')), findsOneWidget);
      expect(find.text('Edit · face_queue.ts'), findsOneWidget);
      expect(find.text('Reusing the thumbnail queue: same retry and back-off.'), findsOneWidget);
    });

    testWidgets('Assign agent adds the agent label and starts a run', (tester) async {
      final (_, runs, _, board) = await pumpAgents(tester);
      await settle(tester);
      await tester.tap(find.byKey(const Key('card.assign.nestofar-61')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('assign.dev')));
      await settle(tester);

      final item = (await tester.runAsync(() => board.watchBoard('nestofar').first))!.items
          .firstWhere((i) => i.number == 61);
      expect(item.labels, containsAll(['backend', 'agent:dev']));
      final run = runs.all.firstWhere((r) => r.issueNumber == 61);
      expect((run.roleId, run.step), ('dev', WorkflowStep.plan));
      expect(find.byKey(const Key('card.agent.nestofar-61')), findsOneWidget);
    });

    testWidgets('the Backlog auto-pick switch is saved per project', (tester) async {
      final store = MemorySettingsStore();
      final (c, _, _, _) = await pumpAgents(tester, settings: store);
      await settle(tester);
      await tester.tap(find.byKey(const Key('board.autoPick')));
      await tester.pumpAndSettle();
      final saved = AppSettings.fromJson(store.values[AppSettingsController.key]);
      expect(saved.agentSettingsFor('nestofar').autoPick, isTrue);
      expect(saved.agentSettingsFor('core-be').autoPick, isFalse);
      expect(c.read(appSettingsProvider).agentSettingsFor('nestofar').autoPick, isTrue);
    });

    testWidgets('requirement chat: describe, answer, approve creates a spec:approved issue', (tester) async {
      final (c, runs, _, board) = await pumpAgents(tester);
      await tester.tap(find.byKey(const Key('board.askRequirement')));
      await settle(tester);
      expect(location(c), AppRoute.requirement.path);
      expect(find.byKey(const Key('req.step.0')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('req.input')), 'Export invoices as CSV');
      await tester.pump();
      await tester.tap(find.byKey(const Key('req.send')));
      await settle(tester);
      expect(find.text('Who can use it?'), findsOneWidget);
      final approve = find.byKey(const Key('req.approve'));
      expect(tester.widget<ButtonStyleButton>(approve).enabled, isFalse);

      await tester.tap(find.byKey(const Key('req.option.Everyone')));
      await tester.tap(find.byKey(const Key('req.option.Medium (M)')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('req.send')));
      await settle(tester);
      expect(find.text('Draft · 6 of 6'), findsOneWidget);
      expect(tester.widget<ButtonStyleButton>(approve).enabled, isTrue);

      await tester.tap(approve);
      await settle(tester);
      expect(find.byKey(const Key('req.created')), findsOneWidget);
      final items = (await tester.runAsync(() => board.watchBoard('nestofar').first))!.items;
      final issue = items.firstWhere((i) => i.title == 'Export invoices as CSV');
      expect(issue.labels, contains('spec:approved'));
      expect(issue.statusOptionId, 'todo');
      expect(issue.body, contains('## Acceptance criteria'));
      final run = runs.all.firstWhere((r) => r.issueNumber == issue.number);
      expect(run.step, WorkflowStep.triage);
      expect(run.status, AgentRunStatus.unassigned, reason: 'auto-pick is off by default');
    });

    testWidgets('Settings → Agents: concurrency warns above 2', (tester) async {
      final (c, _, _, _) = await pumpAgents(tester);
      await go(tester, c, AppRoute.settings);
      await tester.tap(find.byKey(const Key('settings.tab.agents')));
      await settle(tester);
      expect(find.textContaining('Claude Code 2.1.0'), findsOneWidget);
      expect(find.byKey(const Key('agents.model.req')), findsOneWidget);

      c.read(appSettingsProvider.notifier).update((s) => s.copyWith(agentConcurrency: 3));
      await tester.pumpAndSettle();
      expect(find.text('More than 2 needs more than 8 GB of RAM to stay smooth.'), findsOneWidget);
    });

    testWidgets('Settings → Agents: a custom role is created, edited and can be assigned', (tester) async {
      final store = MemorySettingsStore();
      final (c, runs, _, _) = await pumpAgents(tester, settings: store);
      await go(tester, c, AppRoute.settings);
      await tester.tap(find.byKey(const Key('settings.tab.agents')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('agents.role.new')));
      await tester.pump(const Duration(milliseconds: 400));

      // Too long a prompt is refused with the reason.
      await tester.enterText(find.byKey(const Key('role.name')), 'Docs writer');
      await tester.enterText(find.byKey(const Key('role.prompt')), 'word ' * 400);
      await tester.pump();
      await tester.tap(find.byKey(const Key('role.save')));
      await tester.pump();
      expect(find.byKey(const Key('role.error')), findsOneWidget);
      expect(find.textContaining('keep it under 400'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('role.prompt')),
        'You write and fix the docs. Short sentences.',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('role.accessory.gear')));
      await tester.tap(find.byKey(const Key('role.tool.Edit')));
      await tester.pump();
      expect(find.textContaining('Can change code'), findsOneWidget);
      await tester.tap(find.byKey(const Key('role.save')));
      await tester.pump(const Duration(milliseconds: 400));

      final role = c.read(appSettingsProvider).agentCustomRoles.single;
      expect(
        (role.id, role.name, role.accessory, role.isCustom, role.canEdit),
        ('docs-writer', 'Docs writer', AvatarAccessory.gear, true, true),
      );
      expect(role.allowedTools, ['Read', 'Grep', 'Glob', 'Edit']);
      expect(
        AppSettings.fromJson(store.values[AppSettingsController.key]).agentCustomRoles.single.id,
        'docs-writer',
      );
      expect(find.byKey(const Key('agents.model.docs-writer')), findsOneWidget);

      // Editing keeps the id.
      await tester.ensureVisible(find.byKey(const Key('agents.role.edit.docs-writer')));
      await tester.tap(find.byKey(const Key('agents.role.edit.docs-writer')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(find.byKey(const Key('role.name')), 'Docs editor');
      await tester.pump();
      await tester.tap(find.byKey(const Key('role.save')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(c.read(appSettingsProvider).agentCustomRoles.single.name, 'Docs editor');

      // It shows in the board's Assign menu and starts a run.
      await go(tester, c, AppRoute.board);
      await settle(tester);
      await tester.tap(find.byKey(const Key('card.assign.nestofar-61')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('assign.docs-writer')));
      await settle(tester);
      final run = runs.all.firstWhere((r) => r.issueNumber == 61);
      expect(run.roleId, 'docs-writer');
      expect((c.read(agentLoopProvider) as FakeAgentLoop).pokes, greaterThan(0));
    });
  });

  testWidgets('AgentAvatar draws every role in every state, labelled for screen readers', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Wrap(
          children: [
            for (final r in builtInRoles)
              for (final st in AgentState.values) AgentAvatar(role: r, size: 40, state: st),
          ],
        ),
      ),
    );
    expect(find.byType(AgentAvatar), findsNWidgets(builtInRoles.length * AgentState.values.length));
    expect(find.bySemanticsLabel('Principal engineer, thinking'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('agent settings survive a JSON round trip', () {
    final s = const AppSettings()
        .copyWith(
          agentsEnabled: true,
          agentConcurrency: 3,
          agentGates: const GateSettings(plan: false),
          agentModels: {'qa': ModelTier.sonnet},
        )
        .withAgentProject('nestofar', (p) => p.copyWith(autoPick: true));
    final back = AppSettings.fromJson(s.toJson());
    expect(back.agentsEnabled, isTrue);
    expect(back.agentConcurrency, 3);
    expect(back.agentGates.plan, isFalse);
    expect(back.modelFor(qaEngineer), ModelTier.sonnet);
    expect(back.agentSettingsFor('nestofar').autoPick, isTrue);
    expect(back.agentSettingsFor('nestofar').gates.plan, isFalse, reason: 'gates are global');
    expect(AppSettings.fromJson({'agentConcurrency': 9}).agentConcurrency, 4);
    expect(const AppSettings().agentsEnabled, isFalse);
  });

  test('custom roles survive a JSON round trip and never shadow a built-in role', () {
    final role = (buildCustomRole(
      name: 'Docs writer',
      color: 0xFF5EC8E5,
      accessory: AvatarAccessory.lens,
      prompt: 'You write the docs.',
      tools: const ['Read'],
      model: ModelTier.haiku,
    ) as Ok<AgentRole, String>).value;
    final json = const AppSettings().copyWith(agentCustomRoles: [role]).toJson();
    final back = AppSettings.fromJson(json);
    expect(back.agentCustomRoles.single.prompt, 'You write the docs.');
    expect(back.agentRoles.last.id, 'docs-writer');
    expect(back.agentRoles.length, builtInRoles.length + 1);

    final shadow = {
      ...json,
      'agentCustomRoles': [
        {...role.toJson(), 'id': 'dev'},
      ],
    };
    expect(AppSettings.fromJson(shadow).agentCustomRoles, isEmpty);
  });
}
