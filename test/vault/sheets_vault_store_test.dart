import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workpulse/features/vault/data/sheets_vault_repo.dart';
import 'package:workpulse_core/workpulse_core.dart';

/// Just enough of the Sheets + Drive REST APIs, in memory. Records every
/// request body so tests can check what leaves the machine.
class FakeGoogle {
  final tabs = <String, List<List<String>>>{};
  final tabIds = <String, int>{};
  final bodies = <String>[];
  final hidden = <String>{};
  String? sheetId;

  late final client = MockClient((req) async {
    bodies.add(req.body);
    final path = Uri.decodeComponent(req.url.path);
    Map<String, Object?> body() => req.body.isEmpty ? {} : jsonDecode(req.body) as Map<String, Object?>;
    http.Response ok(Object j) => http.Response(jsonEncode(j), 200);

    if (path == '/drive/v3/files') {
      return ok({
        'files': [
          if (sheetId != null) {'id': sheetId},
        ],
      });
    }
    if (path == '/v4/spreadsheets' && req.method == 'POST') {
      final sheets = (body()['sheets']! as List).cast<Map<String, Object?>>();
      // Like Google: at least one tab must be visible.
      if (sheets.every((s) => (s['properties']! as Map)['hidden'] == true)) {
        return http.Response(
          '{"error":{"code":400,"message":"You can\'t hide all the sheets in a document."}}',
          400,
        );
      }
      sheetId = 'S1';
      for (final s in sheets) {
        final p = (s as Map)['properties'] as Map;
        _addTab(p['title'] as String);
        if (p['hidden'] == true) hidden.add(p['title'] as String);
      }
      return ok({'spreadsheetId': sheetId});
    }
    if (sheetId == null || !path.startsWith('/v4/spreadsheets/$sheetId')) return http.Response('{}', 404);
    final rest = path.substring('/v4/spreadsheets/$sheetId'.length);
    if (rest.isEmpty) {
      return ok({
        'sheets': [
          for (final e in tabIds.entries)
            {
              'properties': {'title': e.key, 'sheetId': e.value},
            },
        ],
      });
    }
    if (rest == ':batchUpdate') {
      final replies = <Object>[];
      for (final r in (body()['requests']! as List).cast<Map<String, Object?>>()) {
        if (r['addSheet'] case {'properties': {'title': final String t}}) {
          replies.add({
            'addSheet': {
              'properties': {'sheetId': _addTab(t)},
            },
          });
        } else if (r['deleteDimension'] case {'range': final Map<String, Object?> range}) {
          final tab = tabIds.entries.firstWhere((e) => e.value == range['sheetId']).key;
          tabs[tab]!.removeRange(range['startIndex']! as int, range['endIndex']! as int);
          replies.add({});
        } else {
          replies.add({});
        }
      }
      return ok({'replies': replies});
    }
    if (rest == '/values:batchUpdate') {
      for (final d in (body()['data']! as List).cast<Map<String, Object?>>()) {
        _put(d['range']! as String, d['values']! as List);
      }
      return ok({});
    }
    if (rest.startsWith('/values/')) {
      var range = rest.substring('/values/'.length);
      if (range.endsWith(':append')) {
        range = range.substring(0, range.length - ':append'.length);
        final (tab, _) = _parse(range);
        tabs[tab]!.addAll([for (final r in body()['values']! as List) (r as List).cast<String>()]);
        return ok({});
      }
      if (req.method == 'PUT') {
        _put(range, body()['values']! as List);
        return ok({});
      }
      final (tab, start) = _parse(range);
      final rows = tabs[tab] ?? [];
      return ok({'values': rows.length < start ? <List<String>>[] : rows.sublist(start - 1)});
    }
    return http.Response('{}', 400);
  });

  int _addTab(String t) {
    tabs[t] = [];
    return tabIds[t] = tabIds.length;
  }

  /// `'tab'!A2:J` → (tab, 2)
  (String, int) _parse(String range) {
    final i = range.lastIndexOf('!');
    var tab = range.substring(0, i);
    if (tab.startsWith("'")) tab = tab.substring(1, tab.length - 1).replaceAll("''", "'");
    final start = int.tryParse(RegExp(r'^[A-Z]+(\d*)').firstMatch(range.substring(i + 1))!.group(1)!) ?? 1;
    return (tab, start);
  }

  void _put(String range, List<Object?> values) {
    final (tab, start) = _parse(range);
    final rows = tabs[tab]!;
    for (var k = 0; k < values.length; k++) {
      while (rows.length < start + k) {
        rows.add([]);
      }
      rows[start - 1 + k] = (values[k]! as List).cast<String>();
    }
  }
}

KdfParams _fastKdf() => KdfParams(salt: randomBytes(16), memoryKiB: 64, iterations: 1);

void main() {
  late FakeGoogle google;
  SheetsVaultStore store({String? id}) {
    var saved = id;
    return SheetsVaultStore(
      client: () async => google.client,
      readSheetId: () async => saved,
      writeSheetId: (v) async => saved = v,
    );
  }

  setUp(() => google = FakeGoogle());

  test('Sheet layout: hidden _meta, one tab per project, header and hidden id column', () async {
    final repo = EncryptedVaultRepo(store(), newKdf: _fastKdf);
    await repo.create('correct horse battery');
    await repo.add(
      'shop',
      const NewSecret(env: VaultEnv.prod, label: 'Stripe', kind: SecretKind.apiKey, secret: 'sk_live_PLAIN'),
    );
    expect(google.hidden, {'_meta'});
    expect(google.tabs['README']!.first, ['WorkPulse Vault']); // the visible tab Google requires
    expect(await store().projects(), ['shop']);
    expect(google.tabs['_meta']!.map((r) => r.first), ['version', 'kdf', 'verifier_ct', 'verifier_nonce']);
    expect(google.tabs['shop']!.first, VaultRow.columns);
    final row = google.tabs['shop']![1];
    expect(row.sublist(1, 5), ['prod', 'Stripe', 'apiKey', '']);
    expect(google.bodies.any((b) => b.contains('"hiddenByUser":true')), isTrue);
  });

  test('a second machine finds the Sheet on Drive and decrypts; edits and deletes hit one row', () async {
    final a = EncryptedVaultRepo(store(), newKdf: _fastKdf);
    await a.create('correct horse battery');
    final one = (await a.add(
      'shop',
      const NewSecret(env: VaultEnv.dev, label: 'DB', kind: SecretKind.password, secret: 'hunter2'),
    )).valueOrNull!;
    await a.add(
      'shop',
      const NewSecret(env: VaultEnv.dev, label: 'Redis', kind: SecretKind.password, secret: 'r3dis'),
    );

    final b = EncryptedVaultRepo(store(), newKdf: _fastKdf); // no saved sheet id
    expect((await b.unlock('correct horse battery')).isOk, isTrue);
    final entries = (await b.list('shop')).valueOrNull!;
    expect(entries.map((e) => e.label), ['DB', 'Redis']);
    expect((await b.reveal(entries.last.id)).valueOrNull, 'r3dis');

    await a.update(
      one.id,
      const NewSecret(env: VaultEnv.dev, label: 'DB', kind: SecretKind.password, secret: 'hunter3'),
    );
    await a.delete((await a.list('shop')).valueOrNull!.last.id);
    final after = (await b.list('shop')).valueOrNull!;
    expect(after.single.label, 'DB');
    expect((await b.reveal(after.single.id)).valueOrNull, 'hunter3');
  });

  test('a row written one column to the right is read where it is, repaired, and reveals', () async {
    final a = EncryptedVaultRepo(store(), newKdf: _fastKdf);
    await a.create('correct horse battery');
    await a.add(
      'shop',
      const NewSecret(
        env: VaultEnv.prod,
        label: 'prod',
        kind: SecretKind.password,
        secret: 's3cret',
        username: 'me',
      ),
    );
    // What Sheets' append did: the whole row one column right, column A blank.
    google.tabs['shop']![1] = ['', ...google.tabs['shop']![1]];

    final b = EncryptedVaultRepo(store(), newKdf: _fastKdf);
    await b.unlock('correct horse battery');
    final e = (await b.list('shop')).valueOrNull!.single;
    expect((e.env, e.label, e.kind, e.username), (VaultEnv.prod, 'prod', SecretKind.password, 'me'));
    expect(e.updatedAt.year, DateTime.now().year);
    expect((await b.reveal(e.id)).valueOrNull, 's3cret');
    final fixed = google.tabs['shop']![1];
    expect(fixed.sublist(1, 5), ['prod', 'prod', 'password', 'me']);
    expect(fixed.length, 11);
    expect(fixed.last, ''); // the stray cell is cleared

    // New rows go to an explicit row, starting in column A.
    await b.add(
      'shop',
      const NewSecret(env: VaultEnv.dev, label: 'DB', kind: SecretKind.password, secret: 'x'),
    );
    expect(google.tabs['shop']![2].sublist(1, 3), ['dev', 'DB']);
    expect(google.bodies.any((body) => body.contains(':append')), isFalse);
    await b.delete((await b.list('shop')).valueOrNull!.first.id);
    expect((await b.list('shop')).valueOrNull!.single.label, 'DB');
  });

  test('no request to Google ever carries plaintext or the passphrase', () async {
    final repo = EncryptedVaultRepo(store(), newKdf: _fastKdf);
    await repo.create('correct horse battery');
    final e = (await repo.add(
      'shop',
      const NewSecret(
        env: VaultEnv.prod,
        label: 'Stripe',
        kind: SecretKind.apiKey,
        secret: 'sk_live_PLAINTEXT_1',
      ),
    )).valueOrNull!;
    await repo.update(
      e.id,
      const NewSecret(
        env: VaultEnv.prod,
        label: 'Stripe',
        kind: SecretKind.apiKey,
        secret: 'sk_live_PLAINTEXT_2',
      ),
    );
    await repo.changePassphrase('another passphrase');
    final key = (await repo.recoveryKey()).valueOrNull!;
    final all = google.bodies.join('\n') + jsonEncode(google.tabs);
    for (final secret in [
      'PLAINTEXT_1',
      'PLAINTEXT_2',
      'correct horse',
      'another passphrase',
      key.substring(6),
    ]) {
      expect(all, isNot(contains(secret)), reason: secret);
    }
  });

  test('change passphrase is one batch request', () async {
    final repo = EncryptedVaultRepo(store(), newKdf: _fastKdf);
    await repo.create('one');
    await repo.add('a', const NewSecret(env: VaultEnv.dev, label: 'x', kind: SecretKind.note, secret: '1'));
    await repo.add('b', const NewSecret(env: VaultEnv.dev, label: 'y', kind: SecretKind.note, secret: '2'));
    final before = google.bodies.length;
    await repo.changePassphrase('two');
    final writes = google.bodies.sublist(before).where((b) => b.isNotEmpty).toList();
    expect(writes, hasLength(1));
    expect(writes.single, contains('"data"'));
  });

  test('a row whose id was cleared still lists, and gets its id back', () async {
    final repo = EncryptedVaultRepo(store(), newKdf: _fastKdf);
    await repo.create('pw');
    await repo.add(
      'shop',
      const NewSecret(env: VaultEnv.dev, label: 'DB', kind: SecretKind.password, secret: 's'),
    );
    google.tabs['shop']![1][0] = '';
    final entries = (await repo.list('shop')).valueOrNull!;
    expect(entries.single.label, 'DB');
    expect(google.tabs['shop']![1][0], isNotEmpty);
    expect((await repo.reveal(entries.single.id)).valueOrNull, 's');
  });

  test('a tab added by another machine is found without a restart', () async {
    final a = EncryptedVaultRepo(store(), newKdf: _fastKdf);
    await a.create('pw');
    final b = EncryptedVaultRepo(store(id: google.sheetId), newKdf: _fastKdf);
    await b.unlock('pw');
    expect((await b.list('shop')).valueOrNull, isEmpty); // caches the tab list
    await a.add(
      'shop',
      const NewSecret(env: VaultEnv.dev, label: 'DB', kind: SecretKind.password, secret: 's'),
    );
    expect((await b.list('shop')).valueOrNull!.single.label, 'DB');
  });

  test('columns are read by header name', () async {
    final repo = EncryptedVaultRepo(store(), newKdf: _fastKdf);
    await repo.create('pw');
    await repo.add(
      'shop',
      const NewSecret(env: VaultEnv.prod, label: 'DB', kind: SecretKind.password, secret: 's'),
    );
    // Someone inserted a column after "label".
    for (final r in google.tabs['shop']!) {
      r.insert(3, r == google.tabs['shop']!.first ? 'comment' : '');
    }
    final e = (await repo.list('shop')).valueOrNull!.single;
    expect((e.label, e.env, e.kind), ('DB', VaultEnv.prod, SecretKind.password));
    expect((await repo.reveal(e.id)).valueOrNull, 's');
  });

  test('Google errors become failures', () async {
    final s = SheetsVaultStore(
      client: () async => MockClient((_) async => http.Response('{"error":{"message":"nope"}}', 401)),
      readSheetId: () async => 'S1',
      writeSheetId: (_) async {},
    );
    expect((await EncryptedVaultRepo(s).exists()).errorOrNull, isA<AuthFailure>());
  });
}
