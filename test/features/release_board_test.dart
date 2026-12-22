import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/features/deployments/presentation/deploy_dialog.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../helpers/pump_app.dart';

Future<ProviderContainer> openBoard(
  WidgetTester tester, {
  FakeReleaseBoardSource? board,
  RepoPreparer? preparer,
}) async {
  final c = await pumpApp(
    tester,
    overrides: [
      pipelinesEnabledProvider.overrideWithValue(true),
      runnerHostRepoProvider.overrideWithValue(FakeRunnerHostRepo(hosts: const [])),
      releaseBoardSourceProvider.overrideWithValue(board ?? FakeReleaseBoardSource()),
      if (preparer != null) repoPreparerProvider.overrideWithValue(preparer),
    ],
  );
  await tester.tap(find.byKey(const Key('nav.deployments')));
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  await tester.pumpAndSettle();
  return c;
}

Finder inRow(String id, Finder f) => find.descendant(of: find.byKey(Key('board.row.$id')), matching: f);

void main() {
  testWidgets('the Release board is the first tab: every linked repo with its versions', (tester) async {
    await openBoard(tester);
    expect(find.byKey(const Key('board.table')), findsOneWidget);
    for (final p in Seed.projects.where((p) => p.repo != null)) {
      expect(find.byKey(Key('board.row.${p.id}')), findsOneWidget, reason: p.id);
    }
    // nestofar has a v2 recipe: environments and publish targets.
    expect(find.byKey(const Key('board.row.nestofar.prod')), findsOneWidget);
    expect(find.byKey(const Key('board.row.nestofar.release')), findsOneWidget);
    expect(find.byKey(const Key('board.row.nestofar.deploy')), findsOneWidget);
    expect(find.byKey(const Key('board.kpi.minutes')), findsOneWidget);
    expect(find.byKey(const Key('board.minutesOut')), findsNothing);
  });

  testWidgets('a repo without a recipe offers Prepare, which opens a pull request', (tester) async {
    final preparer = FakeRepoPreparer();
    await openBoard(tester, preparer: preparer);
    final prepare = find.byKey(const Key('board.row.core-be.prepare'));
    expect(find.byKey(const Key('board.row.core-be.notSetUp')), findsOneWidget);
    await tester.ensureVisible(prepare);
    await tester.tap(prepare);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('prepare.yaml')), findsOneWidget);
    expect(find.byKey(const Key('prepare.detected')), findsOneWidget);

    // A broken edit is caught before anything is sent.
    await tester.enterText(
      find.byKey(const Key('prepare.yaml')),
      'version: 9\ncommand: x\nenvironments: [prod]\n',
    );
    await tester.pump();
    expect(find.byKey(const Key('prepare.yamlError')), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('prepare.open'))).onPressed, isNull);

    await tester.enterText(
      find.byKey(const Key('prepare.yaml')),
      'version: 2\nchecks:\n  - name: Test\n    run: make test\ncommand: make deploy\nenvironments: [prod]\n',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('prepare.open')));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('prepare.done')), findsOneWidget);
    expect(preparer.opened.single.recipe.checks.single.name, 'Test');
    expect(preparer.opened.single.recipe.command, 'make deploy');
  });

  testWidgets('Prepare lists the deploy script it adds and keeps an SSH deploy.yml', (tester) async {
    const wf = r'''
jobs:
  deploy:
    steps:
      - uses: appleboy/ssh-action@v1
        with:
          host: ${{ secrets.SSH_HOST }}
          username: ${{ secrets.SSH_USER }}
          key: ${{ secrets.SSH_PRIVATE_KEY }}
          script: make deploy
''';
    final preparer = FakeRepoPreparer(
      files: {
        'core-be': {'Makefile': 'test:\n\ttrue\n', kDeployWorkflowPath: wf},
      },
    );
    await openBoard(tester, preparer: preparer);
    final prepare = find.byKey(const Key('board.row.core-be.prepare'));
    await tester.ensureVisible(prepare);
    await tester.tap(prepare);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('prepare.file.$kDeployScriptPath')), findsOneWidget);
    expect(find.text(kDeployWorkflowPath), findsNothing);
    expect(find.textContaining('already deploys over SSH'), findsOneWidget);
  });

  testWidgets('a repo that fails to load shows why with Retry', (tester) async {
    final board = FakeReleaseBoardSource()..failing.add('nestofar');
    await openBoard(tester, board: board);
    expect(find.byKey(const Key('board.row.nestofar.error')), findsOneWidget);
    expect(inRow('nestofar', find.text('Retry')), findsOneWidget);
    expect(find.byKey(const Key('board.row.expense-tracker')), findsOneWidget);
  });

  testWidgets('used-up Actions minutes: a banner says to deploy from WorkPulse', (tester) async {
    final board = FakeReleaseBoardSource(
      minutes: ActionsMinutes(used: 2000, included: 2000, resetsOn: DateTime(2027)),
    );
    await openBoard(tester, board: board);
    expect(find.byKey(const Key('board.minutesOut')), findsOneWidget);
  });

  testWidgets('used-up minutes: Deploy from the board runs on this machine; Runner host offered', (
    tester,
  ) async {
    final board = FakeReleaseBoardSource(
      minutes: ActionsMinutes(used: 2000, included: 2000, resetsOn: DateTime(2027)),
    );
    await openBoard(tester, board: board);
    final deploy = find.byKey(const Key('board.row.nestofar.deploy'));
    await tester.ensureVisible(deploy);
    await tester.tap(deploy);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('deploy.dialog')), findsOneWidget);
    expect(find.byKey(const Key('deploy.dialog.laptop')), findsOneWidget, reason: 'This machine preselected');
    expect(find.byKey(const Key('deploy.dialog.laptop.checks')), findsOneWidget);
    expect(find.textContaining('Actions minutes used up'), findsWidgets);
    final host = find.byKey(const Key('deploy.dialog.runOn.host'));
    expect(host, findsOneWidget);
    expect(find.descendant(of: host, matching: find.text(kNoDirectHost)), findsOneWidget);
  });

  group('direct deploy host', () {
    final now = DateTime.now();
    final seeded = Seed.runnerHosts().first;
    RunnerHost host(String id, {String? serverId, bool online = true}) => RunnerHost(
      id: id,
      name: id,
      serverId: serverId,
      status: seeded.status!.copyWith(
        updatedAt: online ? now : now.subtract(const Duration(days: 1)),
        gate: () => null,
      ),
    );
    const project = PipelineProject(projectId: 'p', repo: RepoRef('o', 'r'));

    test('needs an online host with a server profile', () {
      expect(directDeployHost(project, [host('a'), host('b', online: false, serverId: 's')], now), isNull);
      expect(directDeployHost(project, [host('a'), host('b', serverId: 's')], now)?.id, 'b');
    });

    test('a pinned project only uses its pinned hosts', () {
      final pinned = project.copyWith(hostMode: HostMode.pinned, pinnedHostIds: ['c']);
      final hosts = [host('b', serverId: 's'), host('c', serverId: 't')];
      expect(directDeployHost(pinned, hosts, now)?.id, 'c');
      expect(directDeployHost(pinned, [hosts.first], now), isNull);
    });
  });

  test('used-up minutes default to this machine, then a runner host', () {
    final out = ActionsMinutes(used: 10, included: 10, resetsOn: DateTime(2027));
    final some = ActionsMinutes(used: 1, included: 10, resetsOn: DateTime(2027));
    expect(
      defaultTargetWithoutMinutes(minutes: out, laptopAvailable: true, hostAvailable: true),
      DeployTarget.laptop,
    );
    expect(
      defaultTargetWithoutMinutes(minutes: out, laptopAvailable: false, hostAvailable: true),
      DeployTarget.host,
    );
    expect(defaultTargetWithoutMinutes(minutes: some, laptopAvailable: true, hostAvailable: true), isNull);
  });
}
