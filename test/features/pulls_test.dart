import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/link_opener.dart';
import 'package:workpulse/core/settings_store.dart';
import 'package:workpulse/features/pulls/presentation/pulls_controller.dart';
import 'package:workpulse/features/pulls/presentation/pulls_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
}
