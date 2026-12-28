import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/platform/capabilities.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/features/deployments/presentation/deployments_providers.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../helpers/pump_app.dart';

void main() {
  const phone = Size(390, 844);
  final runList = find.descendant(
    of: find.byKey(const Key('deploy.runs')),
    matching: find.byType(Scrollable),
  );

  Future<ProviderContainer> openDeployments(WidgetTester tester, {List<PipelineProject>? pipelines}) async {
    final c = await pumpApp(
      tester,
      size: phone,
      capabilities: Capabilities.android,
      overrides: [
        if (pipelines != null)
          pipelineProjectStoreProvider.overrideWithValue(FakePipelineProjectStore(pipelines)),
      ],
    );
    await tester.tap(find.byKey(const Key('phone.nav.more')));
    await tester.pumpAndSettle();
    return c;
  }

  testWidgets('phone: synced pipelines show Deployments; runs, detail and re-run asking first', (
    tester,
  ) async {
    final c = await openDeployments(tester);
    await tester.tap(find.byKey(const Key('more.deployments')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('deploy.runs')), findsOneWidget);
    expect(tester.takeException(), isNull);

    final project = c.read(enabledPipelinesProvider).value!.first.projectId;
    final runs = (await tester.runAsync(() => c.read(ciProviderProvider).watchRuns(project).first))!;
    final done = runs.firstWhere((r) => !r.isActive);
    await tester.scrollUntilVisible(find.byKey(Key('deploy.run.${done.id}')), 200, scrollable: runList);
    await tester.tap(find.byKey(Key('deploy.run.${done.id}')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('deploy.detail')), findsOneWidget);
    expect(find.byKey(const Key('deploy.cancel')), findsNothing, reason: 'finished runs cannot be cancelled');
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('deploy.rerun')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('deploy.confirm')), findsOneWidget);
    await tester.tap(find.byKey(const Key('deploy.confirm')));
    await tester.pumpAndSettle();
    final after = (await tester.runAsync(() => c.read(ciProviderProvider).watchRuns(project).first))!;
    expect(after.firstWhere((r) => r.id == done.id).isActive, isTrue);

    // Back returns to the list.
    await tester.tap(find.byKey(const Key('deploy.backToList')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('deploy.runs')), findsOneWidget);
  });

  testWidgets('phone: a prod deploy run cannot be re-run here', (tester) async {
    await openDeployments(tester);
    await tester.tap(find.byKey(const Key('more.deployments')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('deploy.project.nestofar')));
    await tester.pumpAndSettle();
    final prod = Seed.runs('nestofar').firstWhere((r) => r.displayTitle == 'Deploy prod (main)');
    await tester.scrollUntilVisible(find.byKey(Key('deploy.run.${prod.id}')), 200, scrollable: runList);
    await tester.tap(find.byKey(Key('deploy.run.${prod.id}')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('deploy.rerun.desktopOnly')), findsOneWidget);
    expect(find.byKey(const Key('deploy.rerun')), findsNothing);
    expect(find.byKey(const Key('deploy.rerunFailed')), findsNothing);
  });

  testWidgets('phone: a running run cancels after asking', (tester) async {
    final c = await openDeployments(tester);
    await tester.tap(find.byKey(const Key('more.deployments')));
    await tester.pumpAndSettle();
    final project = c.read(enabledPipelinesProvider).value!.first.projectId;
    final runs = (await tester.runAsync(() => c.read(ciProviderProvider).watchRuns(project).first))!;
    final active = runs.firstWhere((r) => r.isActive);
    await tester.scrollUntilVisible(find.byKey(Key('deploy.run.${active.id}')), 200, scrollable: runList);
    await tester.tap(find.byKey(Key('deploy.run.${active.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('deploy.cancel')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('deploy.confirm')));
    await tester.pumpAndSettle();
    final after = (await tester.runAsync(() => c.read(ciProviderProvider).watchRuns(project).first))!;
    expect(after.firstWhere((r) => r.id == active.id).isActive, isFalse);
  });

  testWidgets('phone: no synced pipelines, no Deployments entry', (tester) async {
    await openDeployments(tester, pipelines: const []);
    expect(find.byKey(const Key('more.deployments')), findsNothing);
  });
}
