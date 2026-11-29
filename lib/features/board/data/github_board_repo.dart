import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/github/api_cache.dart';
import '../../../core/github/github_client.dart';
import '../../../core/github/poller.dart';

const boardQuery = r'''
query($id: ID!, $after: String) {
  rateLimit { remaining resetAt }
  node(id: $id) {
    ... on ProjectV2 {
      id title
      field(name: "Status") { ... on ProjectV2SingleSelectField { id options { id name color } } }
      items(first: 100, after: $after) {
        pageInfo { hasNextPage endCursor }
        nodes {
          id updatedAt
          fieldValueByName(name: "Status") { ... on ProjectV2ItemFieldSingleSelectValue { optionId } }
          content {
            __typename
            ... on DraftIssue { title body assignees(first: 5) { nodes { login } } }
            ... on Issue {
              number title body
              assignees(first: 5) { nodes { login } }
              labels(first: 10) { nodes { name } }
              closedByPullRequestsReferences(first: 1, includeClosedPrs: true) {
                nodes { number state isDraft reviewDecision statusCheckRollup { state } }
              }
            }
            ... on PullRequest {
              number title body
              assignees(first: 5) { nodes { login } }
              labels(first: 10) { nodes { name } }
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
    items.add(
      BoardItem(
        id: n.str('id') ?? '',
        kind: kind,
        number: c.integer('number'),
        title: c.str('title') ?? '(untitled)',
        body: c.str('body') ?? '',
        statusOptionId: n.obj('fieldValueByName')?.str('optionId') ?? '',
        assignees: [for (final a in c.nodes('assignees')) ?a.str('login')],
        labels: [for (final l in c.nodes('labels')) ?l.str('name')],
        linkedPr: _linkedPr(c.nodes('closedByPullRequestsReferences').firstOrNull),
        updatedAt: DateTime.tryParse(n.str('updatedAt') ?? '') ?? DateTime(2000),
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
  );
}

/// Reads boards from Projects (v2). Writes arrive with two-way sync (#8).
class GitHubBoardRepoImpl implements GitHubBoardRepo {
  GitHubBoardRepoImpl({required this.client, required this.cache, required this.projects});

  final GitHubClient client;
  final ApiCache cache;

  /// Looks up the linked project (repo + board id) by WorkPulse project id.
  final Future<Project?> Function(String projectId) projects;
  final _boards = <String, PolledResource<Board>>{};

  static const _noWrites = UnknownFailure('Editing the board arrives with two-way sync (task 08)');

  final _known = <String, Project>{};

  PolledResource<Board> _resource(String projectId) => _boards.putIfAbsent(
    projectId,
    () => PolledResource<Board>(
      cacheKey: 'board:$projectId',
      cache: cache,
      client: client,
      fetch: () async {
        final p = await projects(projectId);
        if (p == null || p.boardId == null) {
          return const Err(NotFoundFailure('This repo has no linked board yet'));
        }
        _known[projectId] = p;
        return _fetchAllPages(p.boardId!);
      },
      map: (data, at) => boardFromGraphQL(_known[projectId]!, data, syncedAt: at),
    ),
  );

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

  @override
  Stream<Board> watchBoard(String projectId) async* {
    // The project must be known before a cached copy can be mapped.
    final p = await projects(projectId);
    if (p == null) throw const NotFoundFailure('Unknown project');
    _known[projectId] = p;
    final res = _resource(projectId);
    if (res.last != null) yield res.last!;
    yield* res.stream; // cached copy first, then polls
  }

  @override
  Future<AppResult<void>> refresh(String projectId) async =>
      (await _resource(projectId).refresh()).map((_) {});

  @override
  Future<AppResult<void>> moveItem(String projectId, String itemId, String toStatusOptionId) async =>
      const Err(_noWrites);

  @override
  Future<AppResult<BoardItem>> createIssue(String projectId, NewTask task) async => const Err(_noWrites);

  @override
  Future<AppResult<BoardItem>> createDraft(String projectId, NewTask task) async => const Err(_noWrites);

  @override
  Future<AppResult<BoardItem>> convertDraft(String projectId, String itemId) async => const Err(_noWrites);

  @override
  Future<AppResult<void>> updateItem(String projectId, String itemId, TaskPatch patch) async =>
      const Err(_noWrites);
}
