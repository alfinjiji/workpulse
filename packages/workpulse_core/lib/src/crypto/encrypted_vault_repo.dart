import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:meta/meta.dart';

import '../failures.dart';
import '../fakes/value_stream.dart';
import '../models/vault.dart';
import '../ports/ports.dart';
import '../result.dart';
import 'crypto_box.dart';

/// The `_meta` record: KDF settings and the sealed verifier.
@immutable
class VaultMeta {
  const VaultMeta({required this.kdf, required this.verifier});
  final KdfParams kdf;
  final Sealed verifier;
}

/// One stored row, exactly as it sits in the Sheet. Only [secretCt] and
/// [nonce] come from the secret, and both are ciphertext.
@immutable
class VaultRow {
  const VaultRow({
    required this.id,
    required this.env,
    required this.label,
    required this.kind,
    required this.secretCt,
    required this.nonce,
    required this.updatedAt,
    this.username = '',
    this.notes = '',
    this.hint = '',
  });

  /// Sheet columns, in order. `id` is the hidden first column.
  static const columns = [
    'id',
    'env',
    'label',
    'kind',
    'username',
    'secret_ct',
    'nonce',
    'notes',
    'hint',
    'updated_at',
  ];

  final String id;
  final String env;
  final String label;
  final String kind;
  final String username;
  final String secretCt;
  final String nonce;
  final String notes;
  final String hint;
  final String updatedAt;

  List<String> toCells() => [id, env, label, kind, username, secretCt, nonce, notes, hint, updatedAt];

  static VaultRow? fromCells(List<Object?> c) {
    String at(int i) => i < c.length ? '${c[i] ?? ''}' : '';
    if (at(0).isEmpty) return null;
    return VaultRow(
      id: at(0),
      env: at(1),
      label: at(2),
      kind: at(3),
      username: at(4),
      secretCt: at(5),
      nonce: at(6),
      notes: at(7),
      hint: at(8),
      updatedAt: at(9),
    );
  }
}

/// Where the encrypted vault lives (the Google Sheet). Implementations
/// throw an [AppFailure] when the backend can't be reached.
abstract interface class VaultStore {
  /// Null when no vault exists yet.
  Future<VaultMeta?> readMeta();
  Future<void> create(VaultMeta meta);
  Future<List<VaultRow>> rows(String projectId);
  Future<void> append(String projectId, VaultRow row);

  /// Replaces the row with the same id.
  Future<void> update(String projectId, VaultRow row);
  Future<void> delete(String projectId, String rowId);

  /// Every project that has rows.
  Future<List<String>> projects();

  /// New meta and every row rewritten in one batch (change passphrase).
  Future<void> rewriteAll(VaultMeta meta, Map<String, List<VaultRow>> rows);
}

/// [VaultRepo] over any [VaultStore]: everything is sealed here, so the
/// store only ever sees ciphertext. Decrypted rows live in memory only and
/// are dropped on [lock].
class EncryptedVaultRepo implements VaultRepo {
  EncryptedVaultRepo(this._store, {Random? random, DateTime Function()? clock, KdfParams Function()? newKdf})
    : _random = random ?? Random.secure(),
      _clock = clock ?? DateTime.now,
      _newKdf = newKdf ?? KdfParams.generate;

  static const wrongPassphrase =
      'Wrong passphrase. Check Caps Lock and the keyboard layout, or unlock with your recovery key and set a new passphrase.';

  final VaultStore _store;
  final Random _random;
  final DateTime Function() _clock;
  final KdfParams Function() _newKdf;
  final _unlocked = ValueStream(false);
  VaultKey? _key;
  VaultMeta? _meta;

  /// entry id → (project, row), from the last `list`.
  final _rows = <String, (String, VaultRow)>{};

  @override
  Stream<bool> watchUnlocked() => _unlocked.stream;

  @override
  bool get isUnlocked => _key != null;

  @override
  Future<AppResult<bool>> exists() => _guard(() async => (_meta ??= await _store.readMeta()) != null);

  @override
  Future<AppResult<String>> create(String passphrase) => _guard(() async {
    if (await _store.readMeta() != null) throw const ConflictFailure('A vault already exists');
    final kdf = _newKdf();
    final key = await VaultKey.derive(passphrase, kdf);
    final meta = VaultMeta(kdf: kdf, verifier: await key.makeVerifier());
    await _store.create(meta);
    _open(key, meta);
    return key.recoveryKey;
  });

  @override
  Future<AppResult<void>> unlock(String passphrase) => _guard(() async {
    final meta = await _requireMeta();
    var key = await VaultKey.derive(passphrase, meta.kdf);
    if (!await key.verifies(meta.verifier)) {
      // A pasted passphrase often brings a stray space or newline along.
      final trimmed = passphrase.trim();
      if (trimmed == passphrase || trimmed.isEmpty) throw const VaultFailure(wrongPassphrase);
      key = await VaultKey.derive(trimmed, meta.kdf);
      if (!await key.verifies(meta.verifier)) throw const VaultFailure(wrongPassphrase);
    }
    _open(key, meta);
  });

  @override
  Future<AppResult<void>> unlockWithRecoveryKey(String recoveryKey) => _guard(() async {
    final key = VaultKey.fromRecoveryKey(recoveryKey);
    if (key == null) throw const VaultFailure('That is not a WorkPulse recovery key');
    final meta = await _requireMeta();
    if (!await key.verifies(meta.verifier)) {
      throw const VaultFailure('This recovery key is for another vault');
    }
    _open(key, meta);
  });

  @override
  Future<AppResult<String>> recoveryKey() => _guard(() async => _requireKey().recoveryKey);

  @override
  Future<AppResult<String>> changePassphrase(String next) => _guard(() async {
    final old = _requireKey();
    final kdf = _newKdf();
    final key = await VaultKey.derive(next, kdf);
    final rewritten = <String, List<VaultRow>>{};
    for (final project in await _store.projects()) {
      rewritten[project] = [
        for (final row in await _store.rows(project))
          await _seal(key, project, row, await _openRow(old, project, row)),
      ];
    }
    final meta = VaultMeta(kdf: kdf, verifier: await key.makeVerifier());
    await _store.rewriteAll(meta, rewritten);
    _rows.clear();
    _open(key, meta);
    return key.recoveryKey;
  });

  @override
  Future<AppResult<List<VaultEntry>>> list(String projectId, {VaultEnv? env}) => _guard(() async {
    _requireKey();
    final rows = await _store.rows(projectId);
    _rows.removeWhere((_, v) => v.$1 == projectId);
    final out = <VaultEntry>[];
    for (final r in rows) {
      final e = _entry(projectId, r);
      _rows[e.id] = (projectId, r);
      if (env == null || e.env == env) out.add(e);
    }
    return out;
  });

  @override
  Future<AppResult<VaultEntry>> add(String projectId, NewSecret secret) => _guard(() async {
    final key = _requireKey();
    final row = await _sealNew(key, projectId, _newId(), secret);
    await _store.append(projectId, row);
    _rows['$projectId/${row.id}'] = (projectId, row);
    return _entry(projectId, row);
  });

  @override
  Future<AppResult<VaultEntry>> update(String entryId, NewSecret secret) => _guard(() async {
    final key = _requireKey();
    final (project, old) = await _find(entryId);
    final row = await _sealNew(key, project, old.id, secret);
    await _store.update(project, row);
    _rows[entryId] = (project, row);
    return _entry(project, row);
  });

  @override
  Future<AppResult<String>> reveal(String entryId) => _guard(() async {
    final key = _requireKey();
    final (project, row) = await _find(entryId);
    return _openRow(key, project, row);
  });

  @override
  Future<AppResult<void>> delete(String entryId) => _guard(() async {
    _requireKey();
    final (project, row) = await _find(entryId);
    await _store.delete(project, row.id);
    _rows.remove(entryId);
  });

  @override
  Future<AppResult<SealedBlob>> sealBlob(String plaintext, {required String context}) => _guard(() async {
    final key = _requireKey();
    return SealedBlob(await key.seal(plaintext, VaultKey.blobAad(context)), await key.fingerprint());
  });

  @override
  Future<AppResult<String>> openBlob(SealedBlob blob, {required String context}) => _guard(() async {
    final key = _requireKey();
    try {
      return await key.open(blob.sealed, VaultKey.blobAad(context));
    } on DecryptFailure {
      throw const VaultFailure('That file was changed or sealed with another key');
    }
  });

  @override
  Future<bool> canOpen(String fingerprint) async => _key != null && await _key!.fingerprint() == fingerprint;

  @override
  Future<AppResult<String>> keyFingerprint() => _guard(() async => _requireKey().fingerprint());

  @override
  Future<AppResult<bool>> keyIsCurrent() => _guard(() async {
    final key = _requireKey();
    return key.verifies((await _requireMeta()).verifier);
  });

  @override
  void lock() {
    _key = null;
    _rows.clear();
    _unlocked.value = false;
  }

  // ---------------------------------------------------------------------------

  void _open(VaultKey key, VaultMeta meta) {
    _key = key;
    _meta = meta;
    _unlocked.value = true;
  }

  Future<VaultMeta> _requireMeta() async {
    final meta = _meta = await _store.readMeta();
    if (meta == null) throw const NotFoundFailure('No vault yet: set a passphrase first');
    return meta;
  }

  VaultKey _requireKey() => _key ?? (throw const VaultFailure('The vault is locked'));

  /// The entry [entryId] (`project/row`). The cache holds what [list] read;
  /// an entry no list has read since unlock (a deploy reading its secrets
  /// straight after unlocking) is read from its project's rows.
  Future<(String, VaultRow)> _find(String entryId) async {
    if (_rows[entryId] case final hit?) return hit;
    final slash = entryId.lastIndexOf('/');
    if (slash > 0) {
      final project = entryId.substring(0, slash);
      final rowId = entryId.substring(slash + 1);
      for (final r in await _store.rows(project)) {
        _rows['$project/${r.id}'] = (project, r);
      }
      if (_rows[entryId] case final hit? when hit.$2.id == rowId) return hit;
    }
    throw const NotFoundFailure('That entry is gone: it was deleted, or belongs to another vault');
  }

  String _newId() => List.generate(12, (_) => _random.nextInt(36).toRadixString(36)).join();

  Future<VaultRow> _sealNew(VaultKey key, String project, String id, NewSecret s) async {
    final label = s.label.trim();
    if (label.isEmpty || s.secret.isEmpty) throw const VaultFailure('Label and secret are required');
    final sealed = await key.seal(s.secret, VaultKey.aad(project, s.env.name, label));
    return VaultRow(
      id: id,
      env: s.env.name,
      label: label,
      kind: s.kind.name,
      username: s.username ?? '',
      notes: s.notes ?? '',
      hint: s.hint ?? '',
      secretCt: base64.encode(sealed.cipherText),
      nonce: base64.encode(sealed.nonce),
      updatedAt: _clock().toUtc().toIso8601String(),
    );
  }

  Future<VaultRow> _seal(VaultKey key, String project, VaultRow row, String secret) async {
    final sealed = await key.seal(secret, VaultKey.aad(project, row.env, row.label));
    return VaultRow(
      id: row.id,
      env: row.env,
      label: row.label,
      kind: row.kind,
      username: row.username,
      notes: row.notes,
      hint: row.hint,
      secretCt: base64.encode(sealed.cipherText),
      nonce: base64.encode(sealed.nonce),
      updatedAt: row.updatedAt,
    );
  }

  Future<String> _openRow(VaultKey key, String project, VaultRow row) async {
    try {
      return await key.open(
        Sealed(base64.decode(row.secretCt), base64.decode(row.nonce)),
        VaultKey.aad(project, row.env, row.label),
      );
    } on Object {
      throw VaultFailure('"${row.label}" was changed outside WorkPulse and cannot be decrypted');
    }
  }

  VaultEntry _entry(String project, VaultRow r) => VaultEntry(
    id: '$project/${r.id}',
    projectId: project,
    env: VaultEnv.values.asNameMap()[r.env] ?? VaultEnv.dev,
    label: r.label,
    kind: SecretKind.values.asNameMap()[r.kind] ?? SecretKind.password,
    username: r.username.isEmpty ? null : r.username,
    notes: r.notes.isEmpty ? null : r.notes,
    hint: r.hint.isEmpty ? null : r.hint,
    updatedAt: DateTime.tryParse(r.updatedAt)?.toLocal() ?? DateTime.fromMillisecondsSinceEpoch(0),
  );

  Future<AppResult<T>> _guard<T>(Future<T> Function() run) async {
    try {
      return Ok(await run());
    } on AppFailure catch (f) {
      return Err(f);
    } on Object catch (e) {
      return Err(UnknownFailure('$e'));
    }
  }
}

/// In-memory [VaultStore] (tests and demo); records every write.
class MemoryVaultStore implements VaultStore {
  VaultMeta? meta;
  final tabs = <String, List<VaultRow>>{};

  /// Every row or meta value handed to the store, as cells.
  final written = <List<String>>[];

  @override
  Future<VaultMeta?> readMeta() async => meta;

  @override
  Future<void> create(VaultMeta m) async {
    meta = m;
    written.add([jsonEncode(m.kdf.toJson()), base64.encode(m.verifier.cipherText)]);
  }

  @override
  Future<List<VaultRow>> rows(String projectId) async => [...?tabs[projectId]];

  @override
  Future<void> append(String projectId, VaultRow row) async {
    written.add(row.toCells());
    (tabs[projectId] ??= []).add(row);
  }

  @override
  Future<void> update(String projectId, VaultRow row) async {
    written.add(row.toCells());
    final list = tabs[projectId] ?? [];
    final i = list.indexWhere((r) => r.id == row.id);
    if (i < 0) throw const NotFoundFailure('Row not found');
    list[i] = row;
  }

  @override
  Future<void> delete(String projectId, String rowId) async =>
      tabs[projectId]?.removeWhere((r) => r.id == rowId);

  @override
  Future<List<String>> projects() async => tabs.keys.toList();

  @override
  Future<void> rewriteAll(VaultMeta m, Map<String, List<VaultRow>> rows) async {
    meta = m;
    for (final e in rows.entries) {
      for (final r in e.value) {
        written.add(r.toCells());
      }
      tabs[e.key] = [...e.value];
    }
  }
}
