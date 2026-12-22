import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/settings_store.dart';

@immutable
class PullsView {
  const PullsView({
    this.projectIds = const {},
    this.status = PrStatusFilter.open,
    this.query = '',
    this.selected,
  });

  /// Empty means all projects.
  final Set<String> projectIds;
  final PrStatusFilter status;
  final String query;
  final String? selected;

  bool get isFiltered => projectIds.isNotEmpty || status != PrStatusFilter.open || query.isNotEmpty;

  bool matchesProject(PullRequest pr) => projectIds.isEmpty || projectIds.contains(pr.projectId);

  bool matchesQuery(PullRequest pr) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    final n = q.startsWith('#') ? q.substring(1) : q;
    return pr.title.toLowerCase().contains(q) || '${pr.number}' == n || pr.headRef.toLowerCase().contains(q);
  }

  bool matches(PullRequest pr) => matchesProject(pr) && status.matches(pr.state) && matchesQuery(pr);

  PullsView copyWith({Set<String>? projectIds, PrStatusFilter? status, String? query, String? selected}) =>
      PullsView(
        projectIds: projectIds ?? this.projectIds,
        status: status ?? this.status,
        query: query ?? this.query,
        selected: selected ?? this.selected,
      );

  Map<String, Object?> toJson() => {'projects': projectIds.toList()..sort(), 'status': status.name};

  static PullsView fromJson(Object? json) {
    if (json is! Map) return const PullsView();
    final projects = json['projects'];
    return PullsView(
      projectIds: projects is List ? projects.whereType<String>().toSet() : const {},
      status: PrStatusFilter.values.asNameMap()[json['status']] ?? PrStatusFilter.open,
    );
  }
}

/// Project + Status filters for the Pull requests screen, remembered between
/// sessions in the settings table. The search text is not remembered.
class PullsController extends Notifier<PullsView> {
  static const settingsKey = 'pulls.filter';

  @override
  PullsView build() {
    unawaited(_restore());
    return const PullsView();
  }

  Future<void> _restore() async {
    final saved = PullsView.fromJson(await ref.read(settingsStoreProvider).read(settingsKey));
    state = saved.copyWith(query: state.query, selected: state.selected);
  }

  void _save() => unawaited(ref.read(settingsStoreProvider).write(settingsKey, state.toJson()));

  void toggleProject(String id) {
    final next = {...state.projectIds};
    if (!next.remove(id)) next.add(id);
    state = state.copyWith(projectIds: next);
    _save();
  }

  /// Shows exactly [ids] (empty: every project).
  void setProjects(Set<String> ids) {
    state = state.copyWith(projectIds: ids);
    _save();
  }

  void allProjects() {
    state = state.copyWith(projectIds: const {});
    _save();
  }

  void setStatus(PrStatusFilter s) {
    state = state.copyWith(status: s);
    _save();
  }

  void setQuery(String q) => state = state.copyWith(query: q);

  void select(String prId) => state = state.copyWith(selected: prId);

  void clear() {
    state = PullsView(selected: state.selected);
    _save();
  }
}

final pullsViewProvider = NotifierProvider<PullsController, PullsView>(PullsController.new);

/// The PRs the list shows, newest first.
final visiblePullsProvider = Provider<List<PullRequest>>((ref) {
  final view = ref.watch(pullsViewProvider);
  final all = ref.watch(pullsProvider).value ?? const <PullRequest>[];
  return all.where(view.matches).toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
});

/// How far the selected PR is behind its base; null while that is unknown or
/// can't be told (the banner then stays away). Read again with every new
/// list, since the base may have moved.
final branchStatusProvider = FutureProvider.autoDispose.family<BranchStatus?, String>((ref, prId) async {
  final pr = ref.watch(pullsProvider).value?.where((p) => p.id == prId).firstOrNull;
  if (pr == null || !pr.isOpen) return null;
  return (await ref.watch(pullRepoProvider).branchStatus(pr)).valueOrNull;
});

/// One PR's "Update branch".
@immutable
class BranchUpdate {
  const BranchUpdate({this.busy = false, this.error, this.updatedHead});

  final bool busy;
  final String? error;

  /// The head commit that was updated: the list may still show it until
  /// GitHub's next answer.
  final String? updatedHead;
}

class BranchUpdates extends Notifier<Map<String, BranchUpdate>> {
  @override
  Map<String, BranchUpdate> build() => const {};

  void _set(String id, BranchUpdate update) => state = {...state, id: update};

  /// Updates [pr]'s branch from its base. Null on success.
  Future<AppFailure?> update(PullRequest pr, BranchUpdateMethod method) async {
    if (state[pr.id]?.busy ?? false) return null;
    _set(pr.id, const BranchUpdate(busy: true));
    final r = await ref.read(pullRepoProvider).updateBranch(pr, method);
    if (!ref.mounted) return r.errorOrNull;
    _set(pr.id, switch (r) {
      Ok() => BranchUpdate(updatedHead: pr.headRefOid),
      Err(:final error) => BranchUpdate(error: error.message),
    });
    return r.errorOrNull;
  }
}

final branchUpdatesProvider = NotifierProvider<BranchUpdates, Map<String, BranchUpdate>>(BranchUpdates.new);
