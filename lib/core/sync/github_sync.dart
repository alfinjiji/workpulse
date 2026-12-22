import 'dart:convert';

import 'package:logging/logging.dart';
import 'package:workpulse_core/workpulse_core.dart';

import 'github_sync_repo.dart';

final _log = Logger('github-sync');

/// Notes, stickies and todos in `notes.json` of the sync repo, sealed with the
/// sync key ([DeviceSyncKey]). Until the vault was unlocked once on this
/// device this backend sits out.
class GitHubNotesRemote implements NotesSyncRemote {
  GitHubNotesRemote(GitHubSyncRepo repo, this._vault, {required this.locked})
    : _file = repo.file('notes.json');

  static const context = 'workpulse-sync/notes.json|1';

  final GitHubSyncFile _file;
  final SyncSealer _vault;

  /// What to tell the user while the vault is locked or not set up.
  final String Function() locked;

  /// The plain file last read or written, to skip writing it unchanged.
  String? _plain;

  @override
  Future<NotesSyncFile?> read() async {
    if (!_vault.isUnlocked) throw SyncSideUnavailable(locked());
    final text = await _file.read();
    if (text == null || text.trim().isEmpty) {
      _plain = null;
      return null;
    }
    final String plain;
    try {
      plain = await _vault.openOrSkip(SealedTextFile.decode(text), context: context, why: locked());
    } on FormatException catch (e) {
      _log.warning('unreadable notes file on GitHub, starting over: $e');
      _plain = null;
      return null;
    }
    _plain = plain;
    return NotesSyncFile.decode(plain);
  }

  @override
  Future<void> write(NotesSyncFile file) async {
    final plain = file.encode();
    if (plain == _plain) return;
    final blob = await _vault.sealOrSkip(plain, context: context, why: locked());
    await _file.write(SealedTextFile.encode(blob));
    _plain = plain;
  }
}

/// The synced settings file (already sealed by [ConfigSync]) as `config.json`.
class GitHubConfigRemote implements ConfigSyncRemote {
  GitHubConfigRemote(GitHubSyncRepo repo) : _file = repo.file('config.json');
  final GitHubSyncFile _file;

  @override
  Future<String?> read() => _file.read();

  @override
  Future<void> write(String text) => _file.write(text);
}

/// The vault as `vault.json`: the meta and every row, all ciphertext as in the
/// Sheet. Each change reads the file, edits it and writes it back, again when
/// another device wrote in between.
class GitHubVaultStore implements VaultStore, VaultBulkImport {
  GitHubVaultStore(GitHubSyncRepo repo, {DateTime Function()? clock, this.fresh = const Duration(seconds: 5)})
    : _file = repo.file('vault.json'),
      _clock = clock ?? DateTime.now;

  final GitHubSyncFile _file;
  final DateTime Function() _clock;

  /// How long a read is reused by the next read.
  final Duration fresh;
  _VaultDoc? _doc;
  DateTime? _readAt;

  Future<_VaultDoc?> _load({bool cached = true}) async {
    final at = _readAt;
    if (cached && _doc != null && at != null && _clock().difference(at) < fresh) return _doc;
    final text = await _file.read();
    _readAt = _clock();
    return _doc = text == null || text.trim().isEmpty ? null : _VaultDoc.decode(text);
  }

  Future<void> _change(void Function(_VaultDoc doc) edit, {bool create = false}) async {
    for (var attempt = 0; ; attempt++) {
      final doc = await _load(cached: false);
      if (doc == null && !create) throw const VaultFailure('No vault on GitHub yet');
      final next = doc ?? _VaultDoc(null, {});
      edit(next);
      try {
        await _file.write(next.encode());
        _doc = next;
        _readAt = _clock();
        return;
      } on ConflictFailure {
        if (attempt >= 2) rethrow;
      }
    }
  }

  @override
  Future<VaultMeta?> readMeta() async => (await _load())?.meta;

  @override
  Future<void> create(VaultMeta meta) => _change((d) {
    if (d.meta != null) throw const ConflictFailure('A vault already exists');
    d.meta = meta;
  }, create: true);

  @override
  Future<void> importAll(VaultMeta meta, Map<String, List<VaultRow>> rows) => _change((d) {
    d
      ..meta = meta
      ..projects.clear()
      ..projects.addAll({
        for (final e in rows.entries) e.key: [...e.value],
      });
  }, create: true);

  @override
  Future<List<String>> projects() async => [
    for (final e in (await _load())?.projects.entries ?? const <MapEntry<String, List<VaultRow>>>[])
      if (e.value.isNotEmpty) e.key,
  ];

  @override
  Future<List<VaultRow>> rows(String projectId) async => [...?(await _load())?.projects[projectId]];

  @override
  Future<void> append(String projectId, VaultRow row) => _change(
    (d) => (d.projects[projectId] ??= [])
      ..removeWhere((r) => r.id == row.id)
      ..add(row),
  );

  @override
  Future<void> update(String projectId, VaultRow row) => _change((d) {
    final list = d.projects[projectId] ?? [];
    final i = list.indexWhere((r) => r.id == row.id);
    if (i < 0) throw const NotFoundFailure('Row not found');
    list[i] = row;
  });

  @override
  Future<void> delete(String projectId, String rowId) =>
      _change((d) => d.projects[projectId]?.removeWhere((r) => r.id == rowId));

  @override
  Future<void> rewriteAll(VaultMeta meta, Map<String, List<VaultRow>> rows) => importAll(meta, rows);
}

class _VaultDoc {
  _VaultDoc(this.meta, this.projects);

  VaultMeta? meta;
  final Map<String, List<VaultRow>> projects;

  String encode() => const JsonEncoder.withIndent(' ').convert({
    'v': 1,
    if (meta case final m?)
      'meta': {
        'kdf': m.kdf.toJson(),
        'verifier_ct': base64.encode(m.verifier.cipherText),
        'verifier_nonce': base64.encode(m.verifier.nonce),
      },
    'projects': {
      for (final e in projects.entries)
        e.key: [for (final r in e.value) Map.fromIterables(VaultRow.columns, r.toCells())],
    },
  });

  static _VaultDoc decode(String text) {
    final j = jsonDecode(text);
    if (j is! Map || j['v'] != 1) {
      throw const VaultFailure('The vault file on GitHub is from a newer WorkPulse');
    }
    VaultMeta? meta;
    if (j['meta'] case {'kdf': final Map<String, Object?> kdf, 'verifier_ct': final String ct}) {
      meta = VaultMeta(
        kdf: KdfParams.fromJson(kdf),
        verifier: Sealed(base64.decode(ct), base64.decode('${(j['meta'] as Map)['verifier_nonce'] ?? ''}')),
      );
    }
    final projects = <String, List<VaultRow>>{};
    if (j['projects'] case final Map<String, Object?> ps) {
      for (final e in ps.entries) {
        projects[e.key] = [
          for (final r in (e.value as List?) ?? const [])
            if (r is Map) ?VaultRow.fromCells([for (final c in VaultRow.columns) r[c]]),
        ];
      }
    }
    return _VaultDoc(meta, projects);
  }
}
