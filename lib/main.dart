import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'core/logging/app_logging.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  setupLogging();
  Logger('main').info('WorkPulse starting');
  // The window is made frameless in linux/runner/my_application.cc; the
  // title bar uses window_manager for minimise / maximise / close / drag.
  runApp(const ProviderScope(child: WorkPulseApp()));
}
