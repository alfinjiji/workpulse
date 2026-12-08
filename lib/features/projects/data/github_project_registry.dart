import 'dart:async';

import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/github/github_client.dart';
import '../../../core/settings_store.dart';
import '../domain/linked_repo.dart';

export '../domain/linked_repo.dart';

/// Linked repos live in the settings table (key [key]).
class GitHubProjectRegistry implements ProjectRegistry {
  GitHubProjectRegistry(this._store, this._api);

  static const key = 'projects.linked';
  final SettingsStore _store;
  final GitHubClient _api;
  final _changes = StreamController<List<LinkedRepo>>.broadcast();
  List<LinkedRepo>? _linked;

  Future<List<LinkedRepo>> linked() async {
    if (_linked != null) return _linked!;
    final raw = await _store.read(key);
    return _linked = raw is List
        ? raw.map(LinkedRepo.fromJson).whereType<LinkedRepo>().toList()
        : <LinkedRepo>[];
  }

  @override
  Stream<List<Project>> watchProjects() async* {
    yield [for (final r in await linked()) r.toProject()];
    yield* _changes.stream.map((l) => [for (final r in l) r.toProject()]);
  }

  Future<void> _save(List<LinkedRepo> next) async {
    _linked = next;
    await _store.write(key, [for (final r in next) r.toJson()]);
    _changes.add(next);
  }

  /// Adds or replaces the link for [repo]. Relinking keeps the name and
  /// combined project the user gave it.
  Future<void> link(LinkedRepo repo) async {
    final all = await linked();
    final old = all.where((r) => r.fullName == repo.fullName).firstOrNull;
    final next = old == null ? repo : repo.copyWith(alias: () => old.alias, group: () => old.group);
    await _save([for (final r in all) r.fullName == repo.fullName ? next : r, if (old == null) next]);
  }

  @override
  Future<void> rename(String projectId, String? name) async {
    final alias = _clean(name);
    await _save([
      for (final r in await linked())
        r.name == projectId ? r.copyWith(alias: () => alias == r.name ? null : alias) : r,
    ]);
  }

  @override
  Future<void> setGroup(List<String> projectIds, String? name) async {
    final group = _clean(name);
    final all = await linked();
    final members = all.where((r) => projectIds.contains(r.name)).toList();
    // Members sit together, in the order the first of them was linked.
    final at = all.indexWhere((r) => projectIds.contains(r.name));
    final rest = all.where((r) => !projectIds.contains(r.name)).toList();
    if (at < 0) return;
    final before = all.take(at).where((r) => !projectIds.contains(r.name)).length;
    await _save([
      ...rest.take(before),
      for (final r in members) r.copyWith(group: () => group),
      ...rest.skip(before),
    ]);
  }

  static String? _clean(String? s) => (s == null || s.trim().isEmpty) ? null : s.trim();

  Future<void> unlink(String fullName) async =>
      _save((await linked()).where((r) => r.fullName != fullName).toList());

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
