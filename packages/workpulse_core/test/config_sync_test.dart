import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

/// The shared Drive file.
class MemoryRemote implements ConfigSyncRemote {
  String? text;
  var writes = 0;

  /// Runs right after a write, to play another device writing at once.
  void Function()? afterWrite;

  @override
  Future<String?> read() async => text;

  @override
  Future<void> write(String body) async {
    text = body;
    writes++;
    final hook = afterWrite;
    afterWrite = null;
    hook?.call();
  }
}

/// One device's settings.
class MemoryLocal implements ConfigSyncLocal {
  final items = {for (final k in ConfigKind.values) k: <String, ConfigItem>{}};
  var backups = 0;
  String? file;

  @override
  Future<String?> syncedFile() async => file;

  @override
  Future<void> setSyncedFile(String id) async => file = id;

  @override
  Future<void> forgetSyncState() async {
    file = null;
    for (final kind in ConfigKind.values) {
      items[kind] = {
        for (final i in items[kind]!.values)
          if (!i.record.deleted) i.record.id: ConfigItem(i.record, seed: i.seed, inUse: i.inUse),
      };
    }
  }

  void edit(ConfigKind kind, String id, Map<String, Object?> data, DateTime at) =>
      items[kind]![id] = ConfigItem(
        SyncRecord(id: id, updatedAt: at, data: data),
        syncedHash: items[kind]![id]?.syncedHash,
      );

  void seed(ConfigKind kind, String id, Map<String, Object?> data, {bool inUse = false}) =>
      items[kind]![id] = ConfigItem(
        SyncRecord(id: id, updatedAt: DateTime.utc(1970), data: data),
        seed: true,
        inUse: inUse,
      );

  void delete(ConfigKind kind, String id, DateTime at) => items[kind]![id] = ConfigItem(
    SyncRecord(id: id, updatedAt: at, deleted: true, data: const {}),
    syncedHash: items[kind]![id]?.syncedHash,
  );

  /// The live items of [kind], as id → `name`.
  Map<String, Object?> names(ConfigKind kind) => {
    for (final i in items[kind]!.values)
      if (!i.record.deleted) i.record.id: i.record.data['name'],
  };

  @override
  Future<ConfigItems> read() async => {
    for (final k in ConfigKind.values) k: [...items[k]!.values],
  };

  @override
  Future<void> backup() async => backups++;

  @override
  Future<void> apply(ConfigRecords merged, {required ConfigItems read}) async {
    for (final kind in ConfigKind.values) {
      items[kind] = {
        for (final r in merged[kind]!)
          r.id: ConfigItem(r, syncedHash: r.hash, inUse: items[kind]![r.id]?.inUse ?? false),
      };
    }
  }
}

Map<String, Object?> server(String name, {String host = 'h.example', String project = 'p'}) => {
  'projectId': project,
  'name': name,
  'host': host,
  'port': 22,
  'user': 'deploy',
};

void main() {
  late MemoryVaultStore store;
  late MemoryRemote remote;
  late MemoryLocal a, b;
  late EncryptedVaultRepo vaultA, vaultB;
  var clock = DateTime.utc(2026, 12, 1, 9);

  EncryptedVaultRepo vault() =>
      EncryptedVaultRepo(store, newKdf: () => KdfParams(salt: randomBytes(16), memoryKiB: 64, iterations: 1));
  ConfigSync syncA() => ConfigSync(a, remote, vaultA, clock: () => clock);
  ConfigSync syncB() => ConfigSync(b, remote, vaultB, clock: () => clock);
  DateTime tick() => clock = clock.add(const Duration(minutes: 1));

  setUp(() async {
    store = MemoryVaultStore();
    remote = MemoryRemote();
    a = MemoryLocal();
    b = MemoryLocal();
    vaultA = vault();
    vaultB = vault();
    await vaultA.create('first passphrase');
    await vaultB.unlock('first passphrase');
  });

  test('a server added on one device appears on the other, unreadable in Drive', () async {
    a.edit(ConfigKind.server, 's1', server('Prod box'), tick());
    expect(await syncA().sync(), isA<ConfigSynced>());
    expect(remote.text, isNot(contains('Prod box')));
    expect(remote.text, isNot(contains('h.example')));
    expect(remote.text, isNot(contains('deploy')));

    await syncB().sync();
    expect(b.names(ConfigKind.server), {'s1': 'Prod box'});
  });

  test('the newest edit wins, and a delete travels', () async {
    a.edit(ConfigKind.server, 's1', server('one'), tick());
    await syncA().sync();
    await syncB().sync();

    a.edit(ConfigKind.server, 's1', server('from A'), tick());
    b.edit(ConfigKind.server, 's1', server('from B, later'), tick());
    await syncA().sync();
    await syncB().sync();
    await syncA().sync();
    expect(a.names(ConfigKind.server), {'s1': 'from B, later'});
    expect(b.names(ConfigKind.server), {'s1': 'from B, later'});

    b.delete(ConfigKind.server, 's1', tick());
    await syncB().sync();
    await syncA().sync();
    expect(a.names(ConfigKind.server), isEmpty);
  });

  test('nothing is written when nothing changed', () async {
    a.edit(ConfigKind.repo, 'me/x', {'name': 'x'}, tick());
    await syncA().sync();
    await syncA().sync();
    expect(remote.writes, 1);
  });

  test('a stale write by another device does not undo a newer edit', () async {
    a.edit(ConfigKind.repo, 'me/x', {'name': 'old'}, tick());
    await syncA().sync();
    final before = remote.text;
    a.edit(ConfigKind.repo, 'me/x', {'name': 'new'}, tick());
    await syncA().sync();
    remote.text = before;
    await syncA().sync();
    expect(a.names(ConfigKind.repo), {'me/x': 'new'});
  });

  test('a write by another device just after ours is merged, not lost', () async {
    b.edit(ConfigKind.repo, 'me/b', {'name': 'b'}, tick());
    await syncB().sync();
    final theirs = remote.text;
    remote.text = null;
    a.edit(ConfigKind.repo, 'me/a', {'name': 'a'}, tick());
    remote.afterWrite = () => remote.text = theirs;
    expect(await syncA().sync(), isA<ConfigSynced>());
    expect(a.names(ConfigKind.repo).keys, unorderedEquals(['me/a', 'me/b']));
    await syncB().sync();
    expect(b.names(ConfigKind.repo).keys, unorderedEquals(['me/a', 'me/b']));
  });

  test('settings from before tracking yield to the file, whichever device upgrades later', () async {
    a.seed(ConfigKind.repo, 'me/x', {'name': 'x', 'alias': 'A alias'});
    await syncA().sync();
    tick();
    b.seed(ConfigKind.repo, 'me/x', {'name': 'x', 'alias': 'B alias'});
    b.seed(ConfigKind.repo, 'me/only-b', {'name': 'only-b'});
    await syncB().sync();
    await syncA().sync();
    expect(b.items[ConfigKind.repo]!['me/x']!.record.data['alias'], 'A alias');
    expect(a.items[ConfigKind.repo]!['me/x']!.record.data['alias'], 'A alias');
    expect(a.names(ConfigKind.repo).keys, unorderedEquals(['me/x', 'me/only-b']));
  });

  group('a delete only reaches what its device knew about', () {
    test('linked and unlinked on a phone before its first sync: the desktop link stays', () async {
      a.seed(ConfigKind.repo, 'me/x', {'name': 'x'});
      await syncA().sync();
      b.edit(ConfigKind.repo, 'me/x', {'name': 'x', 'boardId': 'B'}, tick());
      b.delete(ConfigKind.repo, 'me/x', tick());
      await syncB().sync();
      await syncA().sync();
      expect(b.names(ConfigKind.repo).keys, ['me/x']);
      expect(a.names(ConfigKind.repo).keys, ['me/x']);
    });

    test('a tombstone an older version wrote over a link of unknown age is undone', () async {
      a.seed(ConfigKind.repo, 'me/x', {'name': 'x'});
      await syncA().sync();
      // An older phone app: its unsynced delete won over the desktop's link.
      b.delete(ConfigKind.repo, 'me/x', tick());
      final old = ConfigItem(b.items[ConfigKind.repo]!['me/x']!.record, syncedHash: 'deleted');
      b.items[ConfigKind.repo]!['me/x'] = old;
      await syncB().sync();
      expect(b.names(ConfigKind.repo), isEmpty);

      tick();
      await syncA().sync();
      expect(a.names(ConfigKind.repo).keys, ['me/x']);
      await syncB().sync();
      expect(b.names(ConfigKind.repo).keys, ['me/x']);

      // Unlinked again: now it travels.
      b.delete(ConfigKind.repo, 'me/x', tick());
      await syncB().sync();
      await syncA().sync();
      expect(a.names(ConfigKind.repo), isEmpty);
    });

    test('a delete of a synced item travels, also from before tracking', () async {
      clock = ConfigSync.repairDeletesBefore.add(const Duration(days: 1));
      a.seed(ConfigKind.repo, 'me/x', {'name': 'x'});
      await syncA().sync();
      await syncB().sync();
      b.delete(ConfigKind.repo, 'me/x', tick());
      await syncB().sync();
      await syncA().sync();
      expect(a.names(ConfigKind.repo), isEmpty);
    });
  });

  group('first sync, the same server set up on both devices', () {
    test('the newer profile is kept', () async {
      a.edit(ConfigKind.server, 'a1', server('on A'), tick());
      await syncA().sync();
      b.edit(ConfigKind.server, 'b1', server('on B'), tick());
      await syncB().sync();
      await syncA().sync();
      expect(a.names(ConfigKind.server), {'b1': 'on B'});
      expect(b.names(ConfigKind.server), {'b1': 'on B'});
      expect(b.backups, 1);
    });

    test('one with a runner host here wins even when older', () async {
      a.edit(ConfigKind.server, 'a1', server('on A'), tick());
      await syncA().sync();
      b.seed(ConfigKind.server, 'b1', server('on B'), inUse: true);
      await syncB().sync();
      expect(b.names(ConfigKind.server), {'b1': 'on B'});
      await syncA().sync();
      expect(a.names(ConfigKind.server), {'b1': 'on B'});
    });

    test('different addresses are two servers, and later duplicates are left alone', () async {
      a.edit(ConfigKind.server, 'a1', server('web', host: 'one'), tick());
      await syncA().sync();
      b.edit(ConfigKind.server, 'b1', server('db', host: 'two'), tick());
      await syncB().sync();
      expect(b.names(ConfigKind.server).keys, unorderedEquals(['a1', 'b1']));
      b.edit(ConfigKind.server, 'b2', server('web, another folder', host: 'one'), tick());
      await syncB().sync();
      expect(b.names(ConfigKind.server).keys, unorderedEquals(['a1', 'b1', 'b2']));
    });
  });

  group('after a passphrase change on A', () {
    setUp(() async {
      a.edit(ConfigKind.server, 's1', server('one'), tick());
      await syncA().sync();
      await syncB().sync();
      await vaultA.changePassphrase('second passphrase');
    });

    test('A republishes under the new key', () async {
      final old = remote.text;
      expect(await syncA().sync(), isA<ConfigSynced>());
      expect(remote.text, isNot(old));
    });

    test('B, still on the old key, never overwrites the new file', () async {
      await syncA().sync();
      final sealedByA = remote.text;
      b.edit(ConfigKind.server, 's2', server('two', host: 'x'), tick());
      expect(await syncB().sync(), isA<ConfigSyncStaleKey>());
      expect(remote.text, sealedByA);

      vaultB.lock();
      await vaultB.unlock('second passphrase');
      expect(await syncB().sync(), isA<ConfigSynced>());
      await syncA().sync();
      expect(a.names(ConfigKind.server).keys, unorderedEquals(['s1', 's2']));
    });

    test('a device on the new key replaces a file still sealed with the old one', () async {
      vaultB.lock();
      await vaultB.unlock('second passphrase');
      final old = remote.text;
      expect(await syncB().sync(), isA<ConfigSynced>());
      expect(remote.text, isNot(old));
      expect(b.names(ConfigKind.server), {'s1': 'one'});
    });
  });

  test('a newer format, garbage and a tampered body are left as they are', () async {
    a.edit(ConfigKind.server, 's1', server('one'), tick());
    await syncA().sync();
    final good = remote.text!;

    for (final (text, matcher) in [
      ('{"v":2}', isA<ConfigSyncOutdated>()),
      ('not json', isA<ConfigSyncFailed>()),
      (good.replaceFirst('"body":"', '"body":"AAAA'), isA<ConfigSyncFailed>()),
    ]) {
      remote.text = text;
      expect(await syncA().sync(), matcher, reason: text);
      expect(remote.text, text);
    }
  });

  test('while the vault is locked it counts what is waiting', () async {
    a.edit(ConfigKind.server, 's1', server('one'), tick());
    a.edit(ConfigKind.repo, 'me/x', {'name': 'x'}, tick());
    vaultA.lock();
    expect(await syncA().sync(), isA<ConfigSyncLocked>().having((s) => s.pending, 'pending', 2));
    expect(remote.text, isNull);
  });

  test('the key fingerprint and file sealing are bound to their context', () async {
    final blob = (await vaultA.sealBlob('hello', context: 'one')).valueOrNull!;
    expect((await vaultB.openBlob(blob, context: 'one')).valueOrNull, 'hello');
    expect((await vaultB.openBlob(blob, context: 'two')).isErr, isTrue);
    expect(blob.keyFingerprint, (await vaultB.keyFingerprint()).valueOrNull);
    expect(blob.keyFingerprint, hasLength(16));
    vaultA.lock();
    expect((await vaultA.sealBlob('x', context: 'one')).isErr, isTrue);
  });

  test('a different file (another account) never applies what was remembered', () async {
    a.edit(ConfigKind.repo, 'me/x', {'name': 'x'}, tick());
    a.edit(ConfigKind.repo, 'me/y', {'name': 'y'}, tick());
    await syncA().sync();
    a.delete(ConfigKind.repo, 'me/x', tick());
    await syncA().sync();
    final first = remote.text!;

    // Account 2: B's file, which still has me/x.
    remote.text = null;
    b.edit(ConfigKind.repo, 'me/x', {'name': 'x'}, DateTime.utc(2000));
    await syncB().sync();
    expect(remote.text, isNot(first));
    final backups = a.backups;
    await syncA().sync();
    expect(a.names(ConfigKind.repo), {'me/x': 'x', 'me/y': 'y'});
    expect(a.backups, backups + 1, reason: 'a first sync again');
  });

  test('the backup is taken before anything is published', () async {
    a.edit(ConfigKind.repo, 'me/x', {'name': 'x'}, tick());
    var backupsAtWrite = -1;
    remote.afterWrite = () => backupsAtWrite = a.backups;
    await syncA().sync();
    expect(backupsAtWrite, 1);
  });

  test('an edit still waiting survives a switch to another file', () async {
    a.edit(ConfigKind.repo, 'me/x', {'name': 'x'}, tick());
    await syncA().sync();
    await syncB().sync();
    a.edit(ConfigKind.repo, 'me/x', {'name': 'newer on A'}, tick());

    // The same repo in another file, older than A's edit.
    remote.text = null;
    final other = MemoryLocal()..edit(ConfigKind.repo, 'me/x', {'name': 'old'}, DateTime.utc(2000));
    await ConfigSync(other, remote, vaultB, clock: () => clock).sync();

    await syncA().sync();
    expect(a.names(ConfigKind.repo), {'me/x': 'newer on A'});
  });
}
