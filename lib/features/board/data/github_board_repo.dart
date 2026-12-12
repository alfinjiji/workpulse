import 'dart:async';
import 'dart:math';

import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/github/api_cache.dart';
import '../../../core/github/github_client.dart';
import '../../../core/github/poller.dart';
import 'board_mutations.dart';

const boardQuery = r'''
query($id: ID!, $after: String) {
  rateLimit { remaining resetAt }
  node(id: $id) {
    ... on ProjectV2 {
      id title url
      field(name: "Status") { ... on ProjectV2SingleSelectField { id options { id name color } } }
      items(first: 100, after: $after, orderBy: {field: POSITION, direction: ASC}) {
        pageInfo { hasNextPage endCursor }
        nodes {
          id fullDatabaseId updatedAt
          fieldValueByName(name: "Status") { ... on ProjectV2ItemFieldSingleSelectValue { optionId } }
          content {
            __typename
            ... on DraftIssue { id updatedAt title body assignees(first: 5) { nodes { login } } }
            ... on Issue {
              id updatedAt number title body repository { name owner { login } }
              assignees(first: 5) { nodes { login } }
              labels(first: 10) { nodes { name color } }
              closedByPullRequestsReferences(first: 1, includeClosedPrs: true) {
                nodes { number state isDraft reviewDecision statusCheckRollup { state } }
              }
            }
            ... on PullRequest {
              id updatedAt number title body repository { name owner { login } }
              assignees(first: 5) { nodes { login } }
              labels(first: 10) { nodes { name color } }
            }
          }
        }
      }
    }
  }
}''';

ColumnColor _color(String? c) => switch (c) {
  'BLUE' => ColumnColor.blue,
  'GREEN' => ColumnColor.green,
  'YELLOW' => ColumnColor.yellow,
  'ORANGE' => ColumnColor.orange,
  'RED' => ColumnColor.red,
  'PINK' => ColumnColor.pink,
  'PURPLE' => ColumnColor.purple,
  _ => ColumnColor.gray,
};

LinkedPr? _linkedPr(Map<String, Object?>? pr) {
  if (pr == null || pr.integer('number') == null) return null;
  final checks = pr.obj('statusCheckRollup')?.str('state');
  final (status, summary) = switch (pr.str('state')) {
    'MERGED' => (LinkedPrStatus.merged, 'merged'),
    'CLOSED' => (LinkedPrStatus.open, 'closed'),
    _ when checks == 'FAILURE' || checks == 'ERROR' => (LinkedPrStatus.checksFailed, 'checks failing'),
    _ when checks == 'PENDING' || checks == 'EXPECTED' => (LinkedPrStatus.checksRunning, 'checks running'),
    _ when pr.str('reviewDecision') == 'APPROVED' => (LinkedPrStatus.approved, 'approved'),
    _ when pr.str('reviewDecision') == 'CHANGES_REQUESTED' => (
      LinkedPrStatus.changesRequested,
      'changes requested',
    ),
    _ => (LinkedPrStatus.open, pr.flag('isDraft') ? 'draft' : 'open'),
  };
  return LinkedPr(number: pr.integer('number')!, status: status, summary: summary);
}

/// Maps a [boardQuery] response (all pages merged into `node.items.nodes`).
/// Items without a Status land in a "No Status" column, as on GitHub.
Board boardFromGraphQL(Project project, Map<String, Object?> data, {DateTime? syncedAt}) {
  final node = data.obj('node') ?? const {};
  final options = node.obj('field')?.list('options') ?? const [];
  final columns = [
    for (final (i, o) in options.indexed)
      BoardColumn(
        id: o.str('id') ?? '$i',
        name: o.str('name') ?? '?',
        position: i,
        color: _color(o.str('color')),
      ),
  ];
  final items = <BoardItem>[];
  for (final n in node.obj('items')?.list('nodes') ?? const <Map<String, Object?>>[]) {
    final c = n.obj('content');
    if (c == null) continue; // redacted / no access
    final kind = switch (c.str('__typename')) {
      'DraftIssue' => BoardItemKind.draft,
      'PullRequest' => BoardItemKind.pullRequest,
      _ => BoardItemKind.issue,
    };
    // The card changes when its Status moves (item) or its text does (content).
    final itemAt = DateTime.tryParse(n.str('updatedAt') ?? '');
    final contentAt = DateTime.tryParse(c.str('updatedAt') ?? '');
    final updatedAt = switch ((itemAt, contentAt)) {
      (final a?, final b?) => a.isAfter(b) ? a : b,
      (final a?, null) => a,
      (null, final b?) => b,
      _ => DateTime(2000),
    };
    items.add(
      BoardItem(
        id: n.str('id') ?? '',
        itemDbId: n.str('fullDatabaseId') ?? n.integer('fullDatabaseId')?.toString(),
        contentId: c.str('id'),
        repo: switch (c.obj('repository')) {
          final r? when r.str('name') != null => RepoRef(r.obj('owner')?.str('login') ?? '', r.str('name')!),
          _ => null,
        },
        kind: kind,
        number: c.integer('number'),
        title: c.str('title') ?? '(untitled)',
        body: c.str('body') ?? '',
        statusOptionId: n.obj('fieldValueByName')?.str('optionId') ?? '',
        assignees: [for (final a in c.nodes('assignees')) ?a.str('login')],
        labels: [for (final l in c.nodes('labels')) ?l.str('name')],
        linkedPr: _linkedPr(c.nodes('closedByPullRequestsReferences').firstOrNull),
        updatedAt: updatedAt,
      ),
    );
  }
  if (items.any((i) => !columns.any((c) => c.id == i.statusOptionId))) {
    columns.insert(0, const BoardColumn(id: '', name: 'No Status', position: -1));
    for (var i = 0; i < items.length; i++) {
      if (!columns.any((c) => c.id == items[i].statusOptionId)) {
        items[i] = items[i].copyWith(statusOptionId: '');
      }
    }
  }
  return Board(
    projectId: project.id,
    title: node.str('title') ?? project.boardTitle ?? project.name,
    repo: project.repo ?? RepoRef('', project.name),
    columns: columns,
    items: items,
    syncedAt: syncedAt,
    statusFieldId: node.obj('field')?.str('id'),
    url: switch (node.str('url')) {
      final u? => Uri.tryParse(u),
      _ => null,
    },
    labelColors: {
      for (final n in node.obj('items')?.list('nodes') ?? const <Map<String, Object?>>[])
        for (final l in n.obj('content')?.nodes('labels') ?? const <Map<String, Object?>>[])
          ?l.str('name'): ?l.str('color'),
    },
  );
}

/// Projects (v2) boards: read by polling, written through the outbox.
///
/// What the user sees is GitHub's last copy ([_remote]) with every queued op
/// applied on top. When GitHub confirms an op, the change is folded into
/// [_remote] (so the next poll diff doesn't report it as someone else's),
/// later ops of that card are rebased, and the board re-renders.
class GitHubBoardRepoImpl implements GitHubBoardRepo {
  GitHubBoardRepoImpl({
    required this.client,
    required this.cache,
    required this.projects,
    OutboxStore? outbox,
    Backoff backoff = const Backoff(),
    this.confirmWait = const Duration(seconds: 5),
  }) : _writer = BoardWriter(client) {
    worker = OutboxWorker(store: outbox ?? MemoryOutboxStore(), send: _send, backoff: backoff);
    _sub = worker.events.listen(_onOutbox);
    unawaited(worker.start());
  }

  final GitHubClient client;
  final ApiCache cache;

  /// Looks up the linked project (repo + board id) by WorkPulse project id.
  final Future<Project?> Function(String projectId) projects;

  /// How long create / convert wait for GitHub before returning the queued card.
  final Duration confirmWait;

  late final OutboxWorker worker;
  final BoardWriter _writer;
  late final StreamSubscription<OutboxEvent> _sub;
  final _resources = <String, PolledResource<Board>>{};
  final _known = <String, Project>{};
  final _remote = <String, Board>{};
  final _lastPoll = <String, Board>{};
  final _views = <String, StreamController<Board>>{};
  final _lastConfirm = <String, DateTime>{};
  final _changes = StreamController<BoardChange>.broadcast();
  final _conflicts = StreamController<SyncConflict>.broadcast();
  final _failures = StreamController<OutboxOp>.broadcast();
  final _failed = <String>{};
  final _random = Random();

  PolledResource<Board> _resource(String projectId) => _resources.putIfAbsent(
    projectId,
    () => PolledResource<Board>(
      cacheKey: 'board:$projectId',
      cache: cache,
      client: client,
      fetch: () => _fetch(projectId),
      map: (data, at) => boardFromGraphQL(_known[projectId]!, data, syncedAt: at),
    ),
  );

  Future<Project?> _project(String projectId) async {
    final p = await projects(projectId);
    if (p != null) _known[projectId] = p;
    return p;
  }

  /// Fetches the board. A poll that started before one of our writes was
  /// confirmed may predate it, so it is fetched again.
  Future<AppResult<Map<String, Object?>>> _fetch(String projectId) async {
    final p = await _project(projectId);
    if (p == null || p.boardId == null) {
      return const Err(NotFoundFailure('This repo has no linked board yet'));
    }
    late AppResult<Map<String, Object?>> r;
    for (var i = 0; i < 3; i++) {
      final started = DateTime.now();
      r = await _fetchAllPages(p.boardId!);
      final confirmed = _lastConfirm[projectId];
      if (confirmed == null || confirmed.isBefore(started)) break;
    }
    return r;
  }

  Future<AppResult<Map<String, Object?>>> _fetchAllPages(String boardId) async {
    Map<String, Object?>? first;
    final all = <Map<String, Object?>>[];
    String? after;
    for (var page = 0; page < 10; page++) {
      final r = await client.graphql(boardQuery, variables: {'id': boardId, 'after': after});
      if (r case Err(:final error)) return Err(error);
      final data = r.valueOrNull!;
      first ??= data;
      final items = data.obj('node')?.obj('items');
      all.addAll(items?.list('nodes') ?? const []);
      final info = items?.obj('pageInfo');
      if (info == null || !info.flag('hasNextPage')) break;
      after = info.str('endCursor');
    }
    final node = first?.obj('node');
    if (node == null) return const Err(NotFoundFailure('Board not found, or no access'));
    return Ok({
      ...first!,
      'node': {
        ...node,
        'items': {'nodes': all},
      },
    });
  }

  // ---------------------------------------------------------------- reads

  StreamController<Board> _view(String projectId) => _views.putIfAbsent(projectId, () {
    StreamSubscription<Board>? sub;
    late final StreamController<Board> c;
    c = StreamController<Board>.broadcast(
      onListen: () => sub = _resource(projectId).stream.listen(
        (b) => _onPoll(projectId, b),
        onError: (Object e) {
          if (_remote[projectId] == null) c.addError(e);
        },
      ),
      onCancel: () => sub?.cancel(),
    );
    return c;
  });

  Board? _current(String projectId) {
    final r = _remote[projectId];
    return r == null ? null : BoardOps.apply(r, worker.ops);
  }

  void _render(String projectId) {
    final v = _views[projectId];
    final b = _current(projectId);
    if (v != null && b != null && !v.isClosed) v.add(b);
  }

  void _onPoll(String projectId, Board fresh) {
    // Each poll arrives here once, whether by the stream or by refresh().
    if (identical(_lastPoll[projectId], fresh)) return;
    _lastPoll[projectId] = fresh;
    final prev = _remote[projectId];
    _remote[projectId] = fresh;
    if (prev != null) {
      for (final c in diffBoards(prev, fresh)) {
        _changes.add(c);
      }
    }
    // A cached copy (syncedAt null) is too old to judge conflicts by.
    if (fresh.syncedAt != null) {
      unawaited(_checkConflicts(projectId, fresh));
      unawaited(worker.retryOffline()); // GitHub is reachable again
    }
    _render(projectId);
  }

  Future<void> _checkConflicts(String projectId, Board fresh) async {
    for (final op in worker.ops) {
      if (op.projectId != projectId || op.id == worker.inFlightId) continue;
      switch (checkConflict(op, fresh.item(op.itemId))) {
        case NoConflict():
          break;
        case Rebase(:final updatedAt):
          await worker.rewrite(
            (o) => o.id == op.id,
            (o) => {
              ...o.payload,
              'base': {...?BoardOps.baseOf(o), 'updatedAt': updatedAt.toUtc().toIso8601String()},
            },
          );
        case GitHubWins(:final conflict):
          await worker.discard(op.id);
          _conflicts.add(conflict);
      }
    }
    _render(projectId);
  }

  @override
  Stream<Board> watchBoard(String projectId) async* {
    // The project must be known before a cached copy can be mapped.
    final p = await _project(projectId);
    if (p == null) throw const NotFoundFailure('Unknown project');
    await worker.load();
    final view = _view(projectId);
    if (_current(projectId) case final b?) yield b;
    yield* view.stream;
  }

  @override
  Future<AppResult<void>> refresh(String projectId) async {
    await _project(projectId);
    final r = await _resource(projectId).refresh();
    if (r case Ok(:final value)) _onPoll(projectId, value);
    unawaited(worker.drain());
    return r.map((_) {});
  }

  @override
  Stream<BoardChange> changes() => _changes.stream;

  @override
  Stream<OutboxOp> syncFailures() => _failures.stream;

  @override
  Stream<SyncConflict> conflicts() => _conflicts.stream;

  // --------------------------------------------------------------- writes

  Future<AppResult<Map<String, Object?>>> _send(
    OutboxOp op,
    Future<void> Function(Map<String, Object?>) checkpoint,
  ) async {
    final p = _known[op.projectId] ?? await _project(op.projectId);
    if (p == null) return const Err(NotFoundFailure('This project is no longer linked'));
    return _writer.send(op, SendContext(project: p, board: _remote[op.projectId]), checkpoint);
  }

  void _onOutbox(OutboxEvent e) {
    // Announce each op once when it runs out of retries (again after a Retry).
    if (e is OutboxChanged && e.op.failed) {
      if (_failed.add(e.op.id)) _failures.add(e.op);
    } else {
      _failed.remove(e.op.id);
    }
    if (e case OutboxConfirmed(:final op, :final result)) {
      unawaited(_confirmed(op, result));
    } else {
      _render(e.op.projectId);
    }
  }

  /// Folds a confirmed op into GitHub's copy and rebases later ops.
  Future<void> _confirmed(OutboxOp op, Map<String, Object?> result) async {
    final pid = op.projectId;
    _lastConfirm[pid] = DateTime.now();
    final remote = _remote[pid];
    final at = DateTime.tryParse(result['updatedAt'] as String? ?? '') ?? DateTime.now().toUtc();
    final realId = result['itemId'] as String? ?? op.itemId;
    if (remote != null) {
      final items = [...remote.items];
      final i = items.indexWhere((x) => x.id == realId || x.id == op.itemId);
      final before = i >= 0 ? items[i] : null;
      var after = BoardOps.applyOne(op, before);
      if (after != null) {
        after = after.copyWith(
          id: realId,
          contentId: result['contentId'] as String?,
          number: result['number'] as int?,
          syncState: SyncState.synced,
          updatedAt: before != null && before.updatedAt.isAfter(at) ? before.updatedAt : at,
        );
        if (i >= 0) {
          items[i] = after;
        } else {
          items.add(after); // GitHub adds new items at the bottom
        }
        final pos = op.type == OutboxOpType.moveItem ? BoardOps.positionOf(op.payload) : null;
        _remote[pid] = remote.copyWith(items: pos == null ? items : BoardOps.place(items, realId, pos));
      }
    }
    // Later ops of the card: swap a local id for the real one, and move their
    // base up to the confirmed copy so our own write isn't seen as a conflict.
    final confirmed = _remote[pid]?.item(realId);
    await worker.rewrite(
      (o) => o.projectId == pid && (o.itemId == op.itemId || o.itemId == realId),
      (o) => {
        ...o.payload,
        'itemId': realId,
        if (confirmed != null && o.payload['base'] != null) 'base': BoardOps.base(confirmed),
      },
    );
    _render(pid);
  }

  /// GitHub's copy of a card if it has one (the base for conflicts), else
  /// what the user sees.
  BoardItem? _baseItem(String projectId, String itemId) =>
      _remote[projectId]?.item(itemId) ?? _current(projectId)?.item(itemId);

  /// Queues an op and waits until GitHub answered its first send, or
  /// [confirmWait]. Returns the op and GitHub's answer, if any.
  Future<(OutboxOp, OutboxEvent?)> _enqueueAndWait(Future<OutboxOp> Function() enqueue) async {
    OutboxOp? mine;
    OutboxEvent? answer;
    final done = Completer<void>();
    final seen = <OutboxEvent>[];
    bool isAnswer(OutboxEvent e) =>
        e.op.id == mine?.id &&
        (e is OutboxConfirmed || e is OutboxDiscarded || (e is OutboxChanged && e.op.attempts > 0));
    void check(OutboxEvent e) {
      if (answer == null && isAnswer(e)) {
        answer = e;
        if (!done.isCompleted) done.complete();
      }
    }

    final sub = worker.events.listen((e) => mine == null ? seen.add(e) : check(e));
    final op = mine = await enqueue();
    seen.forEach(check);
    await done.future.timeout(confirmWait, onTimeout: () {});
    await sub.cancel();
    return (op, answer);
  }

  /// The card after [op] was answered: GitHub's copy when confirmed,
  /// otherwise the queued local view.
  BoardItem _resultItem(String projectId, OutboxOp op, OutboxEvent? answer, {required String fallbackId}) {
    if (answer case OutboxConfirmed(:final result)) {
      final realId = result['itemId'] as String? ?? fallbackId;
      return _current(projectId)?.item(realId) ??
          (BoardOps.applyOne(op, _baseItem(projectId, op.itemId)) ?? BoardOps.applyOne(op, null)!).copyWith(
            id: realId,
            number: result['number'] as int?,
            contentId: result['contentId'] as String?,
            syncState: SyncState.synced,
          );
    }
    return _current(projectId)?.item(fallbackId) ??
        BoardOps.applyOne(op, _baseItem(projectId, op.itemId)) ??
        BoardOps.applyOne(op, null)!;
  }

  Future<AppResult<BoardItem>> _create(String projectId, NewTask task, OutboxOpType type) async {
    if (task.title.trim().isEmpty) return const Err(UnknownFailure('A title is required'));
    if (await _project(projectId) == null) return const Err(NotFoundFailure('Unknown project'));
    final localId =
        'local:${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${_random.nextInt(1 << 30).toRadixString(36)}';
    final (op, answer) = await _enqueueAndWait(
      () => worker.enqueue(type, BoardOps.create(projectId, localId, task)),
    );
    // Refused (not just unreachable): say why and drop the op, so asking
    // again can't create a second card. Once GitHub has the issue or card,
    // the op stays queued to finish the job.
    if (answer case OutboxChanged(op: OutboxOp(:final lastError, :final lastErrorKind))
        when lastErrorKind != OutboxErrorKind.offline && lastErrorKind != OutboxErrorKind.rateLimited) {
      final queued = worker.ops.where((o) => o.id == op.id).firstOrNull;
      if (queued != null && queued.payload['issueId'] == null && queued.payload['projectItemId'] == null) {
        await worker.discard(op.id);
        return Err(UnknownFailure(lastError ?? BoardOps.failureText(type)));
      }
    }
    return Ok(_resultItem(projectId, op, answer, fallbackId: localId));
  }

  @override
  Future<AppResult<BoardItem>> createIssue(String projectId, NewTask task) =>
      _create(projectId, task, OutboxOpType.createIssue);

  @override
  Future<AppResult<BoardItem>> createDraft(String projectId, NewTask task) =>
      _create(projectId, task, OutboxOpType.createDraft);

  @override
  Future<AppResult<void>> moveItem(
    String projectId,
    String itemId,
    String toStatusOptionId, {
    CardPosition? position,
  }) async {
    await worker.load();
    final item = _baseItem(projectId, itemId);
    if (item == null) return const Err(NotFoundFailure('Card not found'));
    // GitHub can't place a card after one it doesn't have yet: go to the end.
    final after = position?.afterId;
    if (after != null && after.startsWith('local:')) position = null;
    await worker.enqueue(
      OutboxOpType.moveItem,
      BoardOps.move(projectId, item, toStatusOptionId, position: position),
      // A newer move replaces an unsent one (position included); the first
      // base is kept for the conflict check.
      mergePayload: (older, newer) => {...newer, 'base': older['base']},
    );
    return const Ok(null);
  }

  @override
  Future<AppResult<void>> updateItem(String projectId, String itemId, TaskPatch patch) async {
    if (patch.title != null && patch.title!.trim().isEmpty) {
      return const Err(UnknownFailure('A title is required'));
    }
    if (patch.isEmpty) return const Ok(null);
    await worker.load();
    final item = _baseItem(projectId, itemId);
    if (item == null) return const Err(NotFoundFailure('Card not found'));
    await worker.enqueue(
      OutboxOpType.editItem,
      BoardOps.edit(projectId, item, patch),
      mergePayload: BoardOps.mergeEdit,
    );
    return const Ok(null);
  }

  @override
  Future<AppResult<BoardItem>> convertDraft(String projectId, String itemId) async {
    await worker.load();
    final item = _baseItem(projectId, itemId);
    if (item == null || !item.isDraft) return const Err(NotFoundFailure('Draft not found'));
    final (op, answer) = await _enqueueAndWait(
      () => worker.enqueue(OutboxOpType.convertDraft, BoardOps.convert(projectId, item)),
    );
    if (answer is OutboxDiscarded) return const Err(NotFoundFailure('Draft not found'));
    return Ok(_resultItem(projectId, op, answer, fallbackId: itemId));
  }

  @override
  Future<AppResult<void>> retrySync(String projectId, String itemId) async {
    await worker.load();
    await worker.retryWhere((o) => o.projectId == projectId && o.itemId == itemId);
    return const Ok(null);
  }

  Future<void> dispose() async {
    await _sub.cancel();
    await worker.dispose();
    for (final r in _resources.values) {
      await r.dispose();
    }
    for (final v in _views.values) {
      await v.close();
    }
    await _changes.close();
    await _conflicts.close();
    await _failures.close();
  }
}
