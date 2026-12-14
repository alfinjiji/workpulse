import 'dart:async';
import 'dart:convert';

import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/github/github_client.dart';
import '../../../core/settings_store.dart';
import '../domain/linked_repo.dart';

export '../domain/linked_repo.dart';

/// Linked repos live in the settings table (key [key]).
class GitHubProjectRegistry implements ProjectRegistry {
  GitHubProjectRegistry(this._store, this._api, {this.changes});

  static const key = 'projects.linked';
  final SettingsStore _store;
  final GitHubClient _api;

  /// Told about edits, for config sync.
  final ConfigChanges? changes;
  final _changes = StreamController<List<LinkedRepo>>.broadcast();
  List<LinkedRepo>? _linked;
  Future<void>? _busy;

  /// Runs [body] while no other change to the linked list is in progress.
  /// Config sync holds this from before its database transaction until it has
  /// applied, so an edit is never overwritten and the two can't wait on each
  /// other. Not re-entrant.
  Future<T> locked<T>(Future<T> Function() body) async {
    while (_busy != null) {
      await _busy;
    }
    final done = Completer<void>();
    _busy = done.future;
    try {
      return await body();
    } finally {
      _busy = null;
      done.complete();
    }
  }

  Future<List<LinkedRepo>> linked() async {
    if (_linked != null) return _linked!;
    final raw = await _store.read(key);
    final stored = raw is List
        ? raw.map(LinkedRepo.fromJson).whereType<LinkedRepo>().toList()
        : <LinkedRepo>[];
    // Lists saved before repos had a position keep their order.
    return _linked = [for (final (i, r) in stored.indexed) r.position == null ? r.copyWith(position: i) : r];
  }

  @override
  Stream<List<Project>> watchProjects() async* {
    yield [for (final r in await linked()) r.toProject()];
    yield* _changes.stream.map((l) => [for (final r in l) r.toProject()]);
  }

  Future<void> _save(List<LinkedRepo> next) async {
    final old = {for (final r in await linked()) r.fullName: jsonEncode(r.toJson())};
    await _write(next);
    for (final r in next) {
      if (old.remove(r.fullName) != jsonEncode(r.toJson())) {
        await changes?.changed(ConfigKind.repo, r.fullName);
      }
    }
    for (final gone in old.keys) {
      await changes?.deleted(ConfigKind.repo, gone);
    }
  }

  Future<void> _write(List<LinkedRepo> next) async {
    _linked = next;
    await _store.write(key, [for (final r in next) r.toJson()]);
    _changes.add(next);
  }

  /// Config sync's way in: adds or replaces [upserts] and drops [removed]
  /// (by full name). Not reported as a local edit. Call inside [locked].
  Future<void> applySynced(List<LinkedRepo> upserts, Set<String> removed) async {
    if (upserts.isEmpty && removed.isEmpty) return;
    final byName = {
      for (final r in await linked())
        if (!removed.contains(r.fullName)) r.fullName: r,
      for (final r in upserts) r.fullName: r,
    };
    final next = byName.values.toList()
      ..sort((a, b) {
        final byPosition = (a.position ?? 0).compareTo(b.position ?? 0);
        return byPosition != 0 ? byPosition : a.fullName.compareTo(b.fullName);
      });
    await _write(next);
  }

  /// Adds or replaces the link for [repo]. Relinking keeps the name and
  /// combined project the user gave it.
  Future<void> link(LinkedRepo repo) => locked(() async {
    final all = await linked();
    final old = all.where((r) => r.fullName == repo.fullName).firstOrNull;
    final last = all.fold(-1, (max, r) => (r.position ?? 0) > max ? r.position ?? 0 : max);
    final next = old == null
        ? repo.copyWith(position: last + 1)
        : repo.copyWith(alias: () => old.alias, group: () => old.group, position: old.position);
    await _save([for (final r in all) r.fullName == repo.fullName ? next : r, if (old == null) next]);
  });

  @override
  Future<void> rename(String projectId, String? name) => locked(() async {
    final alias = _clean(name);
    await _save([
      for (final r in await linked())
        r.name == projectId ? r.copyWith(alias: () => alias == r.name ? null : alias) : r,
    ]);
  });

  @override
  Future<void> setGroup(List<String> projectIds, String? name) => locked(() async {
    final group = _clean(name);
    final all = await linked();
    final members = all.where((r) => projectIds.contains(r.name)).toList();
    // Members sit together, in the order the first of them was linked.
    final at = all.indexWhere((r) => projectIds.contains(r.name));
    final rest = all.where((r) => !projectIds.contains(r.name)).toList();
    if (at < 0) return;
    final before = all.take(at).where((r) => !projectIds.contains(r.name)).length;
    // Only members move (they share the first one's position), so grouping
    // doesn't count as an edit of the other repos.
    final anchor = members.first.position;
    await _save([
      ...rest.take(before),
      for (final r in members) r.copyWith(group: () => group, position: anchor),
      ...rest.skip(before),
    ]);
  });

  static String? _clean(String? s) => (s == null || s.trim().isEmpty) ? null : s.trim();

  Future<void> unlink(String fullName) =>
      locked(() async => _save((await linked()).where((r) => r.fullName != fullName).toList()));

  static const _candidatesQuery = r'''
query {
  viewer {
    login
    projectsV2(first: 50) { nodes { id title number closed } }
    repositories(first: 100, orderBy: {field: PUSHED_AT, direction: DESC},
                 affiliations: [OWNER, COLLABORATOR, ORGANIZATION_MEMBER]) {
      nodes { name isPrivate owner { login } projectsV2(first: 20) { nodes { id title number closed } } }
    }
  }
}''';

  /// The user's repos with the boards linked to each, plus the user's own
  /// boards (which can be picked for any repo).
  Future<AppResult<(List<RepoChoice>, List<BoardChoice>)>> candidates() async {
    final r = await _api.graphql(_candidatesQuery);
    if (r case Err(:final error)) return Err(error);
    final viewer = r.valueOrNull!.obj('viewer') ?? const {};
    final login = viewer.str('login') ?? '';
    List<BoardChoice> boards(Map<String, Object?> node, String owner) => [
      for (final b in node.nodes('projectsV2'))
        if (!b.flag('closed') && b.str('id') != null)
          BoardChoice(
            id: b.str('id')!,
            title: b.str('title') ?? 'Untitled',
            number: b.integer('number') ?? 0,
            owner: owner,
          ),
    ];
    final repos = [
      for (final n in viewer.nodes('repositories'))
        RepoChoice(
          owner: n.obj('owner')?.str('login') ?? '',
          name: n.str('name') ?? '',
          isPrivate: n['isPrivate'] is bool ? n['isPrivate'] as bool : null,
          boards: boards(n, n.obj('owner')?.str('login') ?? ''),
        ),
    ];
    return Ok((repos, boards(viewer, login)));
  }
}
