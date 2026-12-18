import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:workpulse_core/workpulse_core.dart';

import 'drive_app_file.dart';

/// The agents relay files in Drive's hidden app folder (`drive.appdata`).
class DriveRelay implements RelayDrive {
  DriveRelay(this._client);

  final Future<http.Client> Function() _client;
  final _files = <String, DriveAppDataFile>{};

  DriveAppDataFile _file(String name) =>
      _files[name] ??= DriveAppDataFile(_client, name: name, label: 'phone relay');

  @override
  Future<List<String>> list(String prefix) async {
    final client = await _client();
    final res = await client.get(
      Uri.https('www.googleapis.com', '/drive/v3/files', {
        'spaces': 'appDataFolder',
        'q': "name contains '${prefix.replaceAll("'", '')}' and trashed = false",
        'fields': 'files(name)',
        'pageSize': '100',
      }),
    );
    if (res.statusCode >= 400) throw NetworkFailure('Google Drive error ${res.statusCode}');
    final files = ((jsonDecode(res.body) as Map)['files'] as List?) ?? const [];
    return {
      for (final f in files)
        if ((f as Map)['name'] case final String n when n.startsWith(prefix)) n,
    }.toList();
  }

  @override
  Future<String?> read(String name) {
    _file(name).forget(); // another device may have rewritten it
    return _file(name).read();
  }

  @override
  Future<void> write(String name, String text) => _file(name).write(text);
}
