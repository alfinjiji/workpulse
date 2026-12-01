import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/file_saver.dart';
import 'package:workpulse/core/secure_storage.dart';
import 'package:workpulse/app.dart';
import 'package:workpulse/core/link_opener.dart';
import 'package:workpulse/core/platform/capabilities.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/settings_store.dart';
import 'package:workpulse/core/shell/window_controls.dart';
import 'package:workpulse/features/notes/presentation/notes_controller.dart';
import 'package:workpulse_core/workpulse_core.dart';

/// Pumps the full app at desktop size with fakes and no artificial latency.
/// Signed in by default; pass `signedIn: false` to start on the login screen.
Future<ProviderContainer> pumpApp(
  WidgetTester tester, {
  List<dynamic> overrides = const [],
  NoopWindowControls? window,
  RecordingLinkOpener? links,
  MemorySettingsStore? settings,
  RecordingFileSaver? files,
  MemorySecureStore? keyring,
  Capabilities capabilities = Capabilities.linux,
  bool signedIn = true,
  GitHubAuth? auth,
  Size size = const Size(1440, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final container = ProviderContainer(
    overrides: [
      githubDemoProvider.overrideWithValue(true),
      demoLatencyProvider.overrideWithValue(Duration.zero),
      resourceIntervalProvider.overrideWithValue(Duration.zero),
      vaultAutoLockProvider.overrideWithValue(null),
      clipboardClearDelayProvider.overrideWithValue(Duration.zero),
      autosaveDelayProvider.overrideWithValue(Duration.zero),
      capabilitiesProvider.overrideWithValue(capabilities),
      windowControlsProvider.overrideWithValue(window ?? NoopWindowControls()),
      linkOpenerProvider.overrideWithValue(links ?? RecordingLinkOpener()),
      settingsStoreProvider.overrideWithValue(settings ?? MemorySettingsStore()),
      secureStoreProvider.overrideWithValue(keyring ?? MemorySecureStore()),
      fileSaverProvider.overrideWithValue(files ?? RecordingFileSaver()),
      githubAuthProvider.overrideWithValue(
        auth ?? FakeGitHubAuth(signedIn: signedIn ? FakeGitHubAuth.account : null),
      ),
      ...overrides.cast(),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const WorkPulseApp()));
  await tester.pumpAndSettle();
  return container;
}

/// Drags [from] onto [to] with a real pointer gesture (Draggable needs moves).
Future<void> dragOnto(WidgetTester tester, Finder from, Finder to) async {
  final gesture = await tester.startGesture(tester.getCenter(from));
  await tester.pump(const Duration(milliseconds: 50));
  await gesture.moveBy(const Offset(10, 10));
  await tester.pump(const Duration(milliseconds: 50));
  await gesture.moveTo(tester.getCenter(to));
  await tester.pump(const Duration(milliseconds: 50));
  await gesture.up();
  await tester.pumpAndSettle();
}
