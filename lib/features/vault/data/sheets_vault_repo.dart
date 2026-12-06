import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:workpulse_core/workpulse_core.dart';

/// [VaultStore] on one Google Sheet ("WorkPulse Vault"):
///
/// - a hidden `_meta` tab: `version`, `kdf` (JSON with the salt),
///   `verifier_ct`, `verifier_nonce`;
/// - one tab per project, header row + [VaultRow.columns], with the `id`
///   column hidden.
///
/// Secrets only ever arrive here sealed (see [EncryptedVaultRepo]). Rows are
/// never cached locally; the spreadsheet id is.
class SheetsVaultStore implements VaultStore {
  SheetsVaultStore({
    required Future<http.Client> Function() client,
    required Future<String?> Function() readSheetId,
    required Future<void> Function(String id) writeSheetId,
  }) : _client = client,
       _readId = readSheetId,
       _writeId = writeSheetId;

  static const title = 'WorkPulse Vault';
  static const metaTab = '_meta';

  /// Visible first tab. Google rejects a spreadsheet whose tabs are all
  /// hidden, and `_meta` must stay hidden.
  static const readmeTab = 'README';
  static const _readme = [
    ['WorkPulse Vault'],
    ['Managed by the WorkPulse app. Secrets are encrypted on your device before they are stored here.'],
    ['Edit entries in WorkPulse, not in this sheet. Do not rename or delete tabs.'],
  ];
  static const _mime = 'application/vnd.google-apps.spreadsheet';

  final Future<http.Client> Function() _client;
  final Future<String?> Function() _readId;
  final Future<void> Function(String) _writeId;
  String? _id;

  /// Tab title → numeric sheet id.
  Map<String, int>? _tabs;

  /// The spreadsheet's web address (Settings → Open in Sheets).
  Future<Uri?> url() async {
    final id = await _sheetId(create: false);
    return id == null ? null : Uri.https('docs.google.com', '/spreadsheets/d/$id/edit');
  }

  @override
  Future<VaultMeta?> readMeta() async {
    final id = await _sheetId(create: false);
    if (id == null) return null;
    final values = await _values(id, '$metaTab!A1:B10');
    final m = {
      for (final r in values)
        if (r.length >= 2) '${r[0]}': '${r[1]}',
    };
    if (m['kdf'] == null || m['verifier_ct'] == null) return null;
    return VaultMeta(
      kdf: KdfParams.fromJson(jsonDecode(m['kdf']!) as Map<String, Object?>),
      verifier: Sealed(base64.decode(m['verifier_ct']!), base64.decode(m['verifier_nonce'] ?? '')),
    );
  }

  @override
  Future<void> create(VaultMeta meta) async {
    final id = (await _sheetId(create: true))!;
    await _put(id, '$metaTab!A1:B4', _metaCells(meta));
  }

  @override
  Future<List<String>> projects() async {
    final id = await _sheetId(create: false);
    if (id == null) return const [];
    return (await _tabIds(id)).keys.where((t) => t != metaTab && t != readmeTab).toList();
  }

  @override
  Future<List<VaultRow>> rows(String projectId) async {
    final id = await _sheetId(create: false);
    if (id == null || !await _hasTab(id, projectId)) return const [];
    final values = await _values(id, '${_q(projectId)}!A1:Z');
    return _parse(id, projectId, values);
  }

  /// Whether [tab] exists. A miss re-reads the tab list once: the cached
  /// one may predate a tab added elsewhere.
  Future<bool> _hasTab(String id, String tab) async {
    if ((await _tabIds(id)).containsKey(tab)) return true;
    _tabs = null;
    return (await _tabIds(id)).containsKey(tab);
  }

  /// Rows under the header, matched to [VaultRow.columns] by header name, so
  /// a moved or inserted column doesn't hide rows. A row that lost its id
  /// (column A cleared) gets a new one written back instead of vanishing.
  Future<List<VaultRow>> _parse(String id, String projectId, List<List<Object?>> values) async {
    var header = 0;
    var index = {for (var i = 0; i < VaultRow.columns.length; i++) VaultRow.columns[i]: i};
    for (var r = 0; r < values.length && r < 5; r++) {
      final names = [for (final c in values[r]) '${c ?? ''}'.trim().toLowerCase()];
      if (names.contains('label') && names.contains('secret_ct')) {
        header = r + 1;
        index = {
          for (final c in VaultRow.columns)
            if (names.contains(c)) c: names.indexOf(c),
        };
        break;
      }
    }
    final out = <VaultRow>[];
    final fixes = <Map<String, Object?>>[];
    final idCol = index['id'];
    for (var r = header; r < values.length; r++) {
      final cells = values[r];
      String at(String c) {
        final i = index[c];
        return i == null || i >= cells.length ? '' : '${cells[i] ?? ''}'.trim();
      }

      if (at('label').isEmpty && at('secret_ct').isEmpty) continue; // blank line
      var rowId = at('id');
      if (rowId.isEmpty) {
        if (idCol == null) continue;
        rowId = _newRowId(r);
        fixes.add({
          'range': '${_q(projectId)}!${_col(idCol)}${r + 1}',
          'values': [
            [rowId],
          ],
        });
      }
      out.add(
        VaultRow(
          id: rowId,
          env: at('env'),
          label: at('label'),
          kind: at('kind'),
          username: at('username'),
          secretCt: at('secret_ct'),
          nonce: at('nonce'),
          notes: at('notes'),
          hint: at('hint'),
          updatedAt: at('updated_at'),
        ),
      );
    }
    if (fixes.isNotEmpty) {
      await _send(
        'POST',
        '/v4/spreadsheets/$id/values:batchUpdate',
        body: {'valueInputOption': 'RAW', 'data': fixes},
      );
    }
    return out;
  }

  static String _newRowId(int row) => 'r${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}$row';

  /// 0 → A, 25 → Z.
  static String _col(int i) => String.fromCharCode(65 + i);

  @override
  Future<void> append(String projectId, VaultRow row) async {
    final id = await _ensureTab(projectId);
    await _send(
      'POST',
      '/v4/spreadsheets/$id/values/${Uri.encodeComponent('${_q(projectId)}!A:J')}:append',
      query: {'valueInputOption': 'RAW', 'insertDataOption': 'INSERT_ROWS'},
      body: {
        'values': [row.toCells()],
      },
    );
  }

  @override
  Future<void> update(String projectId, VaultRow row) async {
    final id = await _ensureTab(projectId);
    final n = await _rowNumber(id, projectId, row.id);
    await _put(id, '${_q(projectId)}!A$n:J$n', [row.toCells()]);
  }

  @override
  Future<void> delete(String projectId, String rowId) async {
    final id = await _ensureTab(projectId);
    final n = await _rowNumber(id, projectId, rowId);
    await _batch(id, [
      {
        'deleteDimension': {
          'range': {'sheetId': _tabs![projectId], 'dimension': 'ROWS', 'startIndex': n - 1, 'endIndex': n},
        },
      },
    ]);
  }

  @override
  Future<void> rewriteAll(VaultMeta meta, Map<String, List<VaultRow>> rows) async {
    final id = (await _sheetId(create: false))!;
    await _send(
      'POST',
      '/v4/spreadsheets/$id/values:batchUpdate',
      body: {
        'valueInputOption': 'RAW',
        'data': [
          {'range': '$metaTab!A1:B4', 'values': _metaCells(meta)},
          for (final e in rows.entries)
            if (e.value.isNotEmpty)
              {
                'range': '${_q(e.key)}!A2:J${e.value.length + 1}',
                'values': [for (final r in e.value) r.toCells()],
              },
        ],
      },
    );
  }

  // ---------------------------------------------------------------------------

  static List<List<String>> _metaCells(VaultMeta m) => [
    ['version', '1'],
    ['kdf', jsonEncode(m.kdf.toJson())],
    ['verifier_ct', base64.encode(m.verifier.cipherText)],
    ['verifier_nonce', base64.encode(m.verifier.nonce)],
  ];

  /// A tab name quoted for A1 notation.
  static String _q(String tab) => "'${tab.replaceAll("'", "''")}'";

  Future<String?> _sheetId({required bool create}) async {
    if (_id != null) return _id;
    var id = await _readId();
    // Another machine may have created it: drive.file still sees files this
    // app (same OAuth client) created.
    id ??= await _findOnDrive();
    if (id == null && create) id = await _createSheet();
    if (id != null) {
      _id = id;
      await _writeId(id);
    }
    return id;
  }

  Future<String?> _findOnDrive() async {
    final j = await _send(
      'GET',
      '/drive/v3/files',
      host: 'www.googleapis.com',
      query: {
        'q': "name = '$title' and mimeType = '$_mime' and trashed = false",
        'orderBy': 'createdTime',
        'fields': 'files(id)',
        'spaces': 'drive',
      },
    );
    final files = (j['files'] as List?) ?? const [];
    return files.isEmpty ? null : (files.first as Map)['id'] as String?;
  }

  Future<String> _createSheet() async {
    final j = await _send(
      'POST',
      '/v4/spreadsheets',
      body: {
        'properties': {'title': title},
        'sheets': [
          {
            'properties': {'title': readmeTab, 'index': 0},
          },
          {
            'properties': {'title': metaTab, 'hidden': true},
          },
        ],
      },
    );
    _tabs = null;
    final id = j['spreadsheetId'] as String;
    await _put(id, '$readmeTab!A1:A3', _readme);
    return id;
  }

  Future<Map<String, int>> _tabIds(String id) async {
    if (_tabs != null) return _tabs!;
    final j = await _send(
      'GET',
      '/v4/spreadsheets/$id',
      query: {'fields': 'sheets.properties(sheetId,title)'},
    );
    return _tabs = {
      for (final s in (j['sheets'] as List? ?? const []).cast<Map<String, Object?>>())
        (s['properties']! as Map)['title'] as String: (s['properties']! as Map)['sheetId'] as int,
    };
  }

  /// The project's tab, created with its header row and hidden id column.
  Future<String> _ensureTab(String projectId) async {
    final id = (await _sheetId(create: false)) ?? (throw const NotFoundFailure('No vault yet'));
    if (await _hasTab(id, projectId)) return id;
    final j = await _batch(id, [
      {
        'addSheet': {
          'properties': {'title': projectId},
        },
      },
    ]);
    final sheetId =
        (((j['replies'] as List).first as Map)['addSheet'] as Map)['properties']['sheetId'] as int;
    _tabs![projectId] = sheetId;
    await _put(id, '${_q(projectId)}!A1:J1', [VaultRow.columns]);
    await _batch(id, [
      {
        'updateDimensionProperties': {
          'range': {'sheetId': sheetId, 'dimension': 'COLUMNS', 'startIndex': 0, 'endIndex': 1},
          'properties': {'hiddenByUser': true},
          'fields': 'hiddenByUser',
        },
      },
      {
        'updateSheetProperties': {
          'properties': {
            'sheetId': sheetId,
            'gridProperties': {'frozenRowCount': 1},
          },
          'fields': 'gridProperties.frozenRowCount',
        },
      },
    ]);
    return id;
  }

  /// 1-based sheet row of [rowId] (row 1 is the header).
  Future<int> _rowNumber(String id, String projectId, String rowId) async {
    final ids = await _values(id, '${_q(projectId)}!A:A');
    final i = ids.indexWhere((r) => r.isNotEmpty && r.first == rowId);
    if (i < 1) throw const NotFoundFailure('That entry is no longer in the Sheet');
    return i + 1;
  }

  Future<List<List<Object?>>> _values(String id, String range) async {
    final j = await _send('GET', '/v4/spreadsheets/$id/values/${Uri.encodeComponent(range)}');
    return [for (final r in (j['values'] as List? ?? const [])) (r as List).cast<Object?>()];
  }

  Future<void> _put(String id, String range, List<List<String>> values) => _send(
    'PUT',
    '/v4/spreadsheets/$id/values/${Uri.encodeComponent(range)}',
    query: {'valueInputOption': 'RAW'},
    body: {'values': values},
  );

  Future<Map<String, Object?>> _batch(String id, List<Map<String, Object?>> requests) =>
      _send('POST', '/v4/spreadsheets/$id:batchUpdate', body: {'requests': requests});

  Future<Map<String, Object?>> _send(
    String method,
    String path, {
    String host = 'sheets.googleapis.com',
    Map<String, String>? query,
    Object? body,
  }) async {
    final client = await _client();
    final req = http.Request(method, Uri(scheme: 'https', host: host, path: path, queryParameters: query));
    if (body != null) {
      req.headers['content-type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    final http.Response res;
    try {
      res = await http.Response.fromStream(await client.send(req));
    } on AppFailure {
      rethrow;
    } on Object catch (e) {
      throw NetworkFailure("Couldn't reach Google: $e");
    }
    if (res.statusCode == 401) throw const AuthFailure('Google sign-in expired: connect again in Settings');
    if (res.statusCode == 404) {
      _id = null;
      _tabs = null;
      throw const NotFoundFailure('The vault Sheet was not found (deleted or another Google account?)');
    }
    if (res.statusCode == 429) {
      throw RateLimitedFailure(
        DateTime.now().add(const Duration(minutes: 1)),
        'Google is rate limiting; try again shortly',
      );
    }
    if (res.statusCode >= 400) throw NetworkFailure('Google error ${res.statusCode}: ${_message(res.body)}');
    return res.body.isEmpty ? const {} : (jsonDecode(res.body) as Map).cast<String, Object?>();
  }

  static String _message(String body) {
    try {
      return (((jsonDecode(body) as Map)['error'] as Map)['message'] as String?) ?? body;
    } on Object {
      return body;
    }
  }
}
