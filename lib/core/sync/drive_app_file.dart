import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:workpulse_core/workpulse_core.dart';

/// One file in Drive's hidden `appDataFolder` (scope `drive.appdata`),
/// invisible in the user's Drive.
class DriveAppDataFile {
  DriveAppDataFile(this._client, {required this.name, required this.label});

  final String name;

  /// What it holds, for messages: "notes sync".
  final String label;
  final Future<http.Client> Function() _client;
  String? _fileId;

  /// Null when there is no file yet.
  Future<String?> read() async {
    final id = await _find();
    if (id == null) return null;
    final res = await _send(
      http.Request('GET', Uri.https('www.googleapis.com', '/drive/v3/files/$id', {'alt': 'media'})),
    );
    return res.body;
  }

  Future<void> write(String body) async {
    final id = await _find();
    if (id != null) {
      final req =
          http.Request(
              'PATCH',
              Uri.https('www.googleapis.com', '/upload/drive/v3/files/$id', {'uploadType': 'media'}),
            )
            ..headers['content-type'] = 'application/json'
            ..body = body;
      await _send(req);
      return;
    }
    const boundary = 'workpulse-notes-boundary';
    final req =
        http.Request(
            'POST',
            Uri.https('www.googleapis.com', '/upload/drive/v3/files', {
              'uploadType': 'multipart',
              'fields': 'id',
            }),
          )
          ..headers['content-type'] = 'multipart/related; boundary=$boundary'
          ..body = [
            '--$boundary',
            'Content-Type: application/json; charset=UTF-8',
            '',
            jsonEncode({
              'name': name,
              'parents': ['appDataFolder'],
            }),
            '--$boundary',
            'Content-Type: application/json',
            '',
            body,
            '--$boundary--',
            '',
          ].join('\r\n');
    final res = await _send(req);
    _fileId = (jsonDecode(res.body) as Map)['id'] as String?;
  }

  /// Forgets which file it is, so the next call takes the oldest of that name
  /// (two devices may each have created one).
  void forget() => _fileId = null;

  Future<String?> _find() async {
    if (_fileId != null) return _fileId;
    final res = await _send(
      http.Request(
        'GET',
        Uri.https('www.googleapis.com', '/drive/v3/files', {
          'spaces': 'appDataFolder',
          'q': "name = '$name' and trashed = false",
          'fields': 'files(id)',
          'orderBy': 'createdTime',
        }),
      ),
    );
    final files = ((jsonDecode(res.body) as Map)['files'] as List?) ?? const [];
    return _fileId = files.isEmpty ? null : (files.first as Map)['id'] as String?;
  }

  Future<http.Response> _send(http.Request req) async {
    final client = await _client();
    final http.Response res;
    try {
      res = await http.Response.fromStream(await client.send(req));
    } on AppFailure {
      rethrow;
    } on Object catch (e) {
      throw NetworkFailure("Couldn't reach Google Drive: $e");
    }
    if (res.statusCode == 401) {
      throw const AuthFailure('Google sign-in expired: reconnect in Settings → Accounts');
    }
    if (res.statusCode == 403) {
      throw AuthFailure('Reconnect Google in Settings → Accounts to allow $label (drive.appdata)');
    }
    if (res.statusCode == 404) {
      _fileId = null;
      throw NotFoundFailure('The $label file disappeared; it will be recreated');
    }
    if (res.statusCode >= 400) throw NetworkFailure('Google Drive error ${res.statusCode}');
    return res;
  }
}
