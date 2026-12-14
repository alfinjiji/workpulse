import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/db/database.dart';
import '../../../core/sync/drift_config_state.dart';
import '../../deployments/data/db_pipeline_project_store.dart';
import '../../projects/data/github_project_registry.dart';
import '../../servers/data/db_server_repo.dart';
import '../../servers/data/ssh_key_scanner.dart';

final _log = Logger('config-sync');

/// The time of an item nothing has recorded yet: older than any edit.
final _unknown = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

/// This machine's server profiles, linked repos and pipeline settings, as
/// config sync reads and writes them. Local paths, pinned hosts and secrets
/// stay here.
class DriftConfigSyncLocal implements ConfigSyncLocal {
  DriftConfigSyncLocal(
    this._db,
    this._state,
    this._registry, {
    Future<Directory> Function()? backupDir,
    DateTime Function()? clock,
  }) : _backupDir = backupDir ?? getApplicationSupportDirectory,
       _clock = clock ?? DateTime.now,
       // Neither is given [ConfigChanges]: applying isn't a local edit.
       _servers = DbServerRepo(_db, SshKeyScanner(sshDir: '')),
       _pipelines = DbPipelineProjectStore(_db);

  final AppDatabase _db;
  final DriftConfigState _state;
  final GitHubProjectRegistry _registry;
  final Future<Directory> Function() _backupDir;
  final DateTime Function() _clock;
  final DbServerRepo _servers;
  final DbPipelineProjectStore _pipelines;

  /// The state rows' times at the last [read], to spot edits made since.
  var _readAt = <(String, String), int>{};

  @override
  Future<ConfigItems> read() async {
    final states = {for (final s in await _state.rows()) (s.type, s.key): s};
    _readAt = {for (final e in states.entries) e.key: e.value.updatedAtMs};
    final hosted = {for (final h in await _db.select(_db.runnerHosts).get()) h.serverId};
    final live = await _live();
    return {
      for (final kind in ConfigKind.values)
        kind: [
          for (final e in live[kind]!.entries)
            if (states[(kind.name, e.key)]?.localOnly != true)
              _item(
                e.key,
                e.value,
                states[(kind.name, e.key)],
                kind == ConfigKind.server && hosted.contains(e.key),
              ),
          for (final s in states.values)
            if (s.type == kind.name && s.deleted && !live[kind]!.containsKey(s.key))
              ConfigItem(
                SyncRecord(id: s.key, updatedAt: _time(s.updatedAtMs), deleted: true, data: const {}),
                syncedHash: s.syncedHash,
              ),
        ],
    };
  }

  static ConfigItem _item(String id, Map<String, Object?> data, ConfigSyncRow? state, bool inUse) =>
      ConfigItem(
        SyncRecord(id: id, updatedAt: state == null ? _unknown : _time(state.updatedAtMs), data: data),
        syncedHash: state?.syncedHash,
        seed: state == null,
        inUse: inUse,
      );

  static DateTime _time(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);

  /// The synced fields of everything here, by kind and key.
  Future<Map<ConfigKind, Map<String, Map<String, Object?>>>> _live() async => {
    ConfigKind.server: {
      for (final r in await _db.select(_db.servers).get()) r.id: serverData(DbServerRepo.toProfile(r)),
    },
    ConfigKind.repo: {for (final r in await _registry.linked()) r.fullName: r.toJson()},
    ConfigKind.pipeline: {
      for (final project in await _pipelines.all()) project.projectId: pipelineData(project),
    },
  };

  static Map<String, Object?> serverData(ServerProfile s) => {
    'projectId': s.projectId,
    'name': s.name,
    'env': s.env.name,
    'host': s.host,
    'port': s.port,
    'user': s.user,
    'authKind': s.authKind.name,
    'vaultRef': s.vaultRef,
    'hostKeyFp': s.hostKeyFingerprint,
    'startupCommand': s.startupCommand,
  };

  /// Everything but the pinned hosts: host ids differ from machine to machine.
  static Map<String, Object?> pipelineData(PipelineProject project) =>
      project.toJson()..remove('pinnedHostIds');

  static ServerProfile? _server(SyncRecord r) {
    final d = r.data;
    final env = VaultEnv.values.asNameMap()[d['env']];
    final auth = SshAuthKind.values.asNameMap()[d['authKind']];
    final projectId = d['projectId'], name = d['name'], host = d['host'], port = d['port'];
    final user = d['user'], vaultRef = d['vaultRef'];
    if (env == null ||
        auth == null ||
        projectId is! String ||
        name is! String ||
        host is! String ||
        port is! int ||
        user is! String ||
        vaultRef is! String) {
      return null;
    }
    return ServerProfile(
      id: r.id,
      projectId: projectId,
      name: name,
      env: env,
      host: host,
      port: port,
      user: user,
      authKind: auth,
      vaultRef: vaultRef,
      hostKeyFingerprint: d['hostKeyFp'] as String?,
      startupCommand: d['startupCommand'] as String?,
    );
  }

  @override
  Future<String?> syncedFile() => _state.syncedFile();

  @override
  Future<void> setSyncedFile(String id) => _state.setSyncedFile(id);

  @override
  Future<void> forgetSyncState() => _state.forgetSync();

  @override
  Future<void> backup() async {
    final live = await _live();
    if (live.values.every((m) => m.isEmpty)) return;
    try {
      final dir = Directory(p.join((await _backupDir()).path, 'config-backups'))..createSync(recursive: true);
      final file = File(p.join(dir.path, 'before-sync-${_clock().millisecondsSinceEpoch}.json'));
      await file.writeAsString(jsonEncode({for (final e in live.entries) e.key.field: e.value}), flush: true);
    } on FileSystemException catch (e) {
      // Without the copy there is no way back, so don't sync.
      _log.warning('could not back up settings: $e');
      throw UnknownFailure('Could not back up your settings before the first sync: ${e.message}');
    }
  }

  @override
  // The repo lock is taken before the transaction, so an unlink or rename can
  // neither slip in half-applied nor wait on the database while we wait on it.
  Future<void> apply(ConfigRecords merged, {required ConfigItems read}) =>
      _registry.locked(() => _db.transaction(() => _apply(merged, read)));

  Future<void> _apply(ConfigRecords merged, ConfigItems read) async {
    final states = {for (final s in await _state.rows()) (s.type, s.key): s};
    final hosted = {for (final h in await _db.select(_db.runnerHosts).get()) h.serverId};
    final live = await _live();
    final repos = <LinkedRepo>[];
    final unlinked = <String>{};

    for (final kind in ConfigKind.values) {
      final seen = {for (final i in read[kind] ?? const <ConfigItem>[]) i.record.id};
      final records = merged[kind] ?? const <SyncRecord>[];
      for (final r in records) {
        final state = states[(kind.name, r.id)];
        // Edited while the file was being read and written: next sync.
        if (state?.updatedAtMs != _readAt[(kind.name, r.id)]) continue;
        // Kept on this device only (see below), whatever the file says now.
        if (state?.localOnly ?? false) continue;
        final here = live[kind]![r.id];
        final at = r.updatedAt.millisecondsSinceEpoch;
        if (r.deleted) {
          if (here != null) {
            if (kind == ConfigKind.server && hosted.contains(r.id)) {
              // Deleting it would take this machine's runner host with it.
              await _state.put(kind, r.id, updatedAtMs: at, syncedHash: r.hash, localOnly: true);
              continue;
            }
            switch (kind) {
              case ConfigKind.server:
                await _servers.delete(r.id);
              case ConfigKind.pipeline:
                await _pipelines.delete(r.id);
              case ConfigKind.repo:
                unlinked.add(r.id);
            }
          }
          await _state.put(kind, r.id, updatedAtMs: at, syncedHash: r.hash, deleted: true);
          continue;
        }
        if (here == null || SyncRecord(id: r.id, updatedAt: r.updatedAt, data: here).hash != r.hash) {
          switch (kind) {
            case ConfigKind.server:
              final server = _server(r);
              if (server == null) continue;
              await _servers.write(server);
            case ConfigKind.pipeline:
              final PipelineProject project;
              try {
                project = PipelineProject.fromJson(r.data);
              } on FormatException catch (e) {
                _log.warning('skipped an unreadable pipeline project: ${e.message}');
                continue;
              }
              final pins = (await _pipelines.all())
                  .where((x) => x.projectId == project.projectId)
                  .firstOrNull
                  ?.pinnedHostIds;
              final saved = await _pipelines.save(project.copyWith(pinnedHostIds: pins));
              if (saved.isErr) continue;
            case ConfigKind.repo:
              final repo = LinkedRepo.fromJson(r.data);
              if (repo == null) continue;
              repos.add(repo);
          }
        }
        await _state.put(kind, r.id, updatedAtMs: at, syncedHash: r.hash);
      }
      // Tombstones that have expired everywhere.
      final kept = {for (final r in records) r.id};
      for (final s in states.values) {
        if (s.type == kind.name && s.deleted && !kept.contains(s.key) && seen.contains(s.key)) {
          await _state.forget(kind, s.key);
        }
      }
    }
    await _registry.applySynced(repos, unlinked);
  }
}
