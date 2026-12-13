import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'core/logging/app_logging.dart';
import 'core/logging/crash_reporting.dart';
import 'core/providers.dart';
import 'features/update/data/github_updater.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final logs = await appLogDirectory();
  setupLogging(directory: logs);
  final log = Logger('main')..info('WorkPulse $kAppVersion starting');

  // Uncaught errors go to the log, and become a GitHub `crash` issue only if
  // the user opted in (Settings → Updates → Send crash reports).
  final crashes = CrashReporter(release: kAppVersion, channel: detectInstallKind().name, logDirectory: logs);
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

  // Linux: the window is made frameless in linux/runner/my_application.cc; the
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
