import 'dart:convert';

import 'package:meta/meta.dart';

import '../crypto/crypto_box.dart';
import '../failures.dart';
import '../ports/ports.dart';
import '../result.dart';
import 'multi_sync.dart';
import 'notes_sync.dart';

/// The settings that sync between a user's devices.
enum ConfigKind {
  server('servers'),
  repo('repos'),
  pipeline('pipelines');

  const ConfigKind(this.field);

  /// Its list in the synced file.
  final String field;
}

/// How the app's stores report a local edit. Changes applied from the synced
/// file are not reported.
abstract interface class ConfigChanges {
  Future<void> changed(ConfigKind kind, String key);
  Future<void> deleted(ConfigKind kind, String key);
}

/// One local item (or the tombstone of a deleted one) as config sync sees it.
@immutable
class ConfigItem {
  const ConfigItem(this.record, {this.syncedHash, this.seed = false, this.inUse = false});

  final SyncRecord record;

  /// Its content when it last synced; null if it never did.
  final String? syncedHash;

  /// It was there before edits were recorded, so its age is unknown: the
  /// synced file's version wins over it.
  final bool seed;

  /// Something on this device depends on it (a server with a runner host), so
  /// it wins over a duplicate on the first sync.
  final bool inUse;

  /// Changed here since the last sync.
  bool get pending => record.hash != syncedHash;
}

typedef ConfigItems = Map<ConfigKind, List<ConfigItem>>;
typedef ConfigRecords = Map<ConfigKind, List<SyncRecord>>;

/// This device's side of config sync.
abstract interface class ConfigSyncLocal {
  Future<ConfigItems> read();

  /// Keeps a copy of what is here, before the first sync touches it.
  Future<void> backup();

  /// Makes this device match [merged]. An item edited since [read] is left
  /// for the next sync.
  Future<void> apply(ConfigRecords merged, {required ConfigItems read});

  /// The id of the file last synced with; null before the first sync.
  Future<String?> syncedFile();
  Future<void> setSyncedFile(String id);

  /// For a different file: drops remembered deletions and what each item last
  /// synced as. The items and the times they were edited stay.
  Future<void> forgetSyncState();
}

/// The shared file (Drive appDataFolder).
abstract interface class ConfigSyncRemote {
  /// Null when there is no file yet.
  Future<String?> read();
  Future<void> write(String text);
}

/// The file: a small plain header and one sealed body, so records can't be
/// read, swapped or removed one by one.
@immutable
class ConfigFile {
  const ConfigFile(this.blob, this.id);

  static const version = 1;

  /// Binds the body to this file and format.
  static const context = 'workpulse-config.json|$version';

  final SealedBlob blob;

  /// Random, kept across rewrites: tells one account's file from another's.
  final String id;

  String encode() => jsonEncode({
    'v': version,
    'id': id,
    'key': blob.keyFingerprint,
    'nonce': base64.encode(blob.sealed.nonce),
    'body': base64.encode(blob.sealed.cipherText),
  });

  /// Null for a file written by a newer format. Throws [FormatException] for
  /// anything that isn't this file.
  static ConfigFile? decode(String text) {
    final j = jsonDecode(text);
    if (j is! Map || j['v'] is! int) throw const FormatException('Not a WorkPulse config file');
    if ((j['v'] as int) > version) return null;
    final id = j['id'], key = j['key'], nonce = j['nonce'], body = j['body'];
    if (id is! String || key is! String || nonce is! String || body is! String) {
      throw const FormatException('Not a WorkPulse config file');
    }
    return ConfigFile(SealedBlob(Sealed(base64.decode(body), base64.decode(nonce)), key), id);
  }

  static String encodeBody(ConfigRecords records) => jsonEncode({
    for (final kind in ConfigKind.values)
      kind.field: [for (final r in records[kind] ?? const <SyncRecord>[]) r.toJson()],
  });

  static ConfigRecords decodeBody(String text) {
    final j = jsonDecode(text);
    if (j is! Map) throw const FormatException('Not a WorkPulse config body');
    return {
      for (final kind in ConfigKind.values)
        kind: [for (final r in (j[kind.field] as List?) ?? const []) ?SyncRecord.fromJson(r)],
    };
  }
}

/// What Settings shows about config sync.
sealed class ConfigSyncStatus {
  const ConfigSyncStatus();
}

/// Demo mode, Google not connected, or no vault yet.
final class ConfigSyncOff extends ConfigSyncStatus {
  const ConfigSyncOff(this.reason);
  final String reason;
}

/// Waiting for the vault: the file can only be read and sealed with its key.
final class ConfigSyncLocked extends ConfigSyncStatus {
  const ConfigSyncLocked(this.pending);
  final int pending;
}

final class ConfigSyncing extends ConfigSyncStatus {
  const ConfigSyncing({this.last});
  final DateTime? last;
}

final class ConfigSynced extends ConfigSyncStatus {
  const ConfigSynced(this.at, {this.warning});
  final DateTime at;

  /// A backend that was skipped while the others synced.
  final String? warning;
}

final class ConfigSyncFailed extends ConfigSyncStatus {
  const ConfigSyncFailed(this.message, {this.last});
  final String message;
  final DateTime? last;
}

/// The passphrase was changed on another device: this one's key is old, so it
/// writes nothing.
final class ConfigSyncStaleKey extends ConfigSyncStatus {
  const ConfigSyncStaleKey();
}

/// The file comes from a newer WorkPulse.
final class ConfigSyncOutdated extends ConfigSyncStatus {
  const ConfigSyncOutdated();
}

/// Reads the file, merges by newest edit, writes it back and applies the
/// result here. Runs one at a time.
///
/// A file this device can't read is never overwritten. The one exception is a
/// file sealed with an old key while this device's key matches the vault (a
/// passphrase change): it is replaced with this device's records.
class ConfigSync {
  ConfigSync(this._local, this._remote, this._vault, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  static const unreadable = 'The synced settings file can\'t be read. It was left as it is.';

  final ConfigSyncLocal _local;
  final ConfigSyncRemote _remote;
  final SyncSealer _vault;
  final DateTime Function() _clock;
  Future<ConfigSyncStatus>? _running;

  Future<ConfigSyncStatus> sync() => _running ??= _guarded().whenComplete(() => _running = null);

  Future<ConfigSyncStatus> _guarded() async {
    try {
      return await _sync();
    } on AppFailure catch (f) {
      return ConfigSyncFailed(f.message);
    } on FormatException {
      return const ConfigSyncFailed(unreadable);
    } on Object catch (e) {
      return ConfigSyncFailed('Sync failed: $e');
    }
  }

  Future<ConfigSyncStatus> _sync() async {
    if (!_vault.isUnlocked) {
      final items = await _local.read();
      return ConfigSyncLocked(items.values.expand((l) => l).where((i) => i.pending).length);
    }
    final fingerprint = _value(await _vault.keyFingerprint());
    final newId = randomBytes(16).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    var backedUp = false;
    // Again when another device wrote between our write and the check.
    for (var attempt = 0; attempt < 3; attempt++) {
      final text = await _remote.read();
      var remote = <ConfigKind, List<SyncRecord>>{};
      String? id;
      var rewrite = text == null || text.trim().isEmpty;
      if (!rewrite) {
        final file = ConfigFile.decode(text);
        if (file == null) return const ConfigSyncOutdated();
        id = file.id;
        if (file.blob.keyFingerprint == fingerprint || await _vault.canOpen(file.blob.keyFingerprint)) {
          remote = ConfigFile.decodeBody(
            _value(await _vault.openBlob(file.blob, context: ConfigFile.context)),
          );
        } else if (_value(await _vault.keyIsCurrent())) {
          rewrite = true;
        } else {
          return const ConfigSyncStaleKey();
        }
      }

      // A different file from last time (another Google account, or the file is
      // gone): nothing remembered applies to it, least of all deletions.
      final known = await _local.syncedFile();
      if (known != null && known != id) await _local.forgetSyncState();
      id ??= newId;

      final read = await _local.read();
      final now = DateTime.fromMillisecondsSinceEpoch(_clock().millisecondsSinceEpoch, isUtc: true);
      final first = read.values.every((l) => l.every((i) => i.syncedHash == null));
      final merged = <ConfigKind, List<SyncRecord>>{};
      for (final kind in ConfigKind.values) {
        final theirs = remote[kind] ?? const <SyncRecord>[];
        var mine = _settleDeletes(read[kind] ?? const <ConfigItem>[], theirs, now);
        if (first && kind == ConfigKind.server) mine = _dedupeServers(mine, theirs, now);
        merged[kind] = mergeRecords(
          // A real edit counts as changed, so newest wins. A seed counts as
          // unchanged, so it yields to the file.
          local: [for (final i in mine) LocalRecord(i.record, i.seed ? i.record.hash : null)],
          remote: theirs,
          now: now,
          newId: () => throw StateError('config sync keeps no conflict copies'),
          keepConflictCopies: false,
        ).records;
      }

      // Before anything leaves this device or changes on it.
      if (first && !backedUp) {
        await _local.backup();
        backedUp = true;
      }

      if (rewrite || _fingerprintOf(merged) != _fingerprintOf(remote)) {
        final blob = _value(
          await _vault.sealBlob(ConfigFile.encodeBody(merged), context: ConfigFile.context),
        );
        final written = ConfigFile(blob, id).encode();
        await _remote.write(written);
        if (await _remote.read() != written) continue;
      }
      await _local.apply(merged, read: read);
      await _local.setSyncedFile(id);
      final r = _remote;
      return ConfigSynced(now, warning: r is SyncWarnings ? (r as SyncWarnings).warning : null);
    }
    return const ConfigSyncFailed('Another device keeps writing; trying again later.');
  }

  /// Tombstones written before this rule existed may delete items their
  /// device never had: a phone that linked and unlinked a repo of its own
  /// before its first sync deleted the desktop's link of it. Up to this date,
  /// such a tombstone doesn't beat an item of unknown age.
  static final repairDeletesBefore = DateTime.utc(2027, 1, 15);

  /// A delete only reaches what the deleting device knew about:
  /// - a delete made here before this device ever synced the item is about
  ///   this device's own copy, so the other devices' copy stays;
  /// - an item here of unknown age (from before edits were recorded) beats an
  ///   old tombstone (see [repairDeletesBefore]), and is dated [now] so the
  ///   other devices take it back.
  static List<ConfigItem> _settleDeletes(List<ConfigItem> mine, List<SyncRecord> theirs, DateTime now) {
    final byId = {for (final r in theirs) r.id: r};
    final out = <ConfigItem>[];
    for (final i in mine) {
      final r = byId[i.record.id];
      if (r != null && i.record.deleted && !r.deleted && i.syncedHash == null) continue;
      if (r != null &&
          r.deleted &&
          !i.record.deleted &&
          i.record.updatedAt.millisecondsSinceEpoch == 0 &&
          r.updatedAt.isBefore(repairDeletesBefore)) {
        final after = r.updatedAt.add(const Duration(milliseconds: 1));
        out.add(
          ConfigItem(
            SyncRecord(id: i.record.id, updatedAt: now.isAfter(after) ? now : after, data: i.record.data),
            inUse: i.inUse,
          ),
        );
        continue;
      }
      out.add(i);
    }
    return out;
  }

  /// On the first sync, the same project, host, port and user on both sides is
  /// one server set up twice: the newer profile is kept (one in use here
  /// always), and the other becomes a tombstone. Its vault entry is kept.
  static List<ConfigItem> _dedupeServers(List<ConfigItem> mine, List<SyncRecord> theirs, DateTime now) {
    String where(SyncRecord r) => jsonEncode([for (final k in _serverAddress) r.data[k]]);
    final myIds = {for (final i in mine) i.record.id};
    final theirIds = {for (final r in theirs) r.id};
    final other = {
      for (final r in theirs)
        if (!r.deleted && !myIds.contains(r.id)) where(r): r,
    };
    // Later than what it replaces, even with a clock ahead of ours.
    ConfigItem tombstone(SyncRecord of) {
      final after = of.updatedAt.add(const Duration(milliseconds: 1));
      return ConfigItem(
        SyncRecord(id: of.id, updatedAt: now.isAfter(after) ? now : after, deleted: true, data: const {}),
      );
    }

    final out = <ConfigItem>[];
    for (final i in mine) {
      final twin = i.record.deleted || theirIds.contains(i.record.id) ? null : other.remove(where(i.record));
      if (twin == null) {
        out.add(i);
      } else if (i.inUse || i.record.updatedAt.isAfter(twin.updatedAt)) {
        out
          ..add(i)
          ..add(tombstone(twin));
      } else {
        out.add(tombstone(i.record));
      }
    }
    return out;
  }

  static const _serverAddress = ['projectId', 'host', 'port', 'user'];

  static String _fingerprintOf(ConfigRecords records) => [
    for (final kind in ConfigKind.values)
      for (final r in records[kind] ?? const <SyncRecord>[])
        '${kind.name}|${r.id}|${r.updatedAt.toUtc().toIso8601String()}|${r.hash}',
  ].join('\n');

  static T _value<T>(AppResult<T> r) => switch (r) {
    Ok(:final value) => value,
    Err(:final error) => throw error,
  };
}
