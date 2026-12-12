import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/link_opener.dart';
import 'package:workpulse/core/settings_store.dart';
import 'package:workpulse/features/pulls/presentation/pulls_controller.dart';
import 'package:workpulse/features/pulls/presentation/pulls_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../helpers/pump_app.dart';

void main() {
  Future<void> openPulls(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('nav.pulls')));
    await tester.pumpAndSettle();
  }

  // The list is lazy, so count what it is given rather than what is built.
  int rowCount() {
    final element = find.byType(PullsPage).evaluate().single;
    return ProviderScope.containerOf(element).read(visiblePullsProvider).length;
  }

  testWidgets('opens on open PRs (drafts included) across all projects', (tester) async {
    await pumpApp(tester);
    await openPulls(tester);
    expect(rowCount(), 7);
    expect(find.text('7 open across 4 projects'), findsOneWidget);
    expect(find.text('S3 multipart uploads for videos'), findsWidgets);
    expect(find.text('8/12 running'), findsOneWidget);
    expect(find.text('Changes requested'), findsOneWidget);
  });

  testWidgets('status chips filter and show live counts', (tester) async {
    await pumpApp(tester);
    await openPulls(tester);
    await tester.tap(find.byKey(const Key('pulls.status.merged')));
    await tester.pumpAndSettle();
    expect(rowCount(), 3);
    await tester.tap(find.byKey(const Key('pulls.status.all')));
    await tester.pumpAndSettle();
    expect(rowCount(), 11);
    expect(find.text('Clear filters'), findsOneWidget);
  });

  testWidgets('project dropdown narrows by project, with removable chips', (tester) async {
    final settings = MemorySettingsStore();
    await pumpApp(tester, settings: settings);
    await openPulls(tester);

    await tester.tap(find.byKey(const Key('projectFilter.button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('projectFilter.search')), 'core');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('projectFilter.nestofar')), findsNothing);
    await tester.tap(find.byKey(const Key('projectFilter.core-be')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(rowCount(), 2); // core-be: one open + one draft
    expect(find.byKey(const Key('pulls.chip.core-be')), findsOneWidget);
    expect(settings.values[PullsController.settingsKey], {
      'projects': ['core-be'],
      'status': 'open',
    });

    await tester.tap(find.byTooltip('Remove core-be filter'));
    await tester.pumpAndSettle();
    expect(rowCount(), 7);
  });

  testWidgets('filters are restored from settings', (tester) async {
    final settings = MemorySettingsStore()
      ..values[PullsController.settingsKey] = {
        'projects': ['expense-tracker'],
        'status': 'merged',
      };
    await pumpApp(tester, settings: settings);
    await openPulls(tester);
    expect(rowCount(), 1);
    expect(find.text('Recurring expenses'), findsWidgets);
  });

  testWidgets('search, empty state, and detail panel actions', (tester) async {
    final links = RecordingLinkOpener();
    await pumpApp(tester, links: links);
    await openPulls(tester);

    await tester.tap(find.byKey(const Key('pr.nestofar#70')));
    await tester.pumpAndSettle();
    final detail = find.byKey(const Key('pulls.detail'));
    expect(find.descendant(of: detail, matching: find.text('Stripe webhook retries')), findsOneWidget);
    expect(find.descendant(of: detail, matching: find.textContaining('Closes #57')), findsOneWidget);
    await tester.tap(find.text('Open on GitHub ↗'));
    expect(links.opened.single.toString(), 'https://github.com/alfinjiji/nestofar/pull/70');

    await tester.enterText(find.byType(EditableText).first, 'webhook');
    await tester.pumpAndSettle();
    expect(rowCount(), 1);
    await tester.enterText(find.byType(EditableText).first, 'nothing-like-this');
    await tester.pumpAndSettle();
    expect(find.text('No pull requests match these filters.'), findsOneWidget);
  });

  test('check durations never go negative and read naturally', () {
    expect(formatCheckDuration(const Duration(seconds: -1)), '0s');
    expect(formatCheckDuration(const Duration(seconds: 21)), '21s');
    expect(formatCheckDuration(const Duration(seconds: 65)), '1m 05s');
    expect(formatCheckDuration(const Duration(minutes: 123)), '2h 03m');
  });

  testWidgets('the detail copies a checkout command for the PR branch', (tester) async {
    final links = RecordingLinkOpener();
    await pumpApp(tester, links: links);
    await tester.tap(find.byKey(const Key('nav.pulls')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('pulls.copyCheckout')));
    await tester.tap(find.byKey(const Key('pulls.copyCheckout')));
    await tester.pumpAndSettle();
    expect(links.copied.single, startsWith('git fetch origin '));
  });

  testWidgets('merges a PR from the detail, with the chosen method', (tester) async {
    final pulls = FakePullRepo();
    await pumpApp(tester, overrides: [pullRepoProvider.overrideWithValue(pulls)]);
    await openPulls(tester);
    await tester.tap(find.byKey(const Key('pr.nestofar#69')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('pulls.merge')));
    await tester.tap(find.byKey(const Key('pulls.merge')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Merge feat/55-privacy into main'), findsOneWidget);
    await tester.tap(find.byKey(const Key('merge.method.squash')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('merge.confirm')));
    await tester.pumpAndSettle();

    expect(pulls.merged.single, (69, MergeMethod.squash));
    expect(find.text('Merged #69 into main'), findsOneWidget);
    expect(rowCount(), 6); // gone from Open
  });

  testWidgets('failing checks block the merge; drafts have no Merge', (tester) async {
    final pulls = FakePullRepo();
    await pumpApp(tester, overrides: [pullRepoProvider.overrideWithValue(pulls)]);
    await openPulls(tester);
    await tester.tap(find.byKey(const Key('pr.nestofar#70')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('pulls.merge')));
    await tester.tap(find.byKey(const Key('pulls.merge')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('merge.blocked')), findsOneWidget);
    expect(find.text('Changes were requested.'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('merge.confirm'))).onPressed, isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(pulls.merged, isEmpty);

    await tester.tap(find.byKey(const Key('pr.core-be#409')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pulls.merge')), findsNothing);
  });

  testWidgets('merge failures show GitHub\'s reason and keep the dialog', (tester) async {
    final failing = _FailingMerge();
    await pumpApp(tester, overrides: [pullRepoProvider.overrideWithValue(failing)]);
    await openPulls(tester);
    await tester.tap(find.byKey(const Key('pr.nestofar#69')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('pulls.merge')));
    await tester.tap(find.byKey(const Key('pulls.merge')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const Key('merge.confirm')));
    await tester.pumpAndSettle();
    expect(find.text('Pull request is not mergeable'), findsOneWidget);
    expect(failing.deletedBranches, isEmpty);
  });

  testWidgets('offers only the repo\'s merge methods and deletes the branch when asked', (tester) async {
    final pulls = FakePullRepo([
      for (final p in Seed.pulls())
        if (p.number == 69)
          PullRequest(
            id: p.id,
            projectId: p.projectId,
            repo: p.repo,
            number: p.number,
            title: p.title,
            author: p.author,
            state: p.state,
            updatedAt: p.updatedAt,
            checks: p.checks,
            checkRuns: p.checkRuns,
            headRef: p.headRef,
            headRefId: p.headRefId,
            mergeable: Mergeable.mergeable,
            mergeMethods: const [MergeMethod.squash],
          )
        else
          p,
    ]);
    await pumpApp(tester, overrides: [pullRepoProvider.overrideWithValue(pulls)]);
    await openPulls(tester);
    await tester.tap(find.byKey(const Key('pr.nestofar#69')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('pulls.merge')));
    await tester.tap(find.byKey(const Key('pulls.merge')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('merge.method.merge')), findsNothing);
    expect(find.byKey(const Key('merge.method.squash')), findsOneWidget);
    await tester.tap(find.byKey(const Key('merge.deleteBranch')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('merge.confirm')));
    await tester.pumpAndSettle();
    expect(pulls.merged.single, (69, MergeMethod.squash));
    expect(pulls.deletedBranches, ['feat/55-privacy']);
    expect(find.text('Merged #69 into main and deleted feat/55-privacy'), findsOneWidget);
  });

  testWidgets('the detail copies the PR link', (tester) async {
    final links = RecordingLinkOpener();
    await pumpApp(tester, links: links);
    await openPulls(tester);
    await tester.tap(find.byKey(const Key('pr.nestofar#70')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('pulls.copyLink')));
    await tester.tap(find.byKey(const Key('pulls.copyLink')));
    await tester.pumpAndSettle();
    expect(links.copied.single, 'https://github.com/alfinjiji/nestofar/pull/70');
  });

  testWidgets('Sync now in the title bar refreshes the board and the PRs from any screen', (tester) async {
    final pulls = FakePullRepo();
    await pumpApp(tester, overrides: [pullRepoProvider.overrideWithValue(pulls)]);
    await openPulls(tester);
    expect(find.text('Synced just now'), findsOneWidget);
    await tester.tap(find.byKey(const Key('titlebar.sync')));
    await tester.pumpAndSettle();
    expect(pulls.refreshes, 1);
    expect(find.text('Synced with GitHub'), findsOneWidget);
  });

  group('update branch', _branchTests);
}

Future<FakePullRepo> _openBehind(
  WidgetTester tester, {
  int behindBy = 4,
  RecordingLinkOpener? links,
  List<PullRequest>? pulls,
}) async {
  final repo = FakePullRepo(pulls)..behind['nestofar#70'] = behindBy;
  await pumpApp(tester, links: links, overrides: [pullRepoProvider.overrideWithValue(repo)]);
  await tester.tap(find.byKey(const Key('nav.pulls')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('pr.nestofar#70')));
  await tester.pumpAndSettle();
  return repo;
}

/// #70 rebuilt with other branch facts.
List<PullRequest> _seventy({bool canUpdate = true, Mergeable mergeable = Mergeable.mergeable}) => [
  for (final p in Seed.pulls())
    if (p.number == 70)
      PullRequest(
        id: p.id,
        projectId: p.projectId,
        repo: p.repo,
        number: p.number,
        title: p.title,
        author: p.author,
        state: p.state,
        updatedAt: p.updatedAt,
        headRef: p.headRef,
        baseRef: p.baseRef,
        headRefOid: p.headRefOid,
        viewerCanUpdateBranch: canUpdate,
        mergeable: mergeable,
      )
    else
      p,
];

bool _enabled(WidgetTester tester, String key) =>
    tester.widget<ButtonStyleButton>(find.byKey(Key(key))).enabled;

void _branchTests() {
  testWidgets('an up to date branch has no banner and can merge', (tester) async {
    await _openBehind(tester, behindBy: 0);
    expect(find.byKey(const Key('pulls.outdated')), findsNothing);
    expect(_enabled(tester, 'pulls.merge'), isTrue);
  });

  testWidgets('an outdated branch blocks merging and updates with a merge commit', (tester) async {
    final pulls = await _openBehind(tester);
    expect(find.text('4 commits behind main'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const Key('pulls.mergeOff')),
      200,
      scrollable: find.descendant(
        of: find.byKey(const Key('pulls.detail')),
        matching: find.byType(Scrollable),
      ),
    );
    expect(_enabled(tester, 'pulls.merge'), isFalse);

    pulls.updateGate = Completer<void>();
    await tester.ensureVisible(find.byKey(const Key('pulls.updateBranch')));
    await tester.tap(find.byKey(const Key('pulls.updateBranch')));
    await tester.pump();
    expect(find.text('Updating…'), findsOneWidget);
    expect(_enabled(tester, 'pulls.updateBranch'), isFalse);

    pulls.updateGate!.complete();
    await tester.pumpAndSettle();
    expect(pulls.updatedBranches.single, (70, BranchUpdateMethod.merge));
    expect(find.text('Updated #70 from main'), findsOneWidget);
    expect(find.byKey(const Key('pulls.outdated')), findsNothing);
  });

  testWidgets('rebase is chosen from the menu and confirmed first', (tester) async {
    final pulls = await _openBehind(tester, behindBy: 1);
    expect(find.text('1 commit behind main'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('pulls.updateMenu')));
    await tester.tap(find.byKey(const Key('pulls.updateMenu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pulls.update.rebase')));
    await tester.pumpAndSettle();
    expect(pulls.updatedBranches, isEmpty);
    await tester.tap(find.byKey(const Key('pulls.rebaseConfirm')));
    await tester.pumpAndSettle();
    expect(pulls.updatedBranches.single, (70, BranchUpdateMethod.rebase));
  });

  testWidgets("GitHub's reason is shown when the update is refused", (tester) async {
    final pulls = await _openBehind(tester);
    pulls.refuseUpdate = 'Head branch was modified';
    await tester.ensureVisible(find.byKey(const Key('pulls.updateBranch')));
    await tester.tap(find.byKey(const Key('pulls.updateBranch')));
    await tester.pumpAndSettle();
    expect(find.text('Head branch was modified'), findsOneWidget);
    expect(find.byKey(const Key('pulls.outdated')), findsOneWidget);
  });

  testWidgets('conflicts link to GitHub instead of offering an update', (tester) async {
    final links = RecordingLinkOpener();
    await _openBehind(
      tester,
      links: links,
      pulls: _seventy(mergeable: Mergeable.conflicting),
    );
    expect(find.byKey(const Key('pulls.updateBranch')), findsNothing);
    await tester.ensureVisible(find.byKey(const Key('pulls.resolve')));
    await tester.tap(find.byKey(const Key('pulls.resolve')));
    await tester.pumpAndSettle();
    expect(links.opened.single.toString(), 'https://github.com/alfinjiji/nestofar/pull/70');
  });

  testWidgets('without permission the banner has no button', (tester) async {
    await _openBehind(tester, pulls: _seventy(canUpdate: false));
    expect(find.byKey(const Key('pulls.outdated')), findsOneWidget);
    expect(find.byKey(const Key('pulls.updateBranch')), findsNothing);
  });
}

class _FailingMerge extends FakePullRepo {
  @override
  Future<AppResult<void>> merge(PullRequest pr, MergeMethod method) async =>
      const Err(UnknownFailure('Pull request is not mergeable'));
}
