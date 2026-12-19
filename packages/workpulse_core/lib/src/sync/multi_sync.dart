import 'dart:async';
import 'dart:convert';

import '../crypto/crypto_box.dart';
import '../crypto/encrypted_vault_repo.dart';
import '../failures.dart';
import '../ports/ports.dart';
import '../result.dart';
import 'config_sync.dart';
import 'notes_sync.dart';

// Syncing through more than one backend (Google Drive and a private GitHub
// repo). Each backend keeps a full copy; reads merge the copies, writes go to
// every backend that could be read in the same round.

/// A backend that can't take part right now, for a reason the user can fix
/// (the vault is locked or not set up). Its copy is left as it is.
class SyncSideUnavailable implements Exception {
  const SyncSideUnavailable(this.reason);
  final String reason;

  @override
  String toString() => reason;
}

/// A remote made of several backends says what went wrong with the ones it
/// had to skip, while the others synced.
abstract interface class SyncWarnings {
  /// Null when every backend synced.
  String? get warning;
}

/// Merges two copies of the same records: the newest edit of each id wins
/// (ties go to the larger hash, the same on every device). Old tombstones go.
List<SyncRecord> mergeNewest(List<SyncRecord> a, List<SyncRecord> b, DateTime now) => mergeRecords(
  // Never synced against each other: every difference counts as an edit on
  // both sides, so the newer one wins.
  local: [for (final r in a) LocalRecord(r, null)],
  remote: b,
  now: now,
  newId: () => throw StateError('merging copies keeps no conflict copies'),
  keepConflictCopies: false,
).records;

NotesSyncFile mergeNotesFiles(NotesSyncFile a, NotesSyncFile b, DateTime now) => NotesSyncFile(
  notes: mergeNewest(a.notes, b.notes, now),
  stickies: mergeNewest(a.stickies, b.stickies, now),
  todos: mergeNewest(a.todos, b.todos, now),
);

/// Reads each backend, skipping the ones that fail, and remembers which ones
/// answered so a write only goes there.
class _Sides<R> {
  _Sides(this.label, this.sides);

  final String label;
  final List<(String, R)> sides;
  List<R> ok = const [];
  final _problems = <String>[];

  String? get warning => _problems.isEmpty ? null : _problems.join(' · ');

  Future<List<(R, T)>> readAll<T>(Future<T> Function(R side) read) async {
    _problems.clear();
    final ok = <R>[];
    final out = <(R, T)>[];
    Object? error;
    StackTrace? trace;
    SyncSideUnavailable? unavailable;
    for (final (name, side) in sides) {
      try {
        out.add((side, await read(side)));
        ok.add(side);
      } on SyncSideUnavailable catch (e) {
        unavailable ??= e;
        _problems.add(e.reason);
      } on Object catch (e, st) {
        error ??= e;
        trace ??= st;
        _problems.add('$name: ${e is AppFailure ? e.message : e}');
      }
    }
    this.ok = ok;
    if (ok.isEmpty) {
      if (error != null) Error.throwWithStackTrace(error, trace!);
      throw VaultFailure(unavailable?.reason ?? 'Nowhere to sync $label');
    }
    return out;
  }
}

/// [NotesSyncRemote] over several backends.
class MultiNotesRemote implements NotesSyncRemote, SyncWarnings {
  MultiNotesRemote(List<(String, NotesSyncRemote)> sides, {DateTime Function()? clock})
    : _sides = _Sides('notes', sides),
      _clock = clock ?? DateTime.now;

  final _Sides<NotesSyncRemote> _sides;
  final DateTime Function() _clock;

  @override
  String? get warning => _sides.warning;

  @override
  Future<NotesSyncFile?> read() async {
    final files = [for (final (_, f) in await _sides.readAll((s) => s.read())) ?f];
    if (files.isEmpty) return null;
    final now = _clock().toUtc();
    return files.reduce((a, b) => mergeNotesFiles(a, b, now));
  }

  @override
  Future<void> write(NotesSyncFile file) async {
    for (final s in _sides.ok) {
      await s.write(file);
    }
  }
}

/// [ConfigSyncRemote] over several backends. Copies that differ are opened
/// with the vault key, merged (newest edit wins) and written back to every
/// backend before [ConfigSync] sees the result, so they agree again.
class MultiConfigRemote implements ConfigSyncRemote, SyncWarnings {
  MultiConfigRemote(List<(String, ConfigSyncRemote)> sides, this._vault, {DateTime Function()? clock})
    : _sides = _Sides('settings', sides),
      _clock = clock ?? DateTime.now;

  final _Sides<ConfigSyncRemote> _sides;
  final SyncSealer _vault;
  final DateTime Function() _clock;

  @override
  String? get warning => _sides.warning;

  @override
  Future<String?> read() async {
    final texts = await _sides.readAll((s) => s.read());
    final present = [
      for (final (_, t) in texts)
        if (t != null && t.trim().isNotEmpty) t,
    ];
    if (present.isEmpty) return null;
    final distinct = present.toSet();
    final String merged;
    if (distinct.length == 1) {
      merged = distinct.single;
    } else {
      final m = await _merge(distinct.toList());
      // Something only ConfigSync can judge (newer format, unreadable, another
      // key): hand it over untouched and write nothing here.
      if (m.foreign) return m.text;
      merged = m.text;
    }
    // Bring every backend to the same copy.
    for (final (side, t) in texts) {
      if (t != merged) await side.write(merged);
    }
    return merged;
  }

  Future<({String text, bool foreign})> _merge(List<String> texts) async {
    final files = <ConfigFile>[];
    for (final t in texts) {
      final ConfigFile? f;
      try {
        f = ConfigFile.decode(t);
      } on FormatException {
        return (text: t, foreign: true);
      }
      if (f == null) return (text: t, foreign: true);
      files.add(f);
    }
    final mine = <ConfigFile>[], others = <ConfigFile>[];
    for (final f in files) {
      (await _vault.canOpen(f.blob.keyFingerprint) ? mine : others).add(f);
    }
    if (others.isNotEmpty && (mine.isEmpty || !_value(await _vault.keyIsCurrent()))) {
      return (text: texts[files.indexOf(others.first)], foreign: true);
    }
    // Copies sealed with an old key are replaced by the ones with this key.
    final now = _clock().toUtc();
    ConfigRecords? records;
    for (final f in mine) {
      final body = ConfigFile.decodeBody(_value(await _vault.openBlob(f.blob, context: ConfigFile.context)));
      records = records == null
          ? body
          : {
              for (final k in ConfigKind.values)
                k: mergeNewest(records[k] ?? const [], body[k] ?? const [], now),
            };
    }
    final id = (mine.map((f) => f.id).toList()..sort()).first;
    final blob = _value(await _vault.sealBlob(ConfigFile.encodeBody(records!), context: ConfigFile.context));
    return (text: ConfigFile(blob, id).encode(), foreign: false);
  }

  @override
  Future<void> write(String text) async {
    for (final s in _sides.ok) {
      await s.write(text);
    }
  }
}

T _value<T>(AppResult<T> r) => switch (r) {
  Ok(:final value) => value,
  Err(:final error) => throw error,
};

// ---------------------------------------------------------------------------
// The vault in two stores.

/// Which rows both stores held after the last reconcile, per project. A row
/// missing on one side that is listed here was deleted there.
abstract interface class VaultMirrorBase {
  Future<Map<String, Set<String>>> read();
  Future<void> write(Map<String, Set<String>> base);
}

class MemoryVaultMirrorBase implements VaultMirrorBase {
  Map<String, Set<String>> base = {};

  @override
  Future<Map<String, Set<String>>> read() async => {
    for (final e in base.entries) e.key: {...e.value},
  };

  @override
  Future<void> write(Map<String, Set<String>> b) async => base = b;
}

/// A store that can take a whole vault in one write (a GitHub file).
abstract interface class VaultBulkImport {
  Future<void> importAll(VaultMeta meta, Map<String, List<VaultRow>> rows);
}

/// One vault kept in two stores ([primary] is read; both are written).
///
/// When only one store has the vault it is copied to the other. When both
/// have the same vault, rows are reconciled three ways against
/// [VaultMirrorBase]: the newest edit of a row wins, a new row is copied, and
/// a row deleted on one side is deleted on the other. Two different vaults
/// (set up separately) are never merged: the mirror stays off and [problem]
/// says why.
class MirroredVaultStore implements VaultStore {
  MirroredVaultStore(
    this.primary,
    this.mirror,
    this._base, {
    this.mirrorName = 'GitHub',
    DateTime Function()? clock,
    this.every = const Duration(minutes: 1),
  }) : _clock = clock ?? DateTime.now;

  final VaultStore primary;
  final VaultStore mirror;
  final String mirrorName;
  final VaultMirrorBase _base;
  final DateTime Function() _clock;

  /// How often reads reconcile the two stores.
  final Duration every;

  var _on = false;
  DateTime? _reconciled;
  Future<void>? _reconciling;

  /// Why the mirror is off or behind; null when both stores agree.
  String? problem;

  @override
  Future<VaultMeta?> readMeta() async {
    final a = await primary.readMeta();
    final VaultMeta? b;
    try {
      b = await mirror.readMeta();
    } on Object catch (e) {
      _fail(e);
      return a;
    }
    if (a == null && b == null) {
      _on = true;
      return null;
    }
    try {
      if (a == null) {
        await _copy(mirror, primary, b!);
      } else if (b == null) {
        await _copy(primary, mirror, a);
      } else if (!sameVault(a, b)) {
        _on = false;
        problem =
            'The vault in $mirrorName is a different vault (set up separately), so it is not synced. '
            'Changing the passphrase here replaces it.';
        return a;
      }
      _on = true;
      problem = null;
      _reconciled = null;
    } on Object catch (e) {
      _fail(e);
    }
    return a ?? b;
  }

  static bool sameVault(VaultMeta a, VaultMeta b) =>
      _bytesEqual(a.kdf.salt, b.kdf.salt) && _bytesEqual(a.verifier.cipherText, b.verifier.cipherText);

  static bool _bytesEqual(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Future<void> _copy(VaultStore from, VaultStore to, VaultMeta meta) async {
    final rows = {for (final p in await from.projects()) p: await from.rows(p)};
    if (to is VaultBulkImport) {
      await (to as VaultBulkImport).importAll(meta, rows);
    } else {
      await to.create(meta);
      for (final e in rows.entries) {
        for (final r in e.value) {
          await to.append(e.key, r);
        }
      }
    }
    await _base.write({
      for (final e in rows.entries) e.key: {for (final r in e.value) r.id},
    });
  }

  void _fail(Object e) {
    problem = "Couldn't sync the vault with $mirrorName: ${e is AppFailure ? e.message : e}";
  }

  @override
  Future<void> create(VaultMeta meta) async {
    await primary.create(meta);
    try {
      if (mirror is VaultBulkImport) {
        await (mirror as VaultBulkImport).importAll(meta, const {});
      } else {
        await mirror.create(meta);
      }
      await _base.write({});
      _on = true;
      problem = null;
    } on Object catch (e) {
      _fail(e);
    }
  }

  @override
  Future<List<String>> projects() async {
    await reconcile();
    return primary.projects();
  }

  @override
  Future<List<VaultRow>> rows(String projectId) async {
    await reconcile();
    return primary.rows(projectId);
  }

  @override
  Future<void> append(String projectId, VaultRow row) async {
    await primary.append(projectId, row);
    await _mirrored((base) async {
      await mirror.append(projectId, row);
      (base[projectId] ??= {}).add(row.id);
    });
  }

  @override
  Future<void> update(String projectId, VaultRow row) async {
    await primary.update(projectId, row);
    // A miss on the mirror is put right by the next reconcile.
    await _mirrored((_) => mirror.update(projectId, row));
  }

  @override
  Future<void> delete(String projectId, String rowId) async {
    await primary.delete(projectId, rowId);
    await _mirrored((base) async {
      await mirror.delete(projectId, rowId);
      base[projectId]?.remove(rowId);
    });
  }

  @override
  Future<void> rewriteAll(VaultMeta meta, Map<String, List<VaultRow>> rows) async {
    await primary.rewriteAll(meta, rows);
    try {
      if (mirror is VaultBulkImport) {
        await (mirror as VaultBulkImport).importAll(meta, rows);
      } else if (_on) {
        await mirror.rewriteAll(meta, rows);
      } else {
        return;
      }
      await _base.write({
        for (final e in rows.entries) e.key: {for (final r in e.value) r.id},
      });
      _on = true;
      problem = null;
    } on Object catch (e) {
      _fail(e);
    }
  }

  Future<void> _mirrored(Future<void> Function(Map<String, Set<String>> base) write) async {
    if (!_on) return;
    try {
      final base = await _base.read();
      await write(base);
      await _base.write(base);
    } on Object catch (e) {
      _fail(e);
    }
  }

  /// Brings both stores to the same rows; at most once per [every] unless
  /// [force]d. Never throws: a failure is kept in [problem].
  Future<void> reconcile({bool force = false}) {
    if (!_on) return Future.value();
    final last = _reconciled;
    if (!force && last != null && _clock().difference(last) < every) return Future.value();
    return _reconciling ??= _reconcile().whenComplete(() => _reconciling = null);
  }

  Future<void> _reconcile() async {
    try {
      final base = await _base.read();
      final next = <String, Set<String>>{};
      final projects = {...await primary.projects(), ...await mirror.projects()};
      for (final p in projects) {
        final a = {for (final r in await primary.rows(p)) r.id: r};
        final b = {for (final r in await mirror.rows(p)) r.id: r};
        final known = base[p] ?? const {};
        final kept = <String>{};
        for (final id in {...a.keys, ...b.keys}) {
          final x = a[id], y = b[id];
          if (x != null && y != null) {
            final order = _compareTimes(x.updatedAt, y.updatedAt);
            if (order > 0) await mirror.update(p, x);
            if (order < 0) await primary.update(p, y);
            kept.add(id);
          } else if (x != null) {
            if (known.contains(id)) {
              await primary.delete(p, id);
            } else {
              await mirror.append(p, x);
              kept.add(id);
            }
          } else if (y != null) {
            if (known.contains(id)) {
              await mirror.delete(p, id);
            } else {
              await primary.append(p, y);
              kept.add(id);
            }
          }
        }
        if (kept.isNotEmpty) next[p] = kept;
      }
      await _base.write(next);
      _reconciled = _clock();
      problem = null;
    } on Object catch (e) {
      _fail(e);
      // Don't hammer a backend that is down.
      _reconciled = _clock();
    }
  }

  static int _compareTimes(String a, String b) {
    final x = DateTime.tryParse(a), y = DateTime.tryParse(b);
    if (x != null && y != null) return x.compareTo(y);
    return a.compareTo(b);
  }
}

/// [SealedBlob] helpers for files sealed with the vault key outside the
/// config file (notes and stickies through GitHub).
extension VaultSealing on SyncSealer {
  /// Throws [SyncSideUnavailable] while there is no key to seal with.
  Future<SealedBlob> sealOrSkip(String text, {required String context, required String why}) async {
    if (!isUnlocked) throw SyncSideUnavailable(why);
    return _value(await sealBlob(text, context: context));
  }

  /// Throws [SyncSideUnavailable] when [blob] was sealed with a key this
  /// device doesn't hold (yet): nothing is replaced until it does.
  Future<String> openOrSkip(SealedBlob blob, {required String context, required String why}) async {
    if (!isUnlocked) throw SyncSideUnavailable(why);
    if (!await canOpen(blob.keyFingerprint)) {
      throw const SyncSideUnavailable(
        'The passphrase was changed on another device: unlock the vault here once to keep syncing',
      );
    }
    return _value(await openBlob(blob, context: context));
  }
}

/// A text sealed with the vault key, as stored in a file:
/// `{"v": 1, "key": fingerprint, "nonce": …, "body": …}`.
abstract final class SealedTextFile {
  static String encode(SealedBlob blob) => jsonEncode({
    'v': 1,
    'key': blob.keyFingerprint,
    'nonce': base64.encode(blob.sealed.nonce),
    'body': base64.encode(blob.sealed.cipherText),
  });

  /// Throws [FormatException] for anything else.
  static SealedBlob decode(String text) {
    final j = jsonDecode(text);
    if (j is! Map || j['v'] != 1) throw const FormatException('Not a sealed WorkPulse file');
    final key = j['key'], nonce = j['nonce'], body = j['body'];
    if (key is! String || nonce is! String || body is! String) {
      throw const FormatException('Not a sealed WorkPulse file');
    }
    return SealedBlob(Sealed(base64.decode(body), base64.decode(nonce)), key);
  }
}
