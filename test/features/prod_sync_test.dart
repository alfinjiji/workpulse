import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse/core/platform/capabilities.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../helpers/pump_app.dart';

final _head = Seed.boardHeads['nestofar']!;

FakeLocalDeployer _deployer({bool allBound = true}) => FakeLocalDeployer(
  bindings: FakeDeploySecretBindingStore([
    ...Seed.deploySecretBindings,
    if (allBound)
      const DeploySecretBinding(
        projectId: 'nestofar',
        environment: VaultEnv.prod,
        envVar: 'SSH_DEPLOY_KEY',
        vaultEntryId: 'nestofar-ssh-prod',
      ),
  ]),
);

Future<ProviderContainer> _openBoard(
  WidgetTester tester, {
  FakeReleaseBoardSource? board,
  FakeLocalDeployer? deployer,
  Capabilities capabilities = Capabilities.linux,
}) async {
  final c = await pumpApp(
    tester,
    capabilities: capabilities,
    overrides: [
      pipelinesEnabledProvider.overrideWithValue(true),
      runnerHostRepoProvider.overrideWithValue(FakeRunnerHostRepo(hosts: const [])),
      releaseBoardSourceProvider.overrideWithValue(board ?? FakeReleaseBoardSource()),
      localDeployerProvider.overrideWithValue(deployer ?? _deployer()),
    ],
  );
  await tester.tap(find.byKey(const Key('nav.deployments')));
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  await tester.pumpAndSettle();
  return c;
}

Future<void> _openSync(WidgetTester tester) async {
  final sync = find.byKey(const Key('board.row.nestofar.syncProd'));
  await tester.ensureVisible(sync);
  await tester.tap(sync);
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('prodSync.dialog')), findsOneWidget);
}

FilledButton _start(WidgetTester tester) =>
    tester.widget<FilledButton>(find.byKey(const Key('prodSync.start')));

void main() {
  testWidgets('the board shows prod drift from main and offers Sync prod', (tester) async {
    await _openBoard(tester);
    expect(find.byKey(const Key('board.row.nestofar.syncProd')), findsOneWidget);
    expect(find.byKey(const Key('board.row.nestofar.deploy')), findsOneWidget, reason: 'Deploy… stays');
    expect(find.text('4 behind main'), findsOneWidget);
    final kpi = find.byKey(const Key('board.kpi.behind'));
    expect(find.descendant(of: kpi, matching: find.text('Prod behind main')), findsOneWidget);
    expect(find.descendant(of: kpi, matching: find.textContaining('nestofar (4)')), findsOneWidget);
  });

  testWidgets('passed checks: deploys the pinned SHA from this machine after typing prod', (tester) async {
    final deployer = _deployer();
    await _openBoard(tester, deployer: deployer);
    await _openSync(tester);

    expect(find.byKey(const Key('prodSync.sha')), findsOneWidget);
    expect(find.text(_head), findsOneWidget, reason: 'the full SHA is shown: that is what deploys');
    expect(find.byKey(const Key('prodSync.plan.command')), findsOneWidget);
    expect(find.textContaining('4 commits behind'), findsOneWidget);
    expect(_start(tester).onPressed, isNull, reason: 'prod needs the typed confirmation');

    await tester.enterText(find.byKey(const Key('prodSync.confirm')), 'prod');
    await tester.pump();
    expect(_start(tester).onPressed, isNotNull);
    await tester.tap(find.byKey(const Key('prodSync.start')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('prodSync.dialog')), findsNothing);
    final run = deployer.runs.single;
    expect(run.plan.ref, _head, reason: 'a commit, never the branch name');
    expect(run.plan.environment, VaultEnv.prod);
    expect(deployer.lastRun!.runChecks, isFalse, reason: 'GitHub already passed it');
    expect(deployer.lastRun!.hostId, isNull, reason: 'this machine');
  });

  testWidgets('Actions billing refused the checks: they run on this machine first', (tester) async {
    final deployer = _deployer();
    await _openBoard(
      tester,
      deployer: deployer,
      board: FakeReleaseBoardSource(
        checks: const {'nestofar': BoardChecks(state: CiState.none, notStarted: true)},
      ),
    );
    await _openSync(tester);
    expect(find.textContaining('minutes or spending limit'), findsOneWidget);
    expect(find.text('Verify & sync prod'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('prodSync.confirm')), 'prod');
    await tester.pump();
    await tester.tap(find.byKey(const Key('prodSync.start')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(deployer.lastRun!.runChecks, isTrue);
    expect(deployer.runs.single.plan.ref, _head);
  });

  testWidgets('failed checks block the sync: no local retry', (tester) async {
    final deployer = _deployer();
    await _openBoard(
      tester,
      deployer: deployer,
      board: FakeReleaseBoardSource(
        checks: const {'nestofar': BoardChecks(state: CiState.failed, failing: 'Test')},
      ),
    );
    await _openSync(tester);
    expect(find.textContaining('never retried'), findsOneWidget);
    expect(find.byKey(const Key('prodSync.confirm')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('prodSync.confirm')), 'prod');
    await tester.pump();
    expect(_start(tester).onPressed, isNull);
    expect(deployer.runs, isEmpty);
  });

  testWidgets('a missing secret binding blocks and offers the Deploy dialog at the pinned commit', (
    tester,
  ) async {
    await _openBoard(tester, deployer: _deployer(allBound: false));
    await _openSync(tester);
    expect(find.byKey(const Key('prodSync.plan.blocker')), findsOneWidget);
    expect(find.textContaining('SSH_DEPLOY_KEY'), findsOneWidget);
    expect(_start(tester).onPressed, isNull);
    await tester.tap(find.byKey(const Key('prodSync.openDeploy')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('prodSync.dialog')), findsNothing);
    expect(find.byKey(const Key('deploy.dialog')), findsOneWidget);
    expect(find.text(_head), findsWidgets, reason: 'prefilled with the pinned SHA');
  });

  testWidgets('the Deploy dialog it hands over to still runs the checks, even once CI reads passed', (
    tester,
  ) async {
    final deployer = _deployer(allBound: false);
    final c = await _openBoard(
      tester,
      deployer: deployer,
      board: FakeReleaseBoardSource(
        checks: const {'nestofar': BoardChecks(state: CiState.none, notStarted: true)},
      ),
    );
    (c.read(ciProviderProvider) as FakeCiProvider).checks[_head] = const BoardChecks(state: CiState.passed);
    await _openSync(tester);
    await tester.tap(find.byKey(const Key('prodSync.openDeploy')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Runs first, deploys only if all pass'), findsOneWidget);
    expect(find.textContaining('Checks skipped'), findsNothing);
    // GitHub Actions can't run them first.
    await tester.ensureVisible(find.byKey(const Key('deploy.dialog.runOn.pool')));
    await tester.tap(find.byKey(const Key('deploy.dialog.runOn.pool')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('deploy.dialog.gate.needsDirect')), findsOneWidget);
  });

  testWidgets('checks that fail while the dialog is open stop the sync', (tester) async {
    final deployer = _deployer();
    final c = await _openBoard(tester, deployer: deployer);
    await _openSync(tester);
    (c.read(ciProviderProvider) as FakeCiProvider).checks[_head] = const BoardChecks(state: CiState.failed);
    await tester.enterText(find.byKey(const Key('prodSync.confirm')), 'prod');
    await tester.pump();
    await tester.tap(find.byKey(const Key('prodSync.start')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('prodSync.error')), findsOneWidget);
    expect(deployer.runs, isEmpty);
  });

  testWidgets('checks on the branch but none at the pinned commit: refused', (tester) async {
    final deployer = FakeLocalDeployer(
      recipes: {'nestofar': 'version: 1\ncommand: make deploy\nenvironments: [prod]\n'},
    );
    await _openBoard(
      tester,
      deployer: deployer,
      board: FakeReleaseBoardSource(
        checks: const {'nestofar': BoardChecks(state: CiState.none, notStarted: true)},
      ),
    );
    await _openSync(tester);
    expect(find.byKey(const Key('prodSync.plan.error')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('prodSync.confirm')), 'prod');
    await tester.pump();
    expect(_start(tester).onPressed, isNull);
    expect(deployer.runs, isEmpty);
  });

  testWidgets('no Sync prod on Android (it deploys from this machine)', (tester) async {
    await _openBoard(tester, capabilities: Capabilities.android);
    expect(find.byKey(const Key('board.row.nestofar.syncProd')), findsNothing);
  });
}
