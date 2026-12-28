import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse/core/app_settings.dart';
import 'package:workpulse/core/github/api_cache.dart';
import 'package:workpulse/core/github/github_client.dart';
import 'package:workpulse/core/link_opener.dart';
import 'package:workpulse/core/platform/capabilities.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/router/router.dart';
import 'package:workpulse/core/router/routes.dart';
import 'package:workpulse/core/settings_store.dart';
import 'package:workpulse/core/shell/sidebar.dart';
import 'package:workpulse/features/deployments/data/github_actions_provider.dart';
import 'package:workpulse/features/deployments/presentation/deploy_dialog.dart';
import 'package:workpulse/features/deployments/presentation/deployments_page.dart';
import 'package:workpulse/features/deployments/presentation/deployments_providers.dart';
import 'package:workpulse/features/deployments/presentation/host_thresholds.dart';
import 'package:workpulse/features/deployments/presentation/runs_table.dart';
import 'package:workpulse/features/vault/presentation/vault_controller.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../helpers/pump_app.dart';

String location(ProviderContainer c) => c.read(routerProvider).state.uri.path;

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key(key)));
  await tester.pumpAndSettle();
}

/// Pumps the app with the pipelines preview on and opens Deployments.
Future<ProviderContainer> openDeployments(
  WidgetTester tester, {
  List<dynamic> overrides = const [],
  RecordingLinkOpener? links,
  RunnerHostRepo? hosts,
  bool settle = true,
  DeploymentsTab tab = DeploymentsTab.runs,
}) async {
  final c = await pumpApp(
    tester,
    links: links,
    overrides: [
      pipelinesEnabledProvider.overrideWithValue(true),
      deploymentsTabProvider.overrideWith(() => _StartOn(tab)),
      runnerHostRepoProvider.overrideWithValue(hosts ?? FakeRunnerHostRepo(hosts: freshHosts())),
      ...overrides,
    ],
  );
  await tester.tap(find.byKey(const Key('nav.deployments')));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump();
  }
  return c;
}

/// Opens the Deployments page on [tab] (the app opens on the Release board).
class _StartOn extends DeploymentsTabController {
  _StartOn(this.tab);
  final DeploymentsTab tab;

  @override
  DeploymentsTab build() => tab;
}

Future<void> openTab(WidgetTester tester, DeploymentsTab tab) async {
  await tester.tap(find.descendant(of: find.byKey(const Key('deploy.tabs')), matching: find.text(tab.label)));
  await tester.pumpAndSettle();
}

const _passed = BoardChecks(state: CiState.passed);

/// What the fake CI says about [ref]'s commit, by name and by SHA.
void setChecks(ProviderContainer c, String ref, BoardChecks checks) {
  final ci = c.read(ciProviderProvider) as FakeCiProvider;
  ci.checks[ref] = ci.checks[fakeRefSha('nestofar', ref)] = checks;
}

/// A [CiProvider] whose streams the test scripts; each watch is counted.
class ScriptedCi implements CiProvider {
  ScriptedCi({required this.runs, Stream<List<Deployment>> Function(String id, int call)? deployments})
    : deployments = deployments ?? ((id, _) => Stream.value(Seed.deployments(id)));

  final Stream<List<WorkflowRun>> Function(String projectId, int call) runs;
  final Stream<List<Deployment>> Function(String projectId, int call) deployments;
  final runCalls = <String, int>{};
  final deployCalls = <String, int>{};

  @override
  Stream<List<WorkflowRun>> watchRuns(String projectId) {
    final n = runCalls[projectId] = (runCalls[projectId] ?? 0) + 1;
    return runs(projectId, n);
  }

  @override
  Stream<List<Deployment>> watchDeployments(String projectId) {
    final n = deployCalls[projectId] = (deployCalls[projectId] ?? 0) + 1;
    return deployments(projectId, n);
  }

  @override
  Future<AppResult<void>> refresh(String projectId) async => const Ok(null);

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// A repo whose host stream the test scripts.
class ScriptedHosts implements RunnerHostRepo {
  ScriptedHosts(this.hosts);

  final Stream<List<RunnerHost>> Function(int call) hosts;
  var calls = 0;

  @override
  Stream<List<RunnerHost>> watchHosts() => hosts(++calls);

  @override
  Future<AppResult<void>> refresh() async => const Ok(null);

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// [stream] emits [data], then fails with [error] (a refresh that failed).
Stream<T> dataThenError<T>(T data, Object error) async* {
  yield data;
  throw error;
}

/// The seed hosts as of now: `home` fresh, `office` last seen 2 hours ago
/// (the seed's times are fixed when the test isolate starts).
List<RunnerHost> freshHosts() {
  final now = DateTime.now();
  final [home, office] = Seed.runnerHosts();
  return [
    home.copyWith(status: home.status!.copyWith(updatedAt: now)),
    office.copyWith(status: office.status!.copyWith(updatedAt: now.subtract(const Duration(hours: 2)))),
  ];
}

RunnerHost gatedHome() {
  final home = freshHosts().first;
  return home.copyWith(status: home.status!.copyWith(gate: () => 'memory 92% > 85%'));
}

void main() {
  group('flag', () {
    testWidgets('on by default', (tester) async {
      final c = await pumpApp(tester);
      expect(c.read(appSettingsProvider).pipelinesEnabled, isTrue);
      expect(find.byKey(const Key('nav.deployments')), findsOneWidget);
    });

    testWidgets('off: no sidebar item and the route sends you to the board', (tester) async {
      final store = MemorySettingsStore()..values[AppSettingsController.key] = {'pipelinesEnabled': false};
      final c = await pumpApp(tester, settings: store);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(c.read(pipelinesEnabledProvider), isFalse);
      expect(find.byKey(const Key('nav.deployments')), findsNothing);
      c.read(routerProvider).go(AppRoute.deployments.path);
      await tester.pumpAndSettle();
      expect(location(c), AppRoute.board.path);
      expect(find.byType(DeploymentsPage), findsNothing);
    });

    testWidgets('on: the item sits after Pull requests and shortcuts follow the visible items', (
      tester,
    ) async {
      final store = MemorySettingsStore()..values[AppSettingsController.key] = {'pipelinesEnabled': true};
      final c = await pumpApp(tester, settings: store);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(c.read(pipelinesEnabledProvider), isTrue);
      expect(find.byKey(const Key('nav.deployments')), findsOneWidget);

      final off = sidebarRoutes(Capabilities.linux);
      final on = sidebarRoutes(Capabilities.linux, pipelines: true);
      expect(off, isNot(contains(AppRoute.deployments)));
      expect(on.indexOf(AppRoute.deployments), on.indexOf(AppRoute.pulls) + 1);

      // Ctrl+3 is Deployments while it shows…
      Future<void> ctrl3() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
      }

      await ctrl3();
      expect(location(c), AppRoute.deployments.path);

      // …and turning the preview off hides it, leaves the screen and renumbers the keys.
      c.read(appSettingsProvider.notifier).update((s) => s.copyWith(pipelinesEnabled: false));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('nav.deployments')), findsNothing);
      expect(location(c), AppRoute.board.path);
      await ctrl3();
      expect(location(c), off[2].path);
    });

    testWidgets('signed out: the route lands on Sign in', (tester) async {
      final c = await pumpApp(
        tester,
        signedIn: false,
        overrides: [pipelinesEnabledProvider.overrideWithValue(true)],
      );
      c.read(routerProvider).go(AppRoute.deployments.path);
      await tester.pumpAndSettle();
      expect(location(c), AppRoute.login.path);
    });
  });

  group('Runs', () {
    testWidgets('project list with last run and environment → sha; runs table with every column', (
      tester,
    ) async {
      final links = RecordingLinkOpener();
      await openDeployments(tester, links: links);
      expect(find.text('Deployments'), findsWidgets);

      for (final p in Seed.pipelineProjects) {
        expect(find.byKey(Key('deploy.project.${p.projectId}')), findsOneWidget);
      }
      // nestofar's last run is queued; production runs 2aac8a2.
      expect(
        find.descendant(
          of: find.byKey(const Key('deploy.project.nestofar.lastRun')),
          matching: find.text('Queued'),
        ),
        findsOneWidget,
      );
      final prod = find.byKey(const Key('deploy.project.nestofar.env.production'));
      expect(find.descendant(of: prod, matching: find.text('2aac8a2')), findsOneWidget);
      expect(find.byKey(const Key('deploy.project.nestofar.env.staging')), findsOneWidget);

      for (final h in ['RESULT', 'WORKFLOW', 'BRANCH', 'COMMIT', 'TRIGGERED BY', 'DURATION', 'ACTIONS']) {
        expect(find.text(h), findsOneWidget, reason: h);
      }
      final runs = Seed.runs('nestofar');
      for (final r in runs.take(5)) {
        expect(find.byKey(Key('deploy.run.${r.id}')), findsOneWidget);
      }
      // Notes: queued on a host (from its queue), where it ran, approval.
      String note(WorkflowRun r) => tester.widget<Text>(find.byKey(Key('deploy.run.${r.id}.note'))).data!;
      expect(note(runs[0]), 'queued on home');
      expect(note(runs[1]), 'on home');
      expect(note(runs[2]), 'waiting for approval');
      expect(find.text('Running'), findsWidgets);
      expect(find.text('feat/58-multipart'), findsOneWidget);
      expect(find.text(runs[0].shortSha), findsOneWidget);

      // Details: the popup opens the run on GitHub too.
      await tapKey(tester, 'deploy.run.${runs[0].id}.details');
      expect(find.byKey(const Key('run.details')), findsOneWidget);
      await tapKey(tester, 'run.details.github');
      expect(links.opened, [runs[0].htmlUrl]);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      final deploy = tester.widget<FilledButton>(find.byKey(const Key('deploy.deploy')));
      expect(deploy.onPressed, isNotNull);
    });

    testWidgets('details: why a job never ran (billing), its steps and its log', (tester) async {
      final ci = FakeCiProvider();
      final run = Seed.runs('nestofar').firstWhere((r) => r.isFailed && !r.isActive);
      final jobId = run.id * 10 + 1;
      ci.annotations[jobId] = const [
        JobAnnotation(
          level: AnnotationLevel.failure,
          message:
              'The job was not started because recent account payments have failed or your spending limit '
              'needs to be increased.',
        ),
      ];
      await openDeployments(tester, overrides: [ciProviderProvider.overrideWithValue(ci)]);
      await tapKey(tester, 'deploy.run.${run.id}.details');
      expect(find.byKey(const Key('run.details')), findsOneWidget);
      expect(find.byKey(const Key('run.billing')), findsOneWidget);
      // The failed job opens on its own: GitHub's reason and its steps.
      expect(find.byKey(Key('run.job.$jobId')), findsOneWidget);
      expect(find.textContaining('payments have failed'), findsNWidgets(2)); // banner + job
      expect(find.text('Run checks'), findsOneWidget);

      await tester.ensureVisible(find.byKey(Key('run.job.$jobId.log')));
      await tapKey(tester, 'run.job.$jobId.log');
      final box = find.byKey(Key('run.job.$jobId.logBox'));
      expect(box, findsOneWidget);
      expect(
        find.descendant(of: box, matching: find.textContaining('▸ Run checks\nRun checks: ok')),
        findsOneWidget,
      );
    });

    testWidgets('picking a project shows its runs', (tester) async {
      await openDeployments(tester);
      await tapKey(tester, 'deploy.project.core-be');
      final coreRuns = Seed.runs('core-be');
      expect(find.byKey(Key('deploy.run.${coreRuns.first.id}')), findsOneWidget);
      expect(find.byKey(Key('deploy.run.${Seed.runs('nestofar').first.id}')), findsNothing);
      expect(find.text('alfinjiji/core-be'), findsWidgets);
    });

    testWidgets('a project without runs says so', (tester) async {
      final ci = ScriptedCi(runs: (id, _) => Stream.value(const []));
      await openDeployments(tester, overrides: [ciProviderProvider.overrideWithValue(ci)]);
      expect(find.byKey(const Key('deploy.runs.empty')), findsOneWidget);
      expect(find.text('No runs yet'), findsWidgets);
    });

    testWidgets('loading until the first data', (tester) async {
      final pending = StreamController<List<WorkflowRun>>();
      addTearDown(pending.close);
      final ci = ScriptedCi(runs: (id, _) => pending.stream);
      await openDeployments(tester, overrides: [ciProviderProvider.overrideWithValue(ci)], settle: false);
      expect(find.byKey(const Key('deploy.loading')), findsOneWidget);
      pending.add(Seed.runs('nestofar'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('deploy.loading')), findsNothing);
      expect(find.byKey(const Key('deploy.runs')), findsOneWidget);
    });

    testWidgets('error with Retry', (tester) async {
      final ci = ScriptedCi(
        runs: (id, call) => call == 1 ? Stream.error(const NetworkFailure()) : Stream.value(Seed.runs(id)),
      );
      await openDeployments(tester, overrides: [ciProviderProvider.overrideWithValue(ci)]);
      expect(find.byKey(const Key('deploy.error.failed')), findsOneWidget);
      // The project list says so too, rather than "No runs yet".
      expect(
        find.descendant(
          of: find.byKey(const Key('deploy.project.nestofar')),
          matching: find.text("Couldn't load runs"),
        ),
        findsOneWidget,
      );
      await tapKey(tester, 'deploy.retry');
      expect(find.byKey(const Key('deploy.error.failed')), findsNothing);
      expect(find.byKey(Key('deploy.run.${Seed.runs('nestofar').first.id}')), findsOneWidget);
    });

    testWidgets('rate limited: a page before any data, a banner over the cached runs', (tester) async {
      final reset = DateTime(2026, 12, 8, 14, 5);
      final ci = ScriptedCi(
        runs: (id, _) => id == 'nestofar'
            ? Stream.error(RateLimitedFailure(reset))
            : dataThenError(Seed.runs(id), RateLimitedFailure(reset)),
      );
      await openDeployments(tester, overrides: [ciProviderProvider.overrideWithValue(ci)]);
      expect(find.byKey(const Key('deploy.error.rateLimited')), findsOneWidget);
      expect(find.text('GitHub rate limit reached'), findsOneWidget);
      expect(find.textContaining('14:05'), findsOneWidget);

      await tapKey(tester, 'deploy.project.core-be');
      expect(find.byKey(const Key('deploy.staleBanner')), findsOneWidget);
      expect(find.byKey(Key('deploy.run.${Seed.runs('core-be').first.id}')), findsOneWidget);
    });

    testWidgets('an expired sign-in offers Sign in, which goes to the login screen', (tester) async {
      final ci = ScriptedCi(runs: (id, _) => Stream.error(const AuthFailure('GitHub sign-in expired')));
      final c = await openDeployments(tester, overrides: [ciProviderProvider.overrideWithValue(ci)]);
      expect(find.text('Sign in to GitHub again'), findsOneWidget);
      await tapKey(tester, 'deploy.signIn');
      expect(location(c), AppRoute.login.path);
    });

    testWidgets('GitHub failures from the real adapter drive the states', (tester) async {
      var answer = http.Response('{}', 429, headers: {'retry-after': '600'});
      final ci = GitHubActionsProvider(
        client: GitHubClient(http: MockClient((_) async => answer), token: () async => 'tok'),
        cache: MemoryApiCache(),
        repoOf: (id) async => RepoRef('alfinjiji', id),
      );
      await openDeployments(tester, overrides: [ciProviderProvider.overrideWithValue(ci)]);
      expect(find.byKey(const Key('deploy.error.rateLimited')), findsOneWidget);

      answer = http.Response('{"message":"Bad credentials"}', 401);
      await tapKey(tester, 'deploy.retry');
      expect(find.text('Sign in to GitHub again'), findsOneWidget);
      await ci.dispose();
    });

    testWidgets('no projects with pipelines: says where to turn them on', (tester) async {
      final c = await openDeployments(
        tester,
        overrides: [pipelineProjectStoreProvider.overrideWithValue(FakePipelineProjectStore(const []))],
      );
      expect(find.byKey(const Key('deploy.noProjects')), findsOneWidget);
      await openTab(tester, DeploymentsTab.deployments);
      expect(find.byKey(const Key('deploy.noProjects')), findsOneWidget);
      await tapKey(tester, 'deploy.openSettings');
      expect(location(c), AppRoute.settings.path);
    });

    testWidgets('projects with pipelines off are not listed', (tester) async {
      final store = FakePipelineProjectStore([
        Seed.pipelineProjects[0],
        Seed.pipelineProjects[1].copyWith(enabled: false),
      ]);
      await openDeployments(tester, overrides: [pipelineProjectStoreProvider.overrideWithValue(store)]);
      expect(find.byKey(const Key('deploy.project.nestofar')), findsOneWidget);
      expect(find.byKey(const Key('deploy.project.core-be')), findsNothing);
    });
  });

  group('Deploy dialog', () {
    Future<void> openDialog(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('deploy.deploy')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('deploy.dialog')), findsOneWidget);
    }

    FilledButton submit(WidgetTester tester) =>
        tester.widget<FilledButton>(find.byKey(const Key('deploy.dialog.submit')));

    Future<void> typeRef(WidgetTester tester, String ref) async {
      await tester.enterText(find.byKey(const Key('deploy.dialog.ref')), ref);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
    }

    testWidgets('staging from the default branch, with its head and CI; the run shows in Runs', (
      tester,
    ) async {
      await openDeployments(tester);
      await openTab(tester, DeploymentsTab.deployments);
      await openDialog(tester);
      expect(find.text('Deploy nestofar'), findsOneWidget);
      expect(tester.widget<TextField>(find.byKey(const Key('deploy.dialog.ref'))).controller!.text, 'main');
      // main's newest CI run is in progress.
      final mainCi = Seed.runs('nestofar').firstWhere((r) => r.headBranch == 'main' && r.name != 'Deploy');
      expect(find.text(mainCi.shortSha), findsWidgets);
      expect(find.byKey(const Key('deploy.dialog.ci.running')), findsOneWidget);
      expect(find.byKey(const Key('deploy.dialog.confirm')), findsNothing);

      await typeRef(tester, 'fix/61-upload-retry');
      expect(find.byKey(const Key('deploy.dialog.ci.failed')), findsOneWidget);

      await tester.tap(find.byKey(const Key('deploy.dialog.submit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('deploy.dialog')), findsNothing);
      // Back on Runs, the dispatched run on top.
      expect(find.byKey(const Key('deploy.runs')), findsOneWidget);
      expect(find.byKey(const Key('deploy.run.9900000')), findsOneWidget);
      expect(find.text('fix/61-upload-retry'), findsWidgets);
    });

    testWidgets('prod is blocked until "prod" is typed', (tester) async {
      final c = await openDeployments(tester);
      setChecks(c, 'main', _passed);
      await openDialog(tester);
      await tester.tap(
        find.descendant(of: find.byKey(const Key('deploy.dialog.env')), matching: find.text('prod')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Deploy to prod'), findsOneWidget);
      expect(find.byKey(const Key('deploy.dialog.confirm')), findsOneWidget);
      expect(submit(tester).onPressed, isNull);

      await tester.enterText(find.byKey(const Key('deploy.dialog.confirm')), 'pro');
      await tester.pump();
      expect(submit(tester).onPressed, isNull);
      await tester.enterText(find.byKey(const Key('deploy.dialog.confirm')), 'prod');
      await tester.pump();
      expect(submit(tester).onPressed, isNotNull);

      // Back to staging: no confirmation needed.
      await tester.tap(
        find.descendant(of: find.byKey(const Key('deploy.dialog.env')), matching: find.text('staging')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('deploy.dialog.confirm')), findsNothing);
    });

    testWidgets('environments come from the local recipe; a broken one falls back with a hint', (
      tester,
    ) async {
      Finder env(String name) =>
          find.descendant(of: find.byKey(const Key('deploy.dialog.env')), matching: find.text(name));
      await openDeployments(
        tester,
        overrides: [
          deployRecipeSourceProvider.overrideWithValue(
            FakeDeployRecipeSource({
              'nestofar': 'version: 1\ncommand: make deploy\nenvironments: [prod]\n',
              'core-be': 'version: 1\ncommand: make deploy\nenvironments: [qa]\n',
            }),
          ),
        ],
      );
      await openDialog(tester);
      // One environment: a fixed label, no toggle.
      expect(find.byKey(const Key('deploy.dialog.env')), findsNothing);
      expect(
        find.descendant(of: find.byKey(const Key('deploy.dialog.env.fixed')), matching: find.text('prod')),
        findsOneWidget,
      );
      expect(find.text('The only environment in .workpulse/deploy.yml'), findsOneWidget);
      expect(find.text('Deploy to prod'), findsOneWidget);
      expect(find.byKey(const Key('deploy.dialog.confirm')), findsOneWidget);
      await tester.tap(find.byKey(const Key('dialog.close')));
      await tester.pumpAndSettle();

      // core-be's recipe doesn't parse: staging and prod, with the reason, not blocked.
      await tapKey(tester, 'deploy.project.core-be');
      await openDialog(tester);
      expect(env('staging'), findsOneWidget);
      expect(env('prod'), findsOneWidget);
      expect(find.byKey(const Key('deploy.dialog.recipeError')), findsOneWidget);
      expect(submit(tester).onPressed, isNotNull);
    });

    testWidgets('with Confirm prod off, prod deploys without typing', (tester) async {
      final store = MemorySettingsStore()..values[AppSettingsController.key] = {'confirmProd': false};
      final c = await pumpApp(
        tester,
        settings: store,
        overrides: [
          pipelinesEnabledProvider.overrideWithValue(true),
          runnerHostRepoProvider.overrideWithValue(FakeRunnerHostRepo(hosts: freshHosts())),
        ],
      );
      setChecks(c, 'main', _passed);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('nav.deployments')));
      await tester.pumpAndSettle();
      await openDialog(tester);
      await tester.tap(
        find.descendant(of: find.byKey(const Key('deploy.dialog.env')), matching: find.text('prod')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('deploy.dialog.confirm')), findsNothing);
      expect(submit(tester).onPressed, isNotNull);
    });

    testWidgets(
      'Run on: GitHub-hosted only when overflow is allowed; host pool first while a host is online',
      (tester) async {
        final c = await openDeployments(tester);
        await openDialog(tester);
        // nestofar's overflow policy is Never.
        expect(find.text(kHostedNotAllowed), findsOneWidget);
        await tester.tap(find.byKey(const Key('deploy.dialog.runOn.hosted')));
        await tester.pumpAndSettle();
        expect(submit(tester).onPressed, isNotNull, reason: 'still on the host pool');
        expect(find.byKey(const Key('deploy.dialog.laptop')), findsNothing, reason: 'home is online');
        await tester.tap(find.byKey(const Key('dialog.close')));
        await tester.pumpAndSettle();

        // core-be overflows after 10 minutes: GitHub-hosted can be picked.
        await tapKey(tester, 'deploy.project.core-be');
        await openDialog(tester);
        expect(find.text(kHostedNotAllowed), findsNothing);
        await tester.tap(find.byKey(const Key('deploy.dialog.runOn.hosted')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('deploy.dialog.submit')));
        await tester.pumpAndSettle();
        final deployments = await c.read(ciProviderProvider).watchDeployments('core-be').first;
        expect(deployments.first.source, DeploySource.hosted);
      },
    );

    testWidgets('an unknown ref blocks Deploy; a failed dispatch shows inline and keeps the dialog', (
      tester,
    ) async {
      final c = await openDeployments(tester);
      await openDialog(tester);
      await typeRef(tester, 'nope');
      expect(find.text('No branch, tag or commit "nope"'), findsOneWidget);
      expect(submit(tester).onPressed, isNull);

      (c.read(ciProviderProvider) as FakeCiProvider).failWrites = true;
      await typeRef(tester, 'main');
      await tester.tap(find.byKey(const Key('deploy.dialog.submit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('deploy.dialog')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('deploy.dialog.error')),
          matching: find.text('Network unavailable'),
        ),
        findsOneWidget,
      );
      // Beside the buttons too: the body may be scrolled away from it.
      expect(
        find.descendant(
          of: find.byKey(const Key('deploy.dialog.footerError')),
          matching: find.text("Didn't start: Network unavailable"),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Refresh spins while it reads, then says it is done', (tester) async {
      await openDeployments(tester);
      await tester.tap(find.byKey(const Key('deploy.refresh')));
      await tester.pump();
      expect(find.text('Refreshing…'), findsOneWidget);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pumpAndSettle();
      expect(find.text('Refresh'), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(const Key('deploy.refreshed')), matching: find.text('Refreshed')),
        findsOneWidget,
      );
    });
  });

  group('Deploy dialog: check gate', () {
    const recipe = '''
version: 2
checks:
  - name: Test
    run: make test
command: make deploy
environments: [staging, prod]
''';
    const bare = 'version: 1\ncommand: make deploy\nenvironments: [staging, prod]\n';

    FilledButton submit(WidgetTester tester) =>
        tester.widget<FilledButton>(find.byKey(const Key('deploy.dialog.submit')));

    /// The dialog on prod with "prod" typed, running on [runOn].
    Future<(FakeCiProvider, FakeLocalDeployer)> open(
      WidgetTester tester,
      BoardChecks checks, {
      String text = recipe,
      String runOn = 'laptop',
      String env = 'prod',
    }) async {
      final deployer = FakeLocalDeployer(recipes: {'nestofar': text});
      final c = await openDeployments(
        tester,
        overrides: [
          localDeployerProvider.overrideWithValue(deployer),
          deployRecipeSourceProvider.overrideWithValue(FakeDeployRecipeSource({'nestofar': text})),
        ],
      );
      setChecks(c, 'main', checks);
      await tester.tap(find.byKey(const Key('deploy.deploy')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: find.byKey(const Key('deploy.dialog.env')), matching: find.text(env)),
      );
      await tester.pumpAndSettle();
      await tapKey(tester, 'deploy.dialog.runOn.$runOn');
      if (env == 'prod') {
        await tester.enterText(find.byKey(const Key('deploy.dialog.confirm')), 'prod');
        await tester.pump();
      }
      return (c.read(ciProviderProvider) as FakeCiProvider, deployer);
    }

    Future<void> deploy(WidgetTester tester) async {
      await tester.ensureVisible(find.byKey(const Key('deploy.dialog.submit')));
      await tester.tap(find.byKey(const Key('deploy.dialog.submit')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pumpAndSettle();
    }

    for (final (name, checks) in [
      ('failed', const BoardChecks(state: CiState.failed, failing: 'Test')),
      ('running', const BoardChecks(state: CiState.running)),
      ('unread', const BoardChecks(state: CiState.none, unread: true)),
    ]) {
      testWidgets('$name checks block prod on every target', (tester) async {
        final (_, deployer) = await open(tester, checks);
        for (final target in ['laptop', 'host', 'pool']) {
          await tester.ensureVisible(find.byKey(Key('deploy.dialog.runOn.$target')));
          await tapKey(tester, 'deploy.dialog.runOn.$target');
          expect(find.byKey(Key('deploy.dialog.gate.$name')), findsOneWidget, reason: target);
          expect(submit(tester).onPressed, isNull, reason: target);
        }
        expect(deployer.runs, isEmpty);
      });
    }

    testWidgets('no CI: the recipe checks run first, or prod is blocked without any', (tester) async {
      final (_, deployer) = await open(tester, BoardChecks.none);
      expect(find.textContaining('Runs first, deploys only if all pass: Test'), findsOneWidget);
      await deploy(tester);
      expect(deployer.lastRun!.runChecks, isTrue);
    });

    testWidgets('no CI and no recipe checks: nothing can verify prod', (tester) async {
      await open(tester, BoardChecks.none, text: bare);
      expect(find.byKey(const Key('deploy.dialog.gate.nothingToRun')), findsOneWidget);
      expect(submit(tester).onPressed, isNull);
    });

    testWidgets('no CI: GitHub Actions deploys stay allowed, and say nothing was checked', (tester) async {
      final (ci, _) = await open(tester, BoardChecks.none, runOn: 'pool');
      expect(find.byKey(const Key('deploy.dialog.gate.unchecked')), findsOneWidget);
      expect(submit(tester).onPressed, isNotNull);
      await deploy(tester);
      expect(ci.lastDispatchSha, fakeRefSha('nestofar', 'main'), reason: 'pinned to the checked commit');
    });

    testWidgets('passed checks skip the recipe checks', (tester) async {
      final (_, deployer) = await open(tester, _passed);
      expect(find.textContaining('Checks skipped'), findsOneWidget);
      await deploy(tester);
      expect(deployer.lastRun!.runChecks, isFalse);
    });

    testWidgets('a ref that moved between the check and the plan blocks prod until checked again', (
      tester,
    ) async {
      final (_, deployer) = await open(tester, _passed, env: 'staging');
      deployer.shas['main'] = 'd' * 40;
      await tester.tap(
        find.descendant(of: find.byKey(const Key('deploy.dialog.env')), matching: find.text('prod')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('deploy.dialog.confirm')), 'prod');
      await tester.pump();
      expect(find.textContaining('moved to another commit'), findsOneWidget);
      expect(submit(tester).onPressed, isNull);
      deployer.shas.clear();
      await tester.ensureVisible(find.byKey(const Key('deploy.dialog.gate.again')));
      await tapKey(tester, 'deploy.dialog.gate.again');
      expect(submit(tester).onPressed, isNotNull);
    });

    testWidgets('checks that fail while the dialog is open stop the deploy', (tester) async {
      final (ci, deployer) = await open(tester, _passed);
      ci.checks['main'] = ci.checks[fakeRefSha('nestofar', 'main')] = const BoardChecks(
        state: CiState.failed,
        failing: 'Test',
      );
      await deploy(tester);
      expect(deployer.runs, isEmpty);
      expect(find.byKey(const Key('deploy.dialog.gate.failed')), findsOneWidget);
      expect(submit(tester).onPressed, isNull);
    });

    testWidgets('staging with failed CI still deploys, after the recipe checks', (tester) async {
      final (_, deployer) = await open(tester, const BoardChecks(state: CiState.failed), env: 'staging');
      await deploy(tester);
      expect(deployer.lastRun!.runChecks, isTrue);
    });
  });

  group('Run actions', () {
    testWidgets('cancel a running run, re-run a failed one (failed jobs or all)', (tester) async {
      await openDeployments(tester);
      final runs = Seed.runs('nestofar');
      final running = runs.firstWhere((r) => r.status == RunStatus.inProgress);
      final failed = runs.firstWhere((r) => r.conclusion == RunConclusion.failure);
      final passed = runs.firstWhere((r) => r.conclusion == RunConclusion.success);
      expect(find.byKey(Key('deploy.run.${passed.id}.rerunFailed')), findsNothing);
      expect(find.byKey(Key('deploy.run.${passed.id}.rerun')), findsOneWidget);
      expect(find.byKey(Key('deploy.run.${running.id}.rerun')), findsNothing);

      await tapKey(tester, 'deploy.run.${running.id}.cancel');
      expect(
        find.descendant(of: find.byKey(Key('deploy.run.${running.id}')), matching: find.text('Cancelled')),
        findsOneWidget,
      );

      await tapKey(tester, 'deploy.run.${failed.id}.rerunFailed');
      expect(
        find.descendant(of: find.byKey(Key('deploy.run.${failed.id}')), matching: find.text('Queued')),
        findsOneWidget,
      );
      // Queued again: it can be cancelled, not re-run.
      expect(find.byKey(Key('deploy.run.${failed.id}.cancel')), findsOneWidget);
    });

    testWidgets('a prod deploy run is not re-run: it opens the Deploy dialog with the gate', (tester) async {
      final c = await openDeployments(tester);
      final runs = Seed.runs('nestofar');
      final prod = runs.firstWhere((r) => r.displayTitle == 'Deploy prod (main)');
      setChecks(c, prod.headSha, const BoardChecks(state: CiState.failed, failing: 'Test'));
      for (final action in ['rerun', 'rerunFailed', 'hosted']) {
        expect(find.byKey(Key('deploy.run.${prod.id}.$action')), findsNothing, reason: action);
      }
      await tester.ensureVisible(find.byKey(Key('deploy.run.${prod.id}.deployAgain')));
      await tapKey(tester, 'deploy.run.${prod.id}.deployAgain');
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('deploy.dialog')), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byKey(const Key('deploy.dialog.ref'))).controller!.text,
        prod.headSha,
      );
      expect(find.text('Deploy to prod'), findsOneWidget);
      expect(find.byKey(const Key('deploy.dialog.confirm')), findsOneWidget);
      final after = await tester.runAsync(() => c.read(ciProviderProvider).watchRuns('nestofar').first);
      expect(after!.firstWhere((r) => r.id == prod.id).isActive, isFalse, reason: 'nothing started');
    });

    testWidgets('a failed deploy can be deployed again from this machine, prefilled', (tester) async {
      await openDeployments(tester);
      final runs = Seed.runs('nestofar');
      final failedDeploy = runs.firstWhere(
        (r) => r.name == 'Deploy' && r.conclusion == RunConclusion.failure,
      );
      final failedCi = runs.firstWhere((r) => r.name == 'CI' && r.conclusion == RunConclusion.failure);
      expect(find.byKey(Key('deploy.run.${failedCi.id}.local')), findsNothing);

      await tester.ensureVisible(find.byKey(Key('deploy.run.${failedDeploy.id}.local')));
      await tapKey(tester, 'deploy.run.${failedDeploy.id}.local');
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('deploy.dialog')), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byKey(const Key('deploy.dialog.ref'))).controller!.text,
        failedDeploy.headSha,
      );
      expect(deployEnvOf(failedDeploy), VaultEnv.prod);
    });

    test('deploy runs and their environment are read from the run names', () {
      WorkflowRun named(String name, [String? title]) => WorkflowRun(
        id: 1,
        name: name,
        runNumber: 1,
        headBranch: 'main',
        headSha: 'abc',
        event: title == null ? 'push' : 'workflow_dispatch',
        actor: 'me',
        status: RunStatus.completed,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        htmlUrl: Uri.parse('https://github.com'),
        displayTitle: title,
      );
      expect(isDeployRun(named('CI')), isFalse);
      expect(isDeployRun(named('Deploy Frontend to Production')), isTrue);
      expect(deployEnvOf(named('Deploy Frontend to Production')), VaultEnv.prod);
      expect(deployEnvOf(named('Deploy', 'Deploy staging (main)')), VaultEnv.staging);
      expect(deployEnvOf(named('Deploy')), isNull);
    });

    testWidgets('a failed action shows its reason inline on the row', (tester) async {
      final c = await openDeployments(tester);
      (c.read(ciProviderProvider) as FakeCiProvider).failWrites = true;
      final passed = Seed.runs('nestofar').firstWhere((r) => r.conclusion == RunConclusion.success);
      await tapKey(tester, 'deploy.run.${passed.id}.rerun');
      expect(
        tester.widget<Text>(find.byKey(Key('deploy.run.${passed.id}.error'))).data,
        'Network unavailable',
      );
    });

    testWidgets('Re-run on GitHub-hosted: stuck queued runs, when overflow is allowed', (tester) async {
      final queued = Seed.runs('nestofar').firstWhere((r) => r.status == RunStatus.queued);
      // nestofar: overflow Never.
      await openDeployments(tester);
      expect(find.byKey(Key('deploy.run.${queued.id}.hosted')), findsNothing);
    });

    testWidgets('…and with overflow allowed it moves the run', (tester) async {
      final queued = Seed.runs('nestofar').firstWhere((r) => r.status == RunStatus.queued);
      final projects = [
        for (final p in Seed.pipelineProjects)
          p.projectId == 'nestofar' ? p.copyWith(overflow: const OverflowPolicy.always()) : p,
      ];
      await openDeployments(
        tester,
        overrides: [pipelineProjectStoreProvider.overrideWithValue(FakePipelineProjectStore(projects))],
      );
      await tapKey(tester, 'deploy.run.${queued.id}.hosted');
      expect(find.byKey(Key('deploy.run.${queued.id}.error')), findsNothing);
      expect(find.byKey(Key('deploy.run.${queued.id}.note')), findsOneWidget);
    });

    test('stuck means queued for a minute in a project that may overflow', () {
      final queued = Seed.runs('nestofar').firstWhere((r) => r.status == RunStatus.queued);
      final at = queued.createdAt;
      expect(canMoveToHosted(queued, hostedAllowed: true, now: at.add(kStuckAfter)), isTrue);
      expect(canMoveToHosted(queued, hostedAllowed: true, now: at), isFalse);
      expect(canMoveToHosted(queued, hostedAllowed: false, now: at.add(kStuckAfter)), isFalse);
      final running = Seed.runs('nestofar').firstWhere((r) => r.status == RunStatus.inProgress);
      expect(canMoveToHosted(running, hostedAllowed: true, now: at.add(const Duration(hours: 1))), isFalse);
    });
  });

  group('Deploy from this machine', () {
    Future<void> openDialog(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('deploy.deploy')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
    }

    FilledButton submit(WidgetTester tester) =>
        tester.widget<FilledButton>(find.byKey(const Key('deploy.dialog.submit')));

    Future<void> pickEnv(WidgetTester tester, String env) async {
      await tester.tap(
        find.descendant(of: find.byKey(const Key('deploy.dialog.env')), matching: find.text(env)),
      );
      await tester.pumpAndSettle();
    }

    test('an allowed host is online: a fresh wp-deploy host, or a pinned one; never needed hosted-only', () {
      final now = DateTime.now();
      final pool = Seed.pipelineProjects.firstWhere((p) => p.hostMode == HostMode.pool);
      expect(deployHostOnline(pool, freshHosts(), now), isTrue);
      expect(deployHostOnline(pool, [gatedHome(), freshHosts().last], now), isFalse, reason: 'gated, stale');
      expect(deployHostOnline(pool, const [], now), isFalse);
      final home = freshHosts().first;
      expect(
        deployHostOnline(
          pool.copyWith(hostMode: HostMode.pinned, pinnedHostIds: [home.id]),
          freshHosts(),
          now,
        ),
        isTrue,
      );
      final office = freshHosts().last;
      expect(
        deployHostOnline(
          pool.copyWith(hostMode: HostMode.pinned, pinnedHostIds: [office.id]),
          freshHosts(),
          now,
        ),
        isFalse,
      );
      expect(deployHostOnline(pool.copyWith(hostMode: HostMode.hostedOnly), const [], now), isTrue);
    });

    testWidgets('picked when no allowed host is online; missing bindings link to Settings', (tester) async {
      final c = await openDeployments(tester, hosts: FakeRunnerHostRepo(hosts: const []));
      await openDialog(tester);
      expect(
        find.byKey(const Key('deploy.dialog.laptop')),
        findsOneWidget,
        reason: 'This machine preselected',
      );
      expect(
        find.textContaining('No allowed runner host is online: the deploy waits for one'),
        findsOneWidget,
      );
      // nestofar binds nothing for staging.
      expect(find.byKey(const Key('deploy.dialog.laptop.missing')), findsOneWidget);
      for (final n in ['DATABASE_URL', 'STRIPE_SECRET_KEY', 'SSH_DEPLOY_KEY']) {
        expect(find.byKey(Key('deploy.dialog.laptop.missing.$n')), findsOneWidget);
      }
      expect(submit(tester).onPressed, isNull);

      await pickEnv(tester, 'prod');
      expect(find.byKey(const Key('deploy.dialog.laptop.missing.SSH_DEPLOY_KEY')), findsOneWidget);
      expect(find.byKey(const Key('deploy.dialog.laptop.missing.DATABASE_URL')), findsNothing);

      await tester.tap(find.byKey(const Key('deploy.dialog.laptop.bind')));
      await tester.pumpAndSettle();
      expect(location(c), AppRoute.settings.path);
      expect(find.byKey(const Key('deploySecrets.var.SSH_DEPLOY_KEY')), findsOneWidget);
      expect(c.read(deploySecretsFocusProvider), isNull, reason: 'taken by the section');
    });

    testWidgets('Connect a server binds the SSH variables from the dialog; the check runs again', (
      tester,
    ) async {
      await openDeployments(tester, hosts: FakeRunnerHostRepo(hosts: const []));
      await openDialog(tester);
      await pickEnv(tester, 'prod');
      expect(find.byKey(const Key('deploy.dialog.laptop.missing.SSH_DEPLOY_KEY')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('deploy.dialog.laptop.connect')));
      await tester.tap(find.byKey(const Key('deploy.dialog.laptop.connect')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('bindServer.dialog')), findsOneWidget);
      expect(find.byKey(const Key('bindServer.addServer')), findsOneWidget);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero)); // the seeded servers
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bindServer.problem')), findsNothing);
      await tester.tap(find.byKey(const Key('bindServer.save')));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bindServer.dialog')), findsNothing);
      expect(find.byKey(const Key('deploy.dialog')), findsOneWidget, reason: 'stays open');
      expect(find.byKey(const Key('deploy.dialog.laptop.missing')), findsNothing);
    });

    testWidgets('the recipe is read again each time the dialog opens', (tester) async {
      final recipes = {'nestofar': 'version: 1\ncommand: make deploy\nenvironments: [staging, prod]\n'};
      await openDeployments(
        tester,
        overrides: [deployRecipeSourceProvider.overrideWithValue(FakeDeployRecipeSource(recipes))],
      );
      await openDialog(tester);
      expect(find.byKey(const Key('deploy.dialog.env')), findsOneWidget);
      await tester.tap(find.byKey(const Key('dialog.close')));
      await tester.pumpAndSettle();

      recipes['nestofar'] = 'version: 1\ncommand: make deploy\nenvironments: [prod]\n'; // merged meanwhile
      await openDialog(tester);
      expect(find.byKey(const Key('deploy.dialog.env')), findsNothing);
      expect(find.byKey(const Key('deploy.dialog.env.fixed')), findsOneWidget);
    });

    testWidgets('a clone checked out before the recipe existed can still deploy from this machine', (
      tester,
    ) async {
      // Nothing in the working tree; the deployer reads the recipe at the
      // fetched commit, so This machine stays open and its check decides.
      await openDeployments(
        tester,
        overrides: [deployRecipeSourceProvider.overrideWithValue(FakeDeployRecipeSource(const {}))],
      );
      await openDialog(tester);
      await tapKey(tester, 'deploy.dialog.runOn.laptop');
      // The plan was checked against the recipe at the ref: its command and
      // the secrets it still needs show.
      expect(find.byKey(const Key('deploy.dialog.laptop.command')), findsOneWidget);
      expect(find.byKey(const Key('deploy.dialog.laptop.missing')), findsOneWidget);
    });

    testWidgets('a recipe read from GitHub still needs a local clone for This machine', (tester) async {
      await openDeployments(
        tester,
        hosts: FakeRunnerHostRepo(hosts: const []),
        overrides: [deployHasCloneProvider.overrideWith((ref, id) async => false)],
      );
      await openDialog(tester);
      expect(
        find.descendant(
          of: find.byKey(const Key('deploy.dialog.runOn.laptop')),
          matching: find.text(kNoLocalClone),
        ),
        findsOneWidget,
        reason: 'This machine is disabled with the reason',
      );
    });

    testWidgets('a locked vault blocks it; unlocked, Deploy runs it in a Terminal tab', (tester) async {
      final bindings = FakeDeploySecretBindingStore([
        for (final n in ['DATABASE_URL', 'STRIPE_SECRET_KEY', 'SSH_DEPLOY_KEY'])
          DeploySecretBinding(
            projectId: 'nestofar',
            environment: VaultEnv.staging,
            envVar: n,
            vaultEntryId: 'nestofar-db-staging',
          ),
      ]);
      final c = await openDeployments(
        tester,
        overrides: [deploySecretBindingStoreProvider.overrideWithValue(bindings)],
      );
      await openDialog(tester);
      await tapKey(tester, 'deploy.dialog.runOn.laptop');
      expect(find.byKey(const Key('deploy.dialog.laptop.locked')), findsOneWidget);
      expect(submit(tester).onPressed, isNull);

      await tester.runAsync(() => c.read(vaultSessionProvider.notifier).unlock('correct horse'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('deploy.dialog.laptop.ready')), findsOneWidget);
      expect(submit(tester).onPressed, isNotNull);
      await tester.tap(find.byKey(const Key('deploy.dialog.submit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('deploy.dialog')), findsNothing);
      expect(location(c), AppRoute.terminal.path);
      expect(find.text('deploy · staging · nestofar'), findsOneWidget);
      // The fake deploy ends at once: its toast follows the "started" one.
      expect(
        find.descendant(
          of: find.byKey(const Key('deploy.ended')),
          matching: find.text('nestofar deployed to staging'),
        ),
        findsOneWidget,
      );
    });
  });

  group('Deployments', () {
    testWidgets('table of environment, version, source and time', (tester) async {
      await openDeployments(tester);
      await openTab(tester, DeploymentsTab.deployments);
      for (final h in ['RESULT', 'ENVIRONMENT', 'VERSION DEPLOYED', 'DEPLOYED FROM', 'WHEN']) {
        expect(find.text(h), findsOneWidget, reason: h);
      }
      for (final d in Seed.deployments('nestofar')) {
        expect(find.byKey(Key('deploy.deployment.${d.id}')), findsOneWidget);
      }
      final failed = find.byKey(const Key('deploy.deployment.470'));
      expect(find.descendant(of: failed, matching: find.text('Failed')), findsOneWidget);
      expect(find.descendant(of: failed, matching: find.text('This machine')), findsOneWidget);
      expect(find.descendant(of: failed, matching: find.text('by alfinjiji · exit code 1')), findsOneWidget);
      final prod = find.byKey(const Key('deploy.deployment.498'));
      expect(find.descendant(of: prod, matching: find.text('Deployed')), findsOneWidget);
      expect(find.descendant(of: prod, matching: find.text('WorkPulse runner')), findsOneWidget);
      expect(find.descendant(of: prod, matching: find.text('2aac8a2')), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(const Key('deploy.deployment.501')), matching: find.text('Deployed')),
        findsOneWidget,
      );
    });

    testWidgets('empty and error states', (tester) async {
      final ci = ScriptedCi(
        runs: (id, _) => Stream.value(Seed.runs(id)),
        deployments: (id, call) => switch (id) {
          'nestofar' when call == 1 => Stream.error(const NetworkFailure()),
          _ => Stream.value(const []),
        },
      );
      await openDeployments(tester, overrides: [ciProviderProvider.overrideWithValue(ci)]);
      await openTab(tester, DeploymentsTab.deployments);
      expect(find.text("Couldn't load deployments"), findsOneWidget);
      await tapKey(tester, 'deploy.retry');
      expect(find.byKey(const Key('deploy.deployments.empty')), findsOneWidget);
    });
  });

  group('Hosts', () {
    testWidgets('host cards: health, slots, resources, agent, last seen; unreachable with the read error', (
      tester,
    ) async {
      await openDeployments(tester);
      await openTab(tester, DeploymentsTab.hosts);

      Finder inHost(String id, Finder f) =>
          find.descendant(of: find.byKey(Key('deploy.host.$id')), matching: f);
      String text(String key) => tester.widget<Text>(find.byKey(Key(key))).data!;

      expect(text('deploy.host.home.health'), 'Online');
      expect(text('deploy.host.home.meta'), contains('agent 0.1.0'));
      expect(text('deploy.host.home.meta'), contains('last seen just now'));
      expect(inHost('home', find.text('this machine')), findsOneWidget);
      // 2 CI slots both busy, the deploy slot free and reserved.
      expect(
        find.descendant(
          of: find.byKey(const Key('deploy.slots.home.wp-ci')),
          matching: find.text('2 used · 0 free'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('deploy.slots.home.wp-deploy')),
          matching: find.text('0 used · 1 free · reserved for deploys'),
        ),
        findsOneWidget,
      );
      expect(inHost('home', find.text('load 2.4 · 8 cores')), findsOneWidget);
      expect(inHost('home', find.text('gate at 6.4')), findsOneWidget);
      expect(inHost('home', find.text('62% used of 31 GB')), findsOneWidget);
      expect(inHost('home', find.text('182 GB free of 468 GB')), findsOneWidget);
      expect(inHost('home', find.textContaining("Won't serve alfinjiji/workpulse")), findsOneWidget);

      expect(text('deploy.host.office.health'), 'Unreachable');
      expect(text('deploy.host.office.meta'), contains('last seen 2h ago'));
      final unreachable = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const Key('deploy.host.office.unreachable')),
          matching: find.byType(Text),
        ),
      );
      expect(unreachable.data, contains('No status since 2h ago'));
      expect(unreachable.data, contains('No route to host'));
      // office doesn't report disk.
      expect(inHost('office', find.text('not reported')), findsOneWidget);
    });

    testWidgets('queue: waiting jobs by class with repo, wait and allowed hosts', (tester) async {
      await openDeployments(tester);
      await openTab(tester, DeploymentsTab.hosts);
      final queue = find.byKey(const Key('deploy.queue'));
      expect(find.descendant(of: queue, matching: find.text('2 waiting')), findsOneWidget);
      expect(find.descendant(of: queue, matching: find.text('wp-ci · 2')), findsOneWidget);
      final job = find.byKey(const Key('deploy.queue.90081401'));
      expect(find.descendant(of: job, matching: find.text('nestofar · check')), findsOneWidget);
      expect(find.descendant(of: job, matching: find.textContaining('waiting ')), findsOneWidget);
      expect(find.descendant(of: job, matching: find.text('Home server')), findsOneWidget);
      // core-be has CI slots on both hosts.
      final core = find.byKey(const Key('deploy.queue.90071402'));
      expect(find.descendant(of: core, matching: find.text('Office desktop')), findsOneWidget);
    });

    testWidgets('missed polls: offline with the read error, the last status and when it was last seen', (
      tester,
    ) async {
      final home = freshHosts().first;
      final seen = DateTime.now().subtract(const Duration(minutes: 1));
      await openDeployments(
        tester,
        hosts: FakeRunnerHostRepo(
          hosts: [
            home.copyWith(
              status: home.status!.copyWith(updatedAt: seen),
              readError: () => "Couldn't reach home.lan:22 (No route to host)",
              offline: true,
            ),
          ],
        ),
      );
      await openTab(tester, DeploymentsTab.hosts);
      expect(tester.widget<Text>(find.byKey(const Key('deploy.host.home.health'))).data, 'Unreachable');
      expect(
        tester.widget<Text>(find.byKey(const Key('deploy.host.home.meta'))).data,
        contains('last seen 1m ago'),
      );
      final notice = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const Key('deploy.host.home.unreachable')),
          matching: find.byType(Text),
        ),
      );
      expect(notice.data, contains('No status since 1m ago'));
      expect(notice.data, contains('No route to host'));
      // The last slots stay on the card (dimmed).
      expect(find.byKey(const Key('deploy.slots.home.wp-ci')), findsOneWidget);
    });

    testWidgets('a host without the agent yet: its probed cores and RAM, no status', (tester) async {
      await openDeployments(
        tester,
        hosts: FakeRunnerHostRepo(
          hosts: const [
            RunnerHost(
              id: 'host-srv',
              name: 'Home server',
              serverId: 'srv',
              probe: Seed.hostProbe,
              readError: 'No ~/.local/state/workpulse-agent/status.json on the host',
            ),
          ],
        ),
      );
      await openTab(tester, DeploymentsTab.hosts);
      final meta = tester.widget<Text>(find.byKey(const Key('deploy.host.host-srv.meta'))).data!;
      expect(meta, allOf(contains('8 CPUs'), contains('31 GB RAM'), contains('last seen never')));
      expect(find.textContaining('No status read yet.'), findsOneWidget);
      expect(find.textContaining('over SSH'), findsOneWidget);
    });

    testWidgets('host actions over SSH: update agent, drain / resume, disable / enable, remove', (
      tester,
    ) async {
      final repo = FakeRunnerHostRepo(hosts: freshHosts());
      await openDeployments(tester, hosts: repo);
      await openTab(tester, DeploymentsTab.hosts);
      // The local host has no SSH actions; office runs an outdated agent.
      expect(find.byKey(const Key('host.home.drain')), findsNothing);
      expect(find.text('Update agent to $kAgentVersion'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('deploy.host.office.meta'))).data,
        contains('agent 0.1.0 ($kAgentVersion available)'),
      );

      await tapKey(tester, 'host.office.update');
      expect(repo.actions, ['update office']);
      expect(find.text('Update agent to $kAgentVersion'), findsNothing);

      await tapKey(tester, 'host.office.drain');
      await tapKey(tester, 'host.action.confirm');
      expect(repo.actions.last, 'drain office');
      expect(find.byKey(const Key('deploy.host.office.draining')), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const Key('deploy.host.office.health'))).data, 'Draining');
      await tapKey(tester, 'host.office.resume');
      expect(repo.actions.last, 'resume office');

      await tapKey(tester, 'host.office.disable');
      await tapKey(tester, 'host.action.confirm');
      expect(repo.actions.last, 'disable office');
      expect(tester.widget<Text>(find.byKey(const Key('deploy.host.office.health'))).data, 'Disabled');
      await tapKey(tester, 'host.office.enable');
      expect(repo.actions.last, 'enable office');

      await tapKey(tester, 'host.office.remove');
      expect(tester.widget<CheckboxListTile>(find.byKey(const Key('host.remove.stop'))).value, isTrue);
      await tapKey(tester, 'host.remove.confirm');
      expect(repo.actions.last, 'stop office');
      expect(find.byKey(const Key('deploy.host.office')), findsNothing);
    });

    testWidgets('install asks for the runner PAT; a failure shows its reason', (tester) async {
      final repo = FakeRunnerHostRepo(
        hosts: const [
          RunnerHost(id: 'host-srv', name: 'Home server', serverId: 'srv', probe: Seed.hostProbe),
        ],
      );
      final vault = FakeVaultRepo();
      final c = await openDeployments(
        tester,
        hosts: repo,
        overrides: [vaultRepoProvider.overrideWithValue(vault)],
      );
      await tester.runAsync(() => c.read(vaultSessionProvider.notifier).unlock(vault.passphrase));
      await openTab(tester, DeploymentsTab.hosts);
      repo.actionError = const UnknownFailure('alfinjiji/site is public');
      await tapKey(tester, 'host.host-srv.install');
      expect(find.text('Install wp-agent on Home server'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('host.pat')), 'github_pat_x');
      await tester.pump();
      await tapKey(tester, 'host.pat.confirm');
      expect(find.text('alfinjiji/site is public'), findsOneWidget);
      repo.actionError = null;
      await tapKey(tester, 'host.host-srv.install');
      await tapKey(tester, 'host.pat.confirm');
      expect(repo.actions, ['install host-srv']);
      expect(find.byKey(const Key('host.host-srv.install')), findsNothing);
    });

    testWidgets('gate closed shows the reason', (tester) async {
      await openDeployments(tester, hosts: FakeRunnerHostRepo(hosts: [gatedHome()]));
      await openTab(tester, DeploymentsTab.hosts);
      expect(tester.widget<Text>(find.byKey(const Key('deploy.host.home.health'))).data, 'Not taking jobs');
      expect(find.byKey(const Key('deploy.host.home.gate')), findsOneWidget);
      expect(find.textContaining('Gate closed: memory 92% > 85%'), findsOneWidget);
    });

    testWidgets('no hosts', (tester) async {
      await openDeployments(tester, hosts: FakeRunnerHostRepo(hosts: const []));
      await openTab(tester, DeploymentsTab.hosts);
      expect(find.byKey(const Key('deploy.hosts.empty')), findsOneWidget);
      expect(find.text('No runner hosts yet'), findsOneWidget);
    });

    testWidgets('an empty queue says so', (tester) async {
      final home = freshHosts().first;
      await openDeployments(
        tester,
        hosts: FakeRunnerHostRepo(
          hosts: [home.copyWith(status: home.status!.copyWith(queuedJobs: const []))],
        ),
      );
      await openTab(tester, DeploymentsTab.hosts);
      expect(find.byKey(const Key('deploy.queue.empty')), findsOneWidget);
    });

    testWidgets('error with Retry, and a banner when a later read fails', (tester) async {
      final hosts = ScriptedHosts(
        (call) => switch (call) {
          1 => Stream.error(const NetworkFailure()),
          _ => dataThenError(freshHosts(), const NetworkFailure()),
        },
      );
      await openDeployments(tester, hosts: hosts);
      await openTab(tester, DeploymentsTab.hosts);
      expect(find.text("Couldn't load runner hosts"), findsOneWidget);
      await tapKey(tester, 'deploy.retry');
      expect(find.byKey(const Key('deploy.host.home')), findsOneWidget);
      expect(find.byKey(const Key('deploy.staleBanner')), findsOneWidget);
    });
  });

  group('logic', () {
    test('resource bars go red past the default thresholds', () {
      final s = Seed.runnerHosts().first.status!;
      final calm = resourceReadings(s, HostThresholds.of(s));
      expect(calm.map((r) => r.over), [false, false, false]);
      expect(calm[0].threshold, .8);
      expect(calm[1].threshold, .85);

      final busy = HostStatus(
        hostId: 'h',
        hostName: 'h',
        updatedAt: DateTime(2026),
        capability: const HostCapability(cpus: 4, diskTotalGb: 100),
        load: const HostLoad(load1: 3.5, memoryUsedPercent: 90, diskFreeGb: 10),
      );
      final r = resourceReadings(busy, HostThresholds.defaults);
      expect(r.map((x) => x.over), [true, true, true]);
      expect(r[2].fraction, closeTo(.9, 1e-9));
      expect(r[2].threshold, closeTo(.85, 1e-9));
    });

    test('a waiting job is listed once, deploys first', () {
      final at = DateTime(2026, 12, 8, 10);
      QueuedJob job(int id, String cls, int minAgo) => QueuedJob(
        repo: 'o/r',
        runId: id,
        jobId: id,
        name: 'j$id',
        runnerClass: cls,
        queuedAt: at.subtract(Duration(minutes: minAgo)),
      );
      RunnerHost host(String id, List<QueuedJob> q) => RunnerHost(
        id: id,
        name: id,
        status: HostStatus(
          hostId: id,
          hostName: id,
          updatedAt: at,
          capability: const HostCapability(classes: ['wp-ci', 'wp-deploy']),
          queuedJobs: q,
        ),
      );
      final jobs = waitingJobs([
        host('a', [job(1, 'wp-ci', 5), job(2, 'wp-deploy', 1)]),
        host('b', [job(1, 'wp-ci', 5)]),
      ]);
      expect(jobs.map((j) => j.job.jobId), [2, 1]);
      expect(jobs.last.hosts, ['a', 'b']);
    });
  });
}
