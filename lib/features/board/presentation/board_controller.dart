import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';

/// The selected project's board, cached and live.
final boardProvider = StreamProvider.family<Board, String>(
  (ref, projectId) => ref.watch(boardRepoProvider).watchBoard(projectId),
);

class BoardFilterController extends Notifier<BoardFilter> {
  @override
  BoardFilter build() => const BoardFilter();

  void setQuery(String q) => state = state.copyWith(query: q);
  void toggleMine() => state = state.copyWith(mineOnly: !state.mineOnly);
  void toggleLabel(String label) {
    final next = {...state.labels};
    if (!next.remove(label)) next.add(label);
    state = state.copyWith(labels: next);
  }

  void clear() => state = const BoardFilter();
}

final boardFilterProvider = NotifierProvider<BoardFilterController, BoardFilter>(BoardFilterController.new);

/// Board writes. Each returns the failure (if any) so the UI can react.
class BoardActions {
  BoardActions(this._ref);
  final Ref _ref;

  GitHubBoardRepo get _repo => _ref.read(boardRepoProvider);

  /// Moves the card to [toColumn]; with [position], also to that place in
  /// the board's order (drag to reorder).
  Future<AppFailure?> move(
    String projectId,
    BoardItem item,
    String toColumn, {
    CardPosition? position,
  }) async {
    final unchanged = item.statusOptionId == toColumn && position == null;
    if (unchanged && item.syncState != SyncState.failed) return null;
    return (await _repo.moveItem(projectId, item.id, toColumn, position: position)).errorOrNull;
  }

  /// Re-sends the card's changes that didn't sync.
  Future<AppFailure?> retry(String projectId, BoardItem item) async =>
      (await _repo.retrySync(projectId, item.id)).errorOrNull;

  /// Title, description, labels and assignees; unchanged fields are left out.
  Future<AppFailure?> edit(String projectId, BoardItem item, TaskPatch patch) async =>
      (await _repo.updateItem(projectId, item.id, patch)).errorOrNull;

  Future<AppResult<BoardItem>> create(String projectId, NewTask task) =>
      task.asDraft ? _repo.createDraft(projectId, task) : _repo.createIssue(projectId, task);

  Future<AppResult<BoardItem>> convert(String projectId, BoardItem draft) =>
      _repo.convertDraft(projectId, draft.id);

  Future<AppFailure?> refresh(String projectId) async => (await _repo.refresh(projectId)).errorOrNull;
}

final boardActionsProvider = Provider<BoardActions>(BoardActions.new);

/// A task number to open as soon as the board shows it (a `#58` chip in a
/// note). Cleared once opened.
class PendingOpenTask extends Notifier<int?> {
  @override
  int? build() => null;

  void open(int number) => state = number;
  void clear() => state = null;
}

final pendingOpenTaskProvider = NotifierProvider<PendingOpenTask, int?>(PendingOpenTask.new);
