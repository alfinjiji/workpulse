import 'dart:io';

/// Where the runner PAT comes from: `github.token` next to config.json (written by WorkPulse,
/// mode 0600, #51), else the `WP_RUNNER_PAT` environment variable (infra/runners/.env on a host
/// set up by hand). The file is reread when it changes, so a rotated PAT is used without a
/// restart.
class PatSource {
  PatSource({required this.file, String? env}) : _env = (env ?? '').trim();

  final File file;
  final String _env;
  DateTime? _mtime;
  bool _fromFile = false;
  bool _polled = false;
  String _value = '';

  /// The current PAT; empty when there is none.
  String get value => _value;

  /// `github.token`, `WP_RUNNER_PAT` or null (none).
  String? get source => _value.isEmpty ? null : (_fromFile ? 'github.token' : 'WP_RUNNER_PAT');

  /// Reads the file if it is new or changed (or gone). Returns the PAT when it differs from the
  /// previous one (the first call returns whatever there is), else null.
  String? poll() {
    var next = _env;
    var fromFile = false;
    try {
      final stat = file.statSync();
      if (stat.type == FileSystemEntityType.notFound) {
        _mtime = null;
      } else {
        if (_polled && _fromFile && stat.modified == _mtime) return null;
        _mtime = stat.modified;
        final v = file.readAsStringSync().trim();
        if (v.isNotEmpty) {
          next = v;
          fromFile = true;
        }
      }
    } on FileSystemException {
      // Unreadable (permissions): fall back to the environment.
    }
    final changed = !_polled || next != _value;
    _polled = true;
    _value = next;
    _fromFile = fromFile;
    return changed ? next : null;
  }
}
