import 'dart:async';
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'core/logging/app_logging.dart';
import 'core/logging/crash_reporting.dart';
import 'core/platform/desktop_integration.dart';
import 'core/providers.dart';
import 'features/update/data/github_updater.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  setupLogging();
  final log = Logger('main')..info('WorkPulse $kAppVersion starting');

  // Uncaught errors go to the log, and to Sentry only if the user opted in.
  final crashes = CrashReporter(release: kAppVersion);
  final flutterError = FlutterError.onError;
  FlutterError.onError = (details) {
    log.severe('Flutter error', details.exception, details.stack);
    crashes.capture(details.exception, details.stack);
    flutterError?.call(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    log.severe('Uncaught error', error, stack);
    crashes.capture(error, stack);
    return true;
  };

  // AppImage: add WorkPulse to the app menu (and keep the entry pointing at
  // this file if it moved). The .deb installs its entry system-wide.
  if (!kDemoBuild) unawaited(AppImageIntegration().install());

  // The window is made frameless in linux/runner/my_application.cc; the
  // title bar uses window_manager for minimise / maximise / close / drag.
  runApp(
    ProviderScope(
      overrides: [
        launchedAtLoginProvider.overrideWithValue(args.contains('--autostart')),
        crashReporterProvider.overrideWithValue(crashes),
      ],
      child: const WorkPulseApp(),
    ),
  );
}
