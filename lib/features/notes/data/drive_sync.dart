import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:workpulse_core/workpulse_core.dart';

final _log = Logger('notes-sync');

/// The notes sync file in Drive's hidden `appDataFolder` (scope
/// `drive.appdata`): one JSON file, invisible in the user's Drive.
class DriveNotesRemote implements NotesSyncRemote {
  DriveNotesRemote(this._client);

  static const fileName = 'workpulse-notes.json';
  final Future<http.Client> Function() _client;
  String? _fileId;

  @override
  Future<NotesSyncFile?> read() async {
    final id = await _find();
    if (id == null) return null;
    final res = await _send(
      http.Request('GET', Uri.https('www.googleapis.com', '/drive/v3/files/$id', {'alt': 'media'})),
    );
    if (res.body.trim().isEmpty) return null;
    try {
      return NotesSyncFile.decode(res.body);
    } on FormatException catch (e) {
      _log.warning('unreadable sync file, starting over: $e');
      return null;
    }
  }

  @override
  Future<void> write(NotesSyncFile file) async {
    final id = await _find();
    final body = file.encode();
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
              'name': fileName,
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

  Future<String?> _find() async {
    if (_fileId != null) return _fileId;
    final res = await _send(
      http.Request(
        'GET',
        Uri.https('www.googleapis.com', '/drive/v3/files', {
          'spaces': 'appDataFolder',
          'q': "name = '$fileName' and trashed = false",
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
      throw const AuthFailure('Reconnect Google in Settings → Accounts to allow notes sync (drive.appdata)');
    }
    if (res.statusCode == 404) {
      _fileId = null;
      throw const NotFoundFailure('The notes sync file disappeared; it will be recreated');
    }
    if (res.statusCode >= 400) throw NetworkFailure('Google Drive error ${res.statusCode}');
    return res;
  }
}

/// Runs [NotesSync] at start, a few seconds after local edits, every few
/// minutes, and on demand.
class NotesSyncScheduler {
  NotesSyncScheduler(
    this._sync, {
    required Stream<void> localChanges,
    this.debounce = const Duration(seconds: 5),
    this.every = const Duration(minutes: 5),
  }) {
    _changesSub = localChanges.listen((_) {
      _debounce?.cancel();
      _debounce = Timer(debounce, () => unawaited(syncNow()));
    });
    _periodic = Timer.periodic(every, (_) => unawaited(syncNow()));
  }

  final NotesSync _sync;
  final Duration debounce;
  final Duration every;
  late final StreamSubscription<void> _changesSub;
  late final Timer _periodic;
  Timer? _debounce;
  final status = ValueStream<NotesSyncStatus>(const NotesSyncing());
  DateTime? _last;

  Future<void> syncNow() async {
    status.value = NotesSyncing(last: _last);
    try {
      final r = await _sync.sync();
      _last = r.at;
      status.value = NotesSynced(r.at, conflicts: r.conflicts);
    } on AppFailure catch (f) {
      status.value = NotesSyncError(f.message, last: _last);
    } on Object catch (e) {
      _log.warning('notes sync failed: $e');
      status.value = NotesSyncError('Sync failed: $e', last: _last);
    }
  }

  void dispose() {
    _debounce?.cancel();
    _periodic.cancel();
    unawaited(_changesSub.cancel());
  }
}
