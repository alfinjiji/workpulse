import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/app.dart';
import 'package:workpulse/core/platform/capabilities.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/shell/window_controls.dart';

/// Pumps the full app at desktop size with fakes and no artificial latency.
Future<ProviderContainer> pumpApp(
  WidgetTester tester, {
  List<dynamic> overrides = const [],
  NoopWindowControls? window,
  Capabilities capabilities = Capabilities.linux,
  Size size = const Size(1440, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final container = ProviderContainer(
    overrides: [
      demoLatencyProvider.overrideWithValue(Duration.zero),
      resourceIntervalProvider.overrideWithValue(Duration.zero),
      capabilitiesProvider.overrideWithValue(capabilities),
      windowControlsProvider.overrideWithValue(window ?? NoopWindowControls()),
      ...overrides.cast(),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const WorkPulseApp()));
  await tester.pumpAndSettle();
  return container;
}
