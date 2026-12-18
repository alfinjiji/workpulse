import 'dart:async';

import 'package:drift/drift.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/db/database.dart';
import 'ssh_key_scanner.dart';

/// Server profiles in the `servers` table. Secrets are not here: only the
/// vault reference and the pinned host-key fingerprint.
class DbServerRepo implements ServerRepo {
  DbServerRepo(this._db, this._keys, {this.changes});
  final AppDatabase _db;
  final SshKeyScanner _keys;

  /// Told about edits, for config sync.
  final ConfigChanges? changes;

  @override
  Stream<List<ServerProfile>> watchServers() =>
      (_db.select(_db.servers)..orderBy([(s) => OrderingTerm(expression: s.name)])).watch().map(
        (rows) => [for (final r in rows) toProfile(r)],
      );

  @override
  Future<AppResult<ServerProfile>> save(ServerProfile s) async {
    if (s.hostKeyFingerprint == null) {
      return const Err(SshFailure('Test the connection first, so the host key can be pinned'));
    }
    await _db.transaction(() async {
      final before = await _row(s.id);
      await write(s);
      if (before != await _row(s.id)) await changes?.changed(ConfigKind.server, s.id);
    });
    return Ok(s);
  }

  /// Stores [s] as it is: what [save] does after its checks, and how a synced
  /// profile arrives.
  Future<void> write(ServerProfile s) => _db
      .into(_db.servers)
      .insertOnConflictUpdate(
        ServersCompanion.insert(
          id: s.id,
          projectId: s.projectId,
          name: s.name,
          env: s.env.name,
          host: s.host,
          port: Value(s.port),
          user: s.user,
          authKind: s.authKind.name,
          vaultRef: s.vaultRef,
          hostKeyFp: Value(s.hostKeyFingerprint),
          startupCommand: Value(_blankToNull(s.startupCommand)),
        ),
      );

  Future<Server?> _row(String id) =>
      (_db.select(_db.servers)..where((s) => s.id.equals(id))).getSingleOrNull();

  @override
  Future<AppResult<void>> delete(String id) async {
    await _db.transaction(() async {
      final n = await (_db.delete(_db.servers)..where((s) => s.id.equals(id))).go();
      if (n > 0) await changes?.deleted(ConfigKind.server, id);
    });
    return const Ok(null);
  }

  static String? _blankToNull(String? s) => (s == null || s.trim().isEmpty) ? null : s.trim();

  @override
  Future<List<LocalSshKey>> listLocalKeys() => _keys.scan();

  @override
  Future<AppResult<String>> readPrivateKey(String path, {String? passphrase}) async =>
      _keys.readPrivateKey(path, passphrase: passphrase);

  @override
  Future<AppResult<String>> openPrivateKey(String pem, {String? passphrase}) async =>
      _keys.openPrivateKey(pem, passphrase: passphrase);

  static ServerProfile toProfile(Server r) => ServerProfile(
    id: r.id,
    projectId: r.projectId,
    name: r.name,
    env: VaultEnv.values.asNameMap()[r.env] ?? VaultEnv.prod,
    host: r.host,
    port: r.port,
    user: r.user,
    authKind: SshAuthKind.values.asNameMap()[r.authKind] ?? SshAuthKind.key,
    vaultRef: r.vaultRef,
    hostKeyFingerprint: r.hostKeyFp,
    startupCommand: r.startupCommand,
  );
}
