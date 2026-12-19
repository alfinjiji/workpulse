import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

class MemoryNotesRemote implements NotesSyncRemote {
  NotesSyncFile? file;
  Object? fail;
  var writes = 0;

  @override
  Future<NotesSyncFile?> read() async {
    if (fail case final f?) throw f;
    return file;
  }

  @override
  Future<void> write(NotesSyncFile f) async {
    file = f;
    writes++;
  }
}

class MemoryNotesLocal implements NotesSyncLocal {
  final notes_ = <String, LocalRecord>{};

  void edit(String id, String title, DateTime at) => notes_[id] = LocalRecord(
    SyncRecord(id: id, updatedAt: at, data: {'title': title, 'body': ''}),
    notes_[id]?.syncedHash,
  );

  @override
  Future<List<LocalRecord>> notes() async => [...notes_.values];
  @override
  Future<List<LocalRecord>> stickies() async => const [];
  @override
  Future<List<LocalRecord>> todos() async => const [];

  @override
  Future<void> apply({
    required List<SyncRecord> notes,
    required List<SyncRecord> stickies,
    required List<SyncRecord> todos,
    required Map<String, String> readHashes,
  }) async {
    notes_
      ..clear()
      ..addAll({for (final r in notes) r.id: LocalRecord(r, r.hash)});
  }

  Map<String, Object?> titles() => {
    for (final l in notes_.values)
      if (!l.record.deleted) l.record.id: l.record.data['title'],
  };
}

class MemoryConfigRemote implements ConfigSyncRemote {
  String? text;
  @override
  Future<String?> read() async => text;
  @override
  Future<void> write(String t) async => text = t;
}

class MemoryConfigLocal implements ConfigSyncLocal {
  final items = {for (final k in ConfigKind.values) k: <String, ConfigItem>{}};
  String? file;

  void edit(String id, String name, DateTime at) => items[ConfigKind.repo]![id] = ConfigItem(
    SyncRecord(id: id, updatedAt: at, data: {'name': name}),
    syncedHash: items[ConfigKind.repo]![id]?.syncedHash,
  );

  Map<String, Object?> names() => {
    for (final i in items[ConfigKind.repo]!.values)
      if (!i.record.deleted) i.record.id: i.record.data['name'],
  };

  @override
  Future<ConfigItems> read() async => {
    for (final k in ConfigKind.values) k: [...items[k]!.values],
  };
  @override
  Future<void> backup() async {}
  @override
  Future<void> apply(ConfigRecords merged, {required ConfigItems read}) async {
    for (final k in ConfigKind.values) {
      items[k] = {for (final r in merged[k]!) r.id: ConfigItem(r, syncedHash: r.hash)};
    }
  }

  @override
  Future<String?> syncedFile() async => file;
  @override
  Future<void> setSyncedFile(String id) async => file = id;
  @override
  Future<void> forgetSyncState() async => file = null;
}

VaultRow row(String id, String at, {String label = 'token'}) =>
    VaultRow(id: id, env: 'prod', label: label, kind: 'token', secretCt: 'ct-$id', nonce: 'n', updatedAt: at);

void main() {
  var clock = DateTime.utc(2026, 12, 1, 9);
  DateTime tick() => clock = clock.add(const Duration(minutes: 1));

  group('MultiNotesRemote', () {
    test('a note written through one backend reaches a device on the other', () async {
      final google = MemoryNotesRemote(), github = MemoryNotesRemote();
      final desktop = MemoryNotesLocal(), phone = MemoryNotesLocal();

      // The desktop syncs through both, the phone through GitHub only.
      final both = MultiNotesRemote([('Google', google), ('GitHub', github)], clock: () => clock);
      final onlyGitHub = MultiNotesRemote([('GitHub', github)], clock: () => clock);

      desktop.edit('d1', 'from desktop', tick());
      await NotesSync(desktop, both, clock: () => clock).sync();
      phone.edit('p1', 'from phone', tick());
      await NotesSync(phone, onlyGitHub, clock: () => clock).sync();
      expect(phone.titles(), {'d1': 'from desktop', 'p1': 'from phone'});

      await NotesSync(desktop, both, clock: () => clock).sync();
      expect(desktop.titles(), {'d1': 'from desktop', 'p1': 'from phone'});
      expect(google.file!.notes.map((r) => r.id), ['d1', 'p1']);
    });

    test('the newest edit wins when the two backends disagree', () async {
      final google = MemoryNotesRemote(), github = MemoryNotesRemote();
      final old = tick(), newer = tick();
      google.file = NotesSyncFile(
        notes: [
          SyncRecord(id: 'n', updatedAt: old, data: const {'title': 'old'}),
        ],
      );
      github.file = NotesSyncFile(
        notes: [
          SyncRecord(id: 'n', updatedAt: newer, data: const {'title': 'new'}),
        ],
      );
      final merged = await MultiNotesRemote([('Google', google), ('GitHub', github)]).read();
      expect(merged!.notes.single.data['title'], 'new');
    });

    test('a backend that fails is skipped, named in the warning, and not written', () async {
      final google = MemoryNotesRemote(),
          github = MemoryNotesRemote()
            ..fail = const SyncSideUnavailable('Unlock the vault to sync notes through GitHub');
      final local = MemoryNotesLocal()..edit('a', 'A', tick());
      final report = await NotesSync(
        local,
        MultiNotesRemote([('Google', google), ('GitHub', github)]),
      ).sync();
      expect(report.warning, contains('Unlock the vault'));
      expect(google.writes, 1);
      expect(github.writes, 0);
    });

    test('with every backend unavailable the sync fails with the reason', () async {
      final github = MemoryNotesRemote()..fail = const SyncSideUnavailable('Unlock the vault');
      final local = MemoryNotesLocal()..edit('a', 'A', tick());
      expect(
        NotesSync(local, MultiNotesRemote([('GitHub', github)])).sync(),
        throwsA(isA<VaultFailure>().having((f) => f.message, 'message', 'Unlock the vault')),
      );
    });

    test('a write conflict (another device wrote) is retried once', () async {
      final remote = _ConflictOnce();
      final local = MemoryNotesLocal()..edit('a', 'A', tick());
      await NotesSync(local, remote).sync();
      expect(remote.writes, 2);
    });
  });

  group('MultiConfigRemote', () {
    late MemoryVaultStore store;
    late EncryptedVaultRepo vaultA, vaultB;

    setUp(() async {
      store = MemoryVaultStore();
      EncryptedVaultRepo vault() => EncryptedVaultRepo(
        store,
        newKdf: () => KdfParams(salt: randomBytes(16), memoryKiB: 64, iterations: 1),
      );
      vaultA = vault();
      vaultB = vault();
      await vaultA.create('first passphrase');
      await vaultB.unlock('first passphrase');
    });

    test('settings from a device on each backend end up in both copies', () async {
      final google = MemoryConfigRemote(), github = MemoryConfigRemote();
      final desktop = MemoryConfigLocal(), phone = MemoryConfigLocal(), laptop = MemoryConfigLocal();

      laptop.edit('r1', 'via google', tick());
      expect(await ConfigSync(laptop, google, vaultA, clock: () => clock).sync(), isA<ConfigSynced>());
      phone.edit('r2', 'via github', tick());
      expect(await ConfigSync(phone, github, vaultB, clock: () => clock).sync(), isA<ConfigSynced>());

      final both = MultiConfigRemote([('Google', google), ('GitHub', github)], vaultA, clock: () => clock);
      expect(await ConfigSync(desktop, both, vaultA, clock: () => clock).sync(), isA<ConfigSynced>());
      expect(desktop.names(), {'r1': 'via google', 'r2': 'via github'});
      expect(google.text, github.text);
      expect(github.text, isNot(contains('via')));

      await ConfigSync(phone, github, vaultB, clock: () => clock).sync();
      expect(phone.names(), {'r1': 'via google', 'r2': 'via github'});
    });

    test('a copy from a newer format is handed over untouched', () async {
      final google = MemoryConfigRemote()..text = '{"v": 99}';
      final github = MemoryConfigRemote();
      final local = MemoryConfigLocal()..edit('r', 'x', tick());
      await ConfigSync(local, github, vaultA, clock: () => clock).sync();
      final before = github.text;
      final both = MultiConfigRemote([('Google', google), ('GitHub', github)], vaultA);
      expect(await ConfigSync(local, both, vaultA).sync(), isA<ConfigSyncOutdated>());
      expect(github.text, before);
    });
  });

  group('MirroredVaultStore', () {
    late MemoryVaultStore sheets, repo;
    late MemoryVaultMirrorBase base;
    late MirroredVaultStore store;

    setUp(() {
      sheets = MemoryVaultStore();
      repo = MemoryVaultStore();
      base = MemoryVaultMirrorBase();
      store = MirroredVaultStore(sheets, repo, base, clock: () => clock);
    });

    test('an existing vault is copied to the empty store', () async {
      final vault = EncryptedVaultRepo(
        sheets,
        newKdf: () => KdfParams(salt: randomBytes(16), memoryKiB: 64, iterations: 1),
      );
      await vault.create('pass phrase');
      await vault.add(
        'p',
        const NewSecret(env: VaultEnv.prod, label: 'db', kind: SecretKind.password, secret: 's3'),
      );

      final mirrored = EncryptedVaultRepo(store);
      expect(await mirrored.exists(), const Ok<bool, AppFailure>(true));
      expect(repo.meta, isNotNull);
      expect(repo.tabs['p']!.single.label, 'db');
      expect(await mirrored.unlock('pass phrase'), isA<Ok<void, AppFailure>>());
    });

    test('rows are reconciled three ways: new copied, deleted removed, newest kept', () async {
      final vault = EncryptedVaultRepo(
        sheets,
        newKdf: () => KdfParams(salt: randomBytes(16), memoryKiB: 64, iterations: 1),
      );
      await vault.create('pass phrase');
      sheets.tabs['p'] = [row('keep', '2026-01-01T00:00:00Z'), row('gone', '2026-01-01T00:00:00Z')];
      await store.readMeta(); // copies to the repo, remembers both rows

      // The phone (repo only) adds one, deletes one, edits one.
      repo.tabs['p'] = [
        row('keep', '2026-02-01T00:00:00Z', label: 'edited'),
        row('new', '2026-02-01T00:00:00Z'),
      ];
      // The desktop (sheets) adds one too.
      sheets.tabs['p']!.add(row('desk', '2026-02-02T00:00:00Z'));

      final rows = await store.rows('p');
      expect({for (final r in rows) r.id: r.label}, {'keep': 'edited', 'new': 'token', 'desk': 'token'});
      expect({for (final r in repo.tabs['p']!) r.id}, {'keep', 'new', 'desk'});
      expect(base.base['p'], {'keep', 'new', 'desk'});
    });

    test('two different vaults are never merged', () async {
      KdfParams kdf() => KdfParams(salt: randomBytes(16), memoryKiB: 64, iterations: 1);
      await EncryptedVaultRepo(sheets, newKdf: kdf).create('one');
      await EncryptedVaultRepo(repo, newKdf: kdf).create('two');
      repo.tabs['p'] = [row('phone', '2026-01-01T00:00:00Z')];

      await store.readMeta();
      expect(store.problem, contains('different vault'));
      await store.append('p', row('desk', '2026-01-02T00:00:00Z'));
      expect(repo.tabs['p']!.map((r) => r.id), ['phone']);
    });

    test('a failed mirror write is put right by the next reconcile', () async {
      await EncryptedVaultRepo(
        sheets,
        newKdf: () => KdfParams(salt: randomBytes(16), memoryKiB: 64, iterations: 1),
      ).create('pass phrase');
      final flaky = _FlakyStore(repo);
      store = MirroredVaultStore(sheets, flaky, base, clock: () => clock);
      await store.readMeta();

      flaky.down = true;
      await store.append('p', row('a', '2026-01-01T00:00:00Z'));
      expect(store.problem, contains("Couldn't sync"));
      flaky.down = false;
      await store.reconcile(force: true);
      expect(repo.tabs['p']!.map((r) => r.id), ['a']);
      expect(store.problem, isNull);
    });
  });

  test('SealedTextFile round-trips and rejects other files', () {
    final blob = SealedBlob(Sealed(Uint8List.fromList([1, 2, 3]), Uint8List.fromList([4, 5])), 'fp');
    final back = SealedTextFile.decode(SealedTextFile.encode(blob));
    expect(back.keyFingerprint, 'fp');
    expect(back.sealed.cipherText, [1, 2, 3]);
    expect(() => SealedTextFile.decode('{"v": 2}'), throwsFormatException);
  });
}

class _ConflictOnce implements NotesSyncRemote {
  var writes = 0;
  @override
  Future<NotesSyncFile?> read() async => null;
  @override
  Future<void> write(NotesSyncFile file) async {
    writes++;
    if (writes == 1) throw const ConflictFailure('changed');
  }
}

class _FlakyStore implements VaultStore {
  _FlakyStore(this._inner);
  final VaultStore _inner;
  var down = false;

  Future<T> _do<T>(Future<T> Function() f) => down ? Future.error(const NetworkFailure('offline')) : f();

  @override
  Future<VaultMeta?> readMeta() => _do(_inner.readMeta);
  @override
  Future<void> create(VaultMeta meta) => _do(() => _inner.create(meta));
  @override
  Future<List<VaultRow>> rows(String projectId) => _do(() => _inner.rows(projectId));
  @override
  Future<void> append(String projectId, VaultRow row) => _do(() => _inner.append(projectId, row));
  @override
  Future<void> update(String projectId, VaultRow row) => _do(() => _inner.update(projectId, row));
  @override
  Future<void> delete(String projectId, String rowId) => _do(() => _inner.delete(projectId, rowId));
  @override
  Future<List<String>> projects() => _do(_inner.projects);
  @override
  Future<void> rewriteAll(VaultMeta meta, Map<String, List<VaultRow>> rows) =>
      _do(() => _inner.rewriteAll(meta, rows));
}
