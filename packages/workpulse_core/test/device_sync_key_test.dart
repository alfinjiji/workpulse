import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

import 'multi_sync_test.dart' show MemoryConfigLocal, MemoryConfigRemote;

void main() {
  var clock = DateTime.utc(2026, 12, 1, 9);
  DateTime tick() => clock = clock.add(const Duration(minutes: 1));

  late MemoryVaultStore store;
  EncryptedVaultRepo vault() =>
      EncryptedVaultRepo(store, newKdf: () => KdfParams(salt: randomBytes(16), memoryKiB: 64, iterations: 1));

  setUp(() => store = MemoryVaultStore());

  test('one unlock keeps the sync key: sealing works after the vault locks and on restart', () async {
    final v = vault();
    final keyring = MemorySyncKeyStore();
    final sync = DeviceSyncKey(v, keyring);
    await sync.ready;
    expect(sync.isUnlocked, isFalse);

    await v.create('a long passphrase');
    await sync.adoptFromVault();
    expect(sync.isUnlocked, isTrue);
    expect(keyring.value, isNotNull);
    final vaultFp = (await v.keyFingerprint()).valueOrNull;
    final syncFp = (await sync.keyFingerprint()).valueOrNull;
    expect(syncFp, isNot(vaultFp), reason: 'the sync key is not the vault key');
    expect(keyring.value, isNot((await v.recoveryKey()).valueOrNull));

    v.lock();
    final blob = (await sync.sealBlob('hello', context: 'c')).valueOrNull!;
    expect((await sync.openBlob(blob, context: 'c')).valueOrNull, 'hello');

    // Next start: the vault is locked, the key comes from the keyring.
    final later = DeviceSyncKey(vault(), keyring);
    await later.ready;
    expect(later.isUnlocked, isTrue);
    expect((await later.openBlob(blob, context: 'c')).valueOrNull, 'hello');
    expect(await later.canOpen(blob.keyFingerprint), isTrue);
  });

  test('every device that unlocks the vault derives the same sync key', () async {
    final a = vault(), b = vault();
    await a.create('a long passphrase');
    await b.unlock('a long passphrase');
    final sa = DeviceSyncKey(a, MemorySyncKeyStore()), sb = DeviceSyncKey(b, MemorySyncKeyStore());
    await sa.adoptFromVault();
    await sb.adoptFromVault();
    expect((await sa.keyFingerprint()).valueOrNull, (await sb.keyFingerprint()).valueOrNull);
  });

  test(
    'settings sealed with the vault key (older WorkPulse) are taken in, never overwritten while locked',
    () async {
      final desktopVault = vault();
      await desktopVault.create('a long passphrase');
      final remote = MemoryConfigRemote();
      final desktop = MemoryConfigLocal()..edit('r1', 'from desktop', tick());
      // WorkPulse 0.26 sealed with the vault key itself.
      expect(await ConfigSync(desktop, remote, desktopVault, clock: () => clock).sync(), isA<ConfigSynced>());
      final legacy = remote.text;

      // A phone that kept a sync key, its vault locked: the old file is left as it is.
      final phoneVault = vault();
      final keyring = MemorySyncKeyStore();
      await phoneVault.unlock('a long passphrase');
      final phoneKey = DeviceSyncKey(phoneVault, keyring);
      await phoneKey.adoptFromVault();
      phoneVault.lock();
      final phone = MemoryConfigLocal()..edit('r2', 'from phone', tick());
      expect(await ConfigSync(phone, remote, phoneKey, clock: () => clock).sync(), isA<ConfigSyncStaleKey>());
      expect(remote.text, legacy);

      // Unlocked once: both repos survive, and the file moves to the sync key.
      await phoneVault.unlock('a long passphrase');
      expect(await ConfigSync(phone, remote, phoneKey, clock: () => clock).sync(), isA<ConfigSynced>());
      expect(phone.names(), {'r1': 'from desktop', 'r2': 'from phone'});
      expect(
        ConfigFile.decode(remote.text!)!.blob.keyFingerprint,
        (await phoneKey.keyFingerprint()).valueOrNull,
      );

      // From now on the phone syncs with its vault locked.
      phoneVault.lock();
      phone.edit('r3', 'while locked', tick());
      expect(await ConfigSync(phone, remote, phoneKey, clock: () => clock).sync(), isA<ConfigSynced>());
      expect(phone.names(), hasLength(3));
    },
  );

  test('after a passphrase change elsewhere the stale key replaces nothing until the next unlock', () async {
    final desktopVault = vault();
    await desktopVault.create('a long passphrase');
    final desktopKey = DeviceSyncKey(desktopVault, MemorySyncKeyStore());
    await desktopKey.adoptFromVault();

    final phoneVault = vault();
    await phoneVault.unlock('a long passphrase');
    final phoneKey = DeviceSyncKey(phoneVault, MemorySyncKeyStore());
    await phoneKey.adoptFromVault();
    phoneVault.lock();

    await desktopVault.changePassphrase('another long passphrase');
    await desktopKey.adoptFromVault();
    final remote = MemoryConfigRemote();
    final desktop = MemoryConfigLocal()..edit('r1', 'new key', tick());
    expect(await ConfigSync(desktop, remote, desktopKey, clock: () => clock).sync(), isA<ConfigSynced>());
    final written = remote.text;

    final phone = MemoryConfigLocal()..edit('r2', 'old key', tick());
    expect(await ConfigSync(phone, remote, phoneKey, clock: () => clock).sync(), isA<ConfigSyncStaleKey>());
    expect(remote.text, written);

    await phoneVault.unlock('another long passphrase');
    expect(await ConfigSync(phone, remote, phoneKey, clock: () => clock).sync(), isA<ConfigSynced>());
    expect(phone.names(), {'r1': 'new key', 'r2': 'old key'});
  });
}
