import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/platform/desktop_integration.dart';

void main() {
  late Directory tmp;
  late Map<String, String> env;
  late List<String> refreshed;
  const id = AppImageIntegration.appId;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('wp-desktop');
    final appDir = Directory('${tmp.path}/mount');
    for (final size in AppImageIntegration.iconSizes) {
      File('${appDir.path}/usr/share/icons/hicolor/$size/apps/$id.png')
        ..createSync(recursive: true)
        ..writeAsStringSync('png $size');
    }
    File('${appDir.path}/usr/share/icons/hicolor/scalable/apps/$id.svg')
      ..createSync(recursive: true)
      ..writeAsStringSync('<svg/>');
    env = {
      'APPIMAGE': '${tmp.path}/My Apps/workpulse.AppImage',
      'APPDIR': appDir.path,
      'XDG_DATA_HOME': '${tmp.path}/share',
    };
    refreshed = [];
  });
  tearDown(() => tmp.delete(recursive: true));

  AppImageIntegration integration() => AppImageIntegration(env: env, refresh: (d) async => refreshed.add(d));

  test('adds a menu entry for the AppImage and copies its icons', () async {
    expect(await integration().install(), isTrue);
    final entry = File('${tmp.path}/share/applications/$id.desktop').readAsStringSync();
    expect(entry, contains('Exec="${tmp.path}/My Apps/workpulse.AppImage" %U'));
    expect(entry, contains('Icon=$id'));
    expect(entry, contains('StartupWMClass=$id'));
    expect(File('${tmp.path}/share/icons/hicolor/256x256/apps/$id.png').readAsStringSync(), 'png 256x256');
    expect(File('${tmp.path}/share/icons/hicolor/scalable/apps/$id.svg').existsSync(), isTrue);
    expect(refreshed, ['${tmp.path}/share/applications']);
  });

  test('a second launch changes nothing; a moved AppImage rewrites the entry', () async {
    await integration().install();
    expect(await integration().install(), isFalse);

    env['APPIMAGE'] = '${tmp.path}/elsewhere/workpulse.AppImage';
    expect(await integration().install(), isTrue);
    expect(integration().desktopFile.readAsStringSync(), contains('elsewhere/workpulse.AppImage'));
  });

  test('quotes characters the Exec key treats specially', () {
    expect(
      AppImageIntegration.desktopEntry(r'/home/a$b/x"y.AppImage'),
      contains(r'Exec="/home/a\\$b/x\\"y.AppImage" %U'),
    );
  });

  test('does nothing outside an AppImage', () async {
    env.remove('APPIMAGE');
    expect(await integration().install(), isFalse);
    expect(Directory('${tmp.path}/share').existsSync(), isFalse);
  });

  test('uninstall removes what install wrote', () async {
    await integration().install();
    await integration().uninstall();
    expect(integration().desktopFile.existsSync(), isFalse);
    expect(File('${tmp.path}/share/icons/hicolor/256x256/apps/$id.png').existsSync(), isFalse);
  });
}
