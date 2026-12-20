import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/db/database.dart';
import 'package:workpulse/features/projects/data/github_project_registry.dart';
import 'package:workpulse_core/workpulse_core.dart';

import 'config_sync_test.dart' show Device, MemoryRemote, profile;

/// A desktop that linked its repos before edits were recorded, and a phone
/// that linked and unlinked some of them on its own before its first sync.
void main() {
  late Directory dir;
  late DateTime clock;
  late MemoryRemote remote;
  late Device desktop, phone;
  const names = ['app', 'shop', 'budget'];
  const all = ['me/app', 'me/shop', 'me/budget'];

  DateTime now() => clock;
  void later() => clock = clock.add(const Duration(minutes: 5));

  setUp(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    dir = await Directory.systemTemp.createTemp('wp-repair-');
    clock = DateTime.utc(2026, 12, 19, 3);
    remote = MemoryRemote();
    final store = MemoryVaultStore();
    final dv = EncryptedVaultRepo(
      store,
      newKdf: () => KdfParams(salt: randomBytes(16), memoryKiB: 64, iterations: 1),
    );
    await dv.create('a long passphrase');
    desktop = Device(dir, now, remote, dv);
    await desktop.db
        .into(desktop.db.settings)
        .insert(
          SettingsCompanion.insert(
            key: GitHubProjectRegistry.key,
            value: jsonEncode([
              for (final n in names) LinkedRepo(owner: 'me', name: n, boardId: 'B_$n').toJson(),
            ]),
          ),
        );
    await desktop.servers.save(profile('s1'));
    expect(await desktop.sync.sync(), isA<ConfigSynced>());

    later();
    final pv = EncryptedVaultRepo(store);
    await pv.unlock('a long passphrase');
    phone = Device(dir, now, remote, pv);
    for (final n in names.skip(1)) {
      await phone.registry.link(LinkedRepo(owner: 'me', name: n, boardId: 'P_$n'));
      later();
      await phone.registry.unlink('me/$n');
      later();
    }
  });

  tearDown(() async {
    await desktop.db.close();
    await phone.db.close();
    await dir.delete(recursive: true);
  });

  test("the phone's first sync brings every desktop project, and the desktop keeps them", () async {
    expect(await phone.sync.sync(), isA<ConfigSynced>());
    expect(await phone.repos, unorderedEquals(all));
    expect((await phone.profiles).map((s) => s.id), ['s1']);

    later();
    await desktop.sync.sync();
    expect(await desktop.repos, unorderedEquals(all));
  });

  test('deletes an older phone app already synced are undone by the desktop', () async {
    // What an older app did: its unlinks won over the desktop's links.
    for (final n in names.skip(1)) {
      final at = clock.subtract(const Duration(minutes: 1)).millisecondsSinceEpoch;
      await phone.state.put(ConfigKind.repo, 'me/$n', updatedAtMs: at, syncedHash: 'deleted', deleted: true);
    }
    await phone.sync.sync();
    expect(await phone.repos, ['me/app']);

    later();
    await desktop.sync.sync();
    expect(await desktop.repos, unorderedEquals(all));
    later();
    await phone.sync.sync();
    expect(await phone.repos, unorderedEquals(all));

    // An unlink from now on travels.
    later();
    await phone.registry.unlink('me/shop');
    await phone.sync.sync();
    later();
    await desktop.sync.sync();
    expect(await desktop.repos, unorderedEquals(['me/app', 'me/budget']));
  });
}
