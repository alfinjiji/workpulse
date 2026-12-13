import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:workpulse_core/workpulse_core.dart';

/// Writes log records to `<dir>/workpulse.log`, rotating at [maxBytes] and
/// keeping [keep] old files. Every line passes through [maskSecrets].
class RotatingLogSink {
  RotatingLogSink(this.directory, {this.maxBytes = 5 * 1024 * 1024, this.keep = 3});

  final Directory directory;
  final int maxBytes;
  final int keep;

  File get current => File(p.join(directory.path, 'workpulse.log'));

  void write(LogRecord r) {
    directory.createSync(recursive: true);
    final line = StringBuffer('${r.time.toIso8601String()} ${r.level.name} ${r.loggerName}: ${r.message}');
    if (r.error != null) line.write(' | ${r.error}');
    if (r.stackTrace != null) line.write('\n${r.stackTrace}');
    _rotateIfNeeded();
    current.writeAsStringSync('${maskSecrets(line.toString())}\n', mode: FileMode.append, flush: true);
  }

  void _rotateIfNeeded() {
    if (!current.existsSync() || current.lengthSync() < maxBytes) return;
    for (var i = keep - 1; i >= 1; i--) {
      final f = File('${current.path}.$i');
      if (f.existsSync()) f.renameSync('${current.path}.${i + 1}');
    }
    final oldest = File('${current.path}.${keep + 1}');
    if (oldest.existsSync()) oldest.deleteSync();
    current.renameSync('${current.path}.1');
  }
}

/// The log folder: [defaultLogDirectory] on Linux, inside the app's own
/// support folder on Android, which has no `$HOME`.
Future<Directory> appLogDirectory({bool? android, Future<Directory> Function()? support}) async {
  if (!(android ?? Platform.isAndroid)) return defaultLogDirectory();
  final root = await (support ?? getApplicationSupportDirectory)();
  return Directory(p.join(root.path, 'logs'));
}

/// `~/.local/share/workpulse/logs` on Linux.
Directory defaultLogDirectory() {
  final home = Platform.environment['HOME'] ?? '.';
  final dataHome = Platform.environment['XDG_DATA_HOME'] ?? p.join(home, '.local', 'share');
  return Directory(p.join(dataHome, 'workpulse', 'logs'));
}

void setupLogging({Directory? directory, Level level = Level.INFO}) {
  final sink = RotatingLogSink(directory ?? defaultLogDirectory());
  Logger.root.level = level;
  Logger.root.onRecord.listen((r) {
    try {
      sink.write(r);
    } on FileSystemException {
      // Logging must never crash the app.
    }
  });
}
