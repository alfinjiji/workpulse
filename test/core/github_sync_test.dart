import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workpulse/core/github/github_client.dart';
import 'package:workpulse/core/sync/github_sync.dart';
import 'package:workpulse/core/sync/github_sync_repo.dart';
import 'package:workpulse_core/workpulse_core.dart';

/// Just enough of GitHub's REST API: the user, repo creation and contents
/// with sha checks.
class FakeGitHub {
  var repoExists = false;
  Map<String, Object?>? createdWith;
  final files = <String, ({String text, String sha})>{};
  var shaCounter = 0;

  http.Client get client => MockClient((req) async {
    final path = req.url.path;
    http.Response json(Object? body, [int status = 200]) => http.Response(jsonEncode(body), status);
    if (path == '/user') return json({'login': 'octo'});
    if (path == '/repos/octo/workpulse-sync') {
      return repoExists ? json({'private': true}) : json({'message': 'Not Found'}, 404);
    }
    if (path == '/user/repos' && req.method == 'POST') {
      createdWith = jsonDecode(req.body) as Map<String, Object?>;
      repoExists = true;
      return json({}, 201);
    }
    const prefix = '/repos/octo/workpulse-sync/contents/';
    if (path.startsWith(prefix)) {
      final name = path.substring(prefix.length);
      final f = files[name];
      if (req.method == 'GET') {
        if (f == null) return json({'message': 'Not Found'}, 404);
        return json({
          'sha': f.sha,
          'encoding': 'base64',
          'size': f.text.length,
          'content': base64.encode(utf8.encode(f.text)),
        });
      }
      if (req.method == 'PUT') {
        final b = jsonDecode(req.body) as Map<String, Object?>;
        if (f != null && b['sha'] != f.sha) return json({'message': 'does not match'}, 409);
        if (f == null && b['sha'] != null) return json({'message': 'Not Found'}, 404);
        final sha = 'sha${++shaCounter}';
        files[name] = (text: utf8.decode(base64.decode(b['content']! as String)), sha: sha);
        return json({
          'content': {'sha': sha},
        }, f == null ? 201 : 200);
      }
    }
    return json({'message': 'unexpected $path'}, 500);
  });

  GitHubSyncRepo repo() => GitHubSyncRepo(GitHubClient(http: client, token: () async => 't'));
}

KdfParams _kdf() => KdfParams(salt: randomBytes(16), memoryKiB: 64, iterations: 1);

void main() {
  late FakeGitHub gh;
  setUp(() => gh = FakeGitHub());

  test('the sync repo is created private on first use', () async {
    expect(await gh.repo().fullName(), 'octo/workpulse-sync');
    expect(gh.createdWith?['private'], true);
  });

  test('a vault set up on one device opens on another through GitHub', () async {
    final desktop = EncryptedVaultRepo(GitHubVaultStore(gh.repo()), newKdf: _kdf);
    await desktop.create('pass phrase');
    await desktop.add(
      'p',
      const NewSecret(env: VaultEnv.prod, label: 'db', kind: SecretKind.password, secret: 'hunter2'),
    );
    expect(gh.files['vault.json']!.text, isNot(contains('hunter2')));

    final phone = EncryptedVaultRepo(GitHubVaultStore(gh.repo()));
    expect(await phone.unlock('pass phrase'), isA<Ok<void, AppFailure>>());
    final entries = (await phone.list('p') as Ok<List<VaultEntry>, AppFailure>).value;
    expect(await phone.reveal(entries.single.id), const Ok<String, AppFailure>('hunter2'));
  });

  test('two devices editing the vault at once both land', () async {
    final a = GitHubVaultStore(gh.repo()), b = GitHubVaultStore(gh.repo());
    final meta = VaultMeta(kdf: _kdf(), verifier: Sealed(randomBytes(8), randomBytes(8)));
    await a.create(meta);
    VaultRow row(String id) =>
        VaultRow(id: id, env: 'prod', label: id, kind: 'token', secretCt: 'x', nonce: 'n', updatedAt: '');
    await b.readMeta(); // b now holds an old sha
    await a.append('p', row('one'));
    await b.append('p', row('two')); // conflict → re-read → write
    expect((await GitHubVaultStore(gh.repo()).rows('p')).map((r) => r.id), ['one', 'two']);
  });

  test('notes go up sealed with the vault key and wait while it is locked', () async {
    final vault = EncryptedVaultRepo(MemoryVaultStore(), newKdf: _kdf);
    await vault.create('pass phrase');
    final remote = GitHubNotesRemote(gh.repo(), vault, locked: () => 'Unlock the vault');
    final file = NotesSyncFile(
      notes: [
        SyncRecord(id: 'n', updatedAt: DateTime.utc(2026), data: const {'title': 'Secret plan'}),
      ],
    );
    await remote.write(file);
    expect(gh.files['notes.json']!.text, isNot(contains('Secret plan')));
    expect((await remote.read())!.notes.single.data['title'], 'Secret plan');

    // Unchanged: no new commit.
    final sha = gh.files['notes.json']!.sha;
    await remote.write(file);
    expect(gh.files['notes.json']!.sha, sha);

    vault.lock();
    expect(remote.read(), throwsA(isA<SyncSideUnavailable>()));
  });
}
