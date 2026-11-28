import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/logging/app_logging.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  setupLogging();
  Logger('main').info('WorkPulse starting');
  runApp(const ProviderScope(child: WorkPulseApp()));
}
