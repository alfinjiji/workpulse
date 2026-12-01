import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

/// Puts an AppImage in the app menu: writes
/// `~/.local/share/applications/dev.workpulse.workpulse.desktop` pointing at
/// the `.AppImage` file and copies the icons out of the mounted image into
/// `~/.local/share/icons/hicolor`. The `.deb` installs its own system-wide.
///
/// Runs at every start, so moving or renaming the AppImage fixes itself, and
/// it only rewrites files that changed. The updater keeps the AppImage's
/// path, so updates need nothing here.
class AppImageIntegration {
  AppImageIntegration({Map<String, String>? env, Future<void> Function(String dir)? refresh})
    : _env = env ?? Platform.environment,
      _refresh = refresh ?? _updateDesktopDatabase;

  static const appId = 'dev.workpulse.workpulse';
  static const iconSizes = ['48x48', '128x128', '256x256', '512x512'];

  final Map<String, String> _env;
  final Future<void> Function(String dir) _refresh;
  static final _log = Logger('desktop');

  String? get _appImage => _nonEmpty(_env['APPIMAGE']);
  String? get _appDir => _nonEmpty(_env['APPDIR']);

  String get _dataHome => _nonEmpty(_env['XDG_DATA_HOME']) ?? p.join(_env['HOME'] ?? '', '.local', 'share');

  File get desktopFile => File(p.join(_dataHome, 'applications', '$appId.desktop'));

  /// The menu entry for the AppImage at [appImage].
  static String desktopEntry(String appImage) =>
      '''
[Desktop Entry]
Type=Application
Name=WorkPulse
GenericName=Developer workspace
Comment=GitHub boards, local Docker projects, a vault and prod SSH in one window
Exec=${_quote(appImage)} %U
TryExec=${_escape(appImage)}
Icon=$appId
Terminal=false
Categories=Development;
Keywords=github;kanban;docker;ssh;
StartupNotify=true
StartupWMClass=$appId
X-AppImage-Path=${_escape(appImage)}
''';

  /// Writes the menu entry and icons when running from an AppImage.
  /// Returns whether anything changed; never throws.
  Future<bool> install() async {
    final appImage = _appImage;
    final appDir = _appDir;
    if (appImage == null || appDir == null) return false;
    try {
      var changed = await _writeIfDifferent(desktopFile, desktopEntry(appImage));
      for (final (src, dest) in _icons(appDir)) {
        if (!await src.exists()) continue;
        final bytes = await src.readAsBytes();
        if (await dest.exists() && await dest.length() == bytes.length) continue;
        await dest.parent.create(recursive: true);
        await dest.writeAsBytes(bytes, flush: true);
        changed = true;
      }
      if (changed) {
        _log.info('Added WorkPulse to the app menu (${desktopFile.path})');
        await _refresh(desktopFile.parent.path);
      }
      return changed;
    } on FileSystemException catch (e) {
      _log.warning('Could not add WorkPulse to the app menu: $e');
      return false;
    }
  }

  /// Removes the menu entry and icons [install] wrote.
  Future<void> uninstall() async {
    final appDir = _appDir ?? '';
    for (final f in [desktopFile, for (final (_, dest) in _icons(appDir)) dest]) {
      if (await f.exists()) await f.delete();
    }
  }

  List<(File, File)> _icons(String appDir) {
    (File, File) icon(String size, String ext) => (
      File(p.join(appDir, 'usr', 'share', 'icons', 'hicolor', size, 'apps', '$appId.$ext')),
      File(p.join(_dataHome, 'icons', 'hicolor', size, 'apps', '$appId.$ext')),
    );
    return [for (final s in iconSizes) icon(s, 'png'), icon('scalable', 'svg')];
  }

  static Future<bool> _writeIfDifferent(File f, String contents) async {
    if (await f.exists() && await f.readAsString() == contents) return false;
    await f.parent.create(recursive: true);
    await f.writeAsString(contents, flush: true);
    return true;
  }

  static Future<void> _updateDesktopDatabase(String dir) async {
    try {
      await Process.run('update-desktop-database', [dir]);
    } on ProcessException {
      // Optional: GNOME and KDE also notice new entries on their own.
    }
  }

  static String? _nonEmpty(String? v) => v == null || v.isEmpty ? null : v;

  /// Desktop Entry spec: backslash escapes in string values.
  static String _escape(String v) => v.replaceAll(r'\', r'\\');

  /// Desktop Entry spec: a quoted Exec argument escapes `"`, `` ` ``, `$` and `\`.
  static String _quote(String v) {
    final inner = v.replaceAllMapped(RegExp(r'["`$\\]'), (m) => '\\${m[0]}');
    return '"${_escape(inner)}"';
  }
}
