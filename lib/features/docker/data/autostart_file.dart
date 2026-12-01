import 'dart:io';

import 'package:path/path.dart' as p;

/// `~/.config/autostart/workpulse.desktop`: starts WorkPulse on login with
/// `--autostart`, which brings the last project back up.
class AutostartFile {
  AutostartFile({Map<String, String>? env, String? executable})
    : _env = env ?? Platform.environment,
      _exe = executable ?? _launcher(env ?? Platform.environment);

  /// Under an AppImage the executable lives in a temporary mount that is gone
  /// after logout, so start the `.AppImage` file itself (the updater keeps
  /// that path when it swaps in a new version).
  static String _launcher(Map<String, String> env) {
    final appImage = env['APPIMAGE'] ?? '';
    return appImage.isNotEmpty ? appImage : Platform.resolvedExecutable;
  }

  final Map<String, String> _env;
  final String _exe;

  static const flag = '--autostart';

  File get file {
    final config = _env['XDG_CONFIG_HOME'] ?? p.join(_env['HOME'] ?? '', '.config');
    return File(p.join(config, 'autostart', 'workpulse.desktop'));
  }

  String get contents =>
      '''
[Desktop Entry]
Type=Application
Name=WorkPulse
Comment=Boards, PRs and your local stack
Exec="$_exe" $flag
Terminal=false
X-GNOME-Autostart-enabled=true
''';

  Future<void> set(bool enabled) async {
    final f = file;
    if (enabled) {
      await f.parent.create(recursive: true);
      await f.writeAsString(contents);
    } else if (f.existsSync()) {
      await f.delete();
    }
  }
}
