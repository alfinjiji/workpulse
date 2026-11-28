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
