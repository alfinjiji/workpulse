import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workpulse/core/db/database.dart';
import 'package:workpulse/core/github/api_cache.dart';
import 'package:workpulse/core/github/github_client.dart';
import 'package:workpulse/core/sync/db_outbox_store.dart';
import 'package:workpulse/features/board/data/board_mutations.dart';
import 'package:workpulse/features/board/data/github_board_repo.dart';
import 'package:workpulse_core/workpulse_core.dart';

import 'fixtures.dart';

const project = Project(
  id: 'nestofar',
  name: 'nestofar',
  repo: RepoRef('alfinjiji', 'nestofar'),
  boardId: 'PVT_1',
);

/// One GraphQL request: its operation name (`Board` for the board read) and variables.
typedef Call = ({String op, Map<String, Object?> vars, String query});

/// A fake GitHub GraphQL endpoint. [reply] answers by operation name.
class FakeGitHub {
  FakeGitHub({Map<String, Object? Function(Map<String, Object?> vars)>? replies}) {
    this.replies.addAll(replies ?? const {});
  }

  final calls = <Call>[];
  final replies = <String, Object? Function(Map<String, Object?> vars)>{
    'Board': (_) =>
        boardPage(items: [issueItem('PVTI_58', 58, 'S3 uploads', 'o1'), draftItem('PVTI_d', 'Idea', 'o1')]),
    'RepoMeta': (_) => {
      'data': {
        'repository': {
          'id': 'R_1',
          'labels': {
            'nodes': [
              {'id': 'L_bug', 'name': 'bug'},
              {'id': 'L_be', 'name': 'backend'},
            ],
          },
          'assignableUsers': {
            'nodes': [
              {'id': 'U_1', 'login': 'alfinjiji'},
            ],
          },
        },
      },
    },
    'MoveItem': (v) => _data('updateProjectV2ItemFieldValue', 'projectV2Item', v['item']),
    'ItemPosition': (_) => {
      'data': {
        'updateProjectV2ItemPosition': {'clientMutationId': null},
      },
    },
    'ClearStatus': (v) => _data('clearProjectV2ItemFieldValue', 'projectV2Item', v['item']),
    'CreateIssue': (_) => {
      'data': {
        'createIssue': {
          'issue': {'id': 'I_80', 'number': 80, 'updatedAt': '2026-11-29T10:00:00Z'},
        },
      },
    },
    'AddItem': (_) => _data('addProjectV2ItemById', 'item', 'PVTI_80'),
    'AddDraft': (_) => {
      'data': {
        'addProjectV2DraftIssue': {
          'projectItem': {
            'id': 'PVTI_new',
            'updatedAt': '2026-11-29T10:00:00Z',
            'content': {'id': 'DI_new'},
          },
        },
      },
    },
    'UpdateIssue': (v) => _data('updateIssue', 'issue', v['id']),
    'UpdateDraft': (v) => _data('updateProjectV2DraftIssue', 'draftIssue', v['id']),
    'ConvertDraft': (_) => {
      'data': {
        'convertProjectV2DraftIssueItemToIssue': {
          'item': {
            'id': 'PVTI_d',
            'updatedAt': '2026-11-29T10:00:00Z',
            'content': {'id': 'I_81', 'number': 81, 'updatedAt': '2026-11-29T10:00:00Z'},
          },
        },
      },
    },
  };

  /// REST requests (label creation), answered by [restReply].
  final rest = <({String method, String path, String body})>[];
  ({int status, Object body}) Function(http.Request req) restReply = (req) =>
      (status: 201, body: {'node_id': 'L_new_${(jsonDecode(req.body) as Map<String, Object?>)['name']}'});

  /// While true every request fails as if offline.
  bool offline = false;

  static Map<String, Object?> _data(String field, String key, Object? id) => {
    'data': {
      field: {
        key: {'id': id, 'updatedAt': '2026-11-29T10:00:00Z'},
      },
    },
  };

  static String opName(String query) {
    final m = RegExp(r'^\s*(?:query|mutation)\s+(\w+)').firstMatch(query);
    return m?.group(1) ?? 'Board';
  }

  List<String> get mutations => [
    for (final c in calls)
      if (c.query.trimLeft().startsWith('mutation')) c.op,
  ];

  Call last(String op) => calls.lastWhere((c) => c.op == op);

  late final http.Client client = MockClient((req) async {
    if (offline) throw const SocketException('offline');
    if (req.url.path != '/graphql') {
      rest.add((method: req.method, path: req.url.path, body: req.body));
      final r = restReply(req);
      return http.Response(jsonEncode(r.body), r.status, headers: {'content-type': 'application/json'});
    }
    final body = jsonDecode(req.body) as Map<String, Object?>;
    final query = body['query']! as String;
    final vars = (body['variables'] as Map<String, Object?>?) ?? const {};
    final op = opName(query);
    calls.add((op: op, vars: vars, query: query));
    final reply = replies[op];
    if (reply == null) return http.Response('{"message":"no reply for $op"}', 500);
    return http.Response(jsonEncode(reply(vars)), 200, headers: {'content-type': 'application/json'});
  });
}

void main() {
  late FakeGitHub gh;
  late MemoryOutboxStore store;
  late GitHubBoardRepoImpl repo;

  GitHubBoardRepoImpl make() => GitHubBoardRepoImpl(
    client: GitHubClient(http: gh.client, token: () async => 't'),
    cache: MemoryApiCache(),
    projects: (_) async => project,
    outbox: store,
    backoff: const Backoff(base: Duration(hours: 1)), // no automatic re-sends during a test
    confirmWait: const Duration(seconds: 2),
  );

  setUp(() {
    gh = FakeGitHub();
    store = MemoryOutboxStore();
    repo = make();
  });
  tearDown(() => repo.dispose());

  Future<Board> loaded() => repo.watchBoard('nestofar').firstWhere((b) => b.syncedAt != null);

  group('mutation request shapes', () {
    test('move: updateProjectV2ItemFieldValue with the Status field and option', () async {
      await loaded();
      await repo.moveItem('nestofar', 'PVTI_58', 'o2');
      await repo.worker.drain();
      final c = gh.last('MoveItem');
      expect(c.query, contains('updateProjectV2ItemFieldValue(input: {projectId: \$project, itemId: \$item'));
      expect(c.query, contains('value: {singleSelectOptionId: \$option}'));
      expect(c.vars, {'project': 'PVT_1', 'item': 'PVTI_58', 'field': 'F1', 'option': 'o2'});
      expect(store.ops, isEmpty);
    });

    test('board items are read in the board\'s manual order', () async {
      await loaded();
      expect(gh.last('Board').query, contains('orderBy: {field: POSITION, direction: ASC}'));
    });

    test('reorder within a column: only updateProjectV2ItemPosition, shown at once', () async {
      await loaded();
      await repo.moveItem('nestofar', 'PVTI_d', 'o1', position: const CardPosition.top());
      expect((await repo.watchBoard('nestofar').first).items.map((i) => i.id), ['PVTI_d', 'PVTI_58']);
      await repo.worker.drain();
      expect(gh.last('ItemPosition').vars, {'project': 'PVT_1', 'item': 'PVTI_d', 'after': null});
      expect(gh.calls.where((c) => c.op == 'MoveItem'), isEmpty);
      expect((await repo.watchBoard('nestofar').first).items.map((i) => i.id), ['PVTI_d', 'PVTI_58']);
    });

    test('move to another column at a place: Status, then position', () async {
      await loaded();
      await repo.moveItem('nestofar', 'PVTI_58', 'o2', position: const CardPosition.after('PVTI_d'));
      await repo.worker.drain();
      expect(gh.last('MoveItem').vars['option'], 'o2');
      expect(gh.last('ItemPosition').vars['after'], 'PVTI_d');
    });

    test('move to No Status clears the field', () async {
      await loaded();
      await repo.moveItem('nestofar', 'PVTI_58', '');
      await repo.worker.drain();
      expect(gh.last('ClearStatus').vars, {'project': 'PVT_1', 'item': 'PVTI_58', 'field': 'F1'});
    });

    test('new issue: createIssue → addProjectV2ItemById → set Status', () async {
      await loaded();
      final r = await repo.createIssue(
        'nestofar',
        const NewTask(
          title: ' Retry with backoff ',
          body: '- [ ] 5 times',
          statusOptionId: 'o2',
          labels: ['backend'],
          assignees: ['AlfinJiji'],
        ),
      );
      expect(gh.mutations, ['CreateIssue', 'AddItem', 'MoveItem']);
      expect(gh.last('CreateIssue').vars, {
        'repo': 'R_1',
        'title': 'Retry with backoff',
        'body': '- [ ] 5 times',
        'labels': ['L_be'],
        'assignees': ['U_1'],
      });
      expect(gh.last('AddItem').vars, {'project': 'PVT_1', 'content': 'I_80'});
      expect(gh.last('MoveItem').vars['item'], 'PVTI_80');
      expect(gh.last('MoveItem').vars['option'], 'o2');
      final item = r.valueOrNull!;
      expect(item.id, 'PVTI_80');
      expect(item.number, 80);
      expect(item.syncState, SyncState.synced);
      final board = await repo.watchBoard('nestofar').first;
      expect(board.items.where((i) => i.title == 'Retry with backoff'), hasLength(1));
    });

    test('new draft: addProjectV2DraftIssue → set Status (no labels)', () async {
      await loaded();
      final r = await repo.createDraft(
        'nestofar',
        const NewTask(title: 'Spike', statusOptionId: 'o3', asDraft: true, assignees: ['alfinjiji']),
      );
      expect(gh.mutations, ['AddDraft', 'MoveItem']);
      expect(gh.last('AddDraft').vars, {
        'project': 'PVT_1',
        'title': 'Spike',
        'assignees': ['U_1'],
      });
      expect(r.valueOrNull!.id, 'PVTI_new');
      expect(r.valueOrNull!.isDraft, isTrue);
    });

    test('edit issue: updateIssue with only the changed fields', () async {
      await loaded();
      await repo.updateItem('nestofar', 'PVTI_58', const TaskPatch(title: 'S3 multipart', labels: ['bug']));
      await repo.worker.drain();
      final c = gh.last('UpdateIssue');
      expect(c.query, contains('updateIssue(input: {id: \$id'));
      expect(c.vars, {
        'id': 'I_58',
        'title': 'S3 multipart',
        'labels': ['L_bug'],
      });
    });

    test('edit draft: updateProjectV2DraftIssue with the draft id', () async {
      await loaded();
      await repo.updateItem('nestofar', 'PVTI_d', const TaskPatch(body: 'More', labels: ['bug']));
      await repo.worker.drain();
      expect(gh.last('UpdateDraft').vars, {'id': 'DI_PVTI_d', 'body': 'More'});
    });

    test('convert: convertProjectV2DraftIssueItemToIssue with the repository id', () async {
      await loaded();
      final r = await repo.convertDraft('nestofar', 'PVTI_d');
      expect(gh.last('ConvertDraft').vars, {'item': 'PVTI_d', 'repo': 'R_1'});
      expect(r.valueOrNull!.number, 81);
      expect(r.valueOrNull!.kind, BoardItemKind.issue);
    });

    test('an unknown label fails without retrying', () async {
      await loaded();
      await repo.updateItem('nestofar', 'PVTI_58', const TaskPatch(labels: ['nope']));
      await repo.worker.drain();
      expect(gh.mutations, isEmpty);
      final card = (await repo.watchBoard('nestofar').first).item('PVTI_58')!;
      expect(card.syncState, SyncState.failed);
      expect(card.syncError, "Edit didn't sync to GitHub");
      expect(store.ops.values.single.lastError, 'Label "nope" does not exist in alfinjiji/nestofar');
    });
  });

  group('outbox', () {
    test('a move shows at once, is queued offline, and is sent once when back', () async {
      await loaded();
      gh.offline = true;
      await repo.moveItem('nestofar', 'PVTI_58', 'o3');
      await repo.worker.drain();
      var card = (await repo.watchBoard('nestofar').first).item('PVTI_58')!;
      expect(card.statusOptionId, 'o3'); // optimistic
      expect(card.syncState, SyncState.syncing);
      expect(store.ops.values.single.lastErrorKind, OutboxErrorKind.offline);

      gh.offline = false;
      gh.replies['Board'] = (_) => boardPage(items: [issueItem('PVTI_58', 58, 'S3 uploads', 'o3')]);
      await repo.refresh('nestofar'); // a poll that works sends what was queued
      await repo.worker.drain();
      expect(gh.mutations, ['MoveItem']);
      expect(store.ops, isEmpty);
      card = (await repo.watchBoard('nestofar').first).item('PVTI_58')!;
      expect(card.syncState, SyncState.synced);
      await repo.refresh('nestofar');
      await repo.worker.drain();
      expect(gh.mutations, ['MoveItem']); // no duplicate
    });

    test('an issue created offline is created once, with later moves of it re-targeted', () async {
      await loaded();
      gh.offline = true;
      final r = await repo.createIssue(
        'nestofar',
        const NewTask(title: 'Offline task', statusOptionId: 'o1'),
      );
      final local = r.valueOrNull!;
      expect(local.isLocal, isTrue);
      expect(local.number, isNull);
      await repo.moveItem('nestofar', local.id, 'o2');
      var board = await repo.watchBoard('nestofar').first;
      expect(board.items.last.title, 'Offline task');
      expect(board.items.last.statusOptionId, 'o2');

      gh.offline = false;
      await repo.retrySync('nestofar', local.id);
      await repo.worker.drain();
      expect(gh.mutations, ['CreateIssue', 'AddItem', 'MoveItem', 'MoveItem']);
      expect(gh.calls.where((c) => c.op == 'MoveItem').last.vars['item'], 'PVTI_80');
      board = await repo.watchBoard('nestofar').first;
      final real = board.items.where((i) => i.title == 'Offline task').single;
      expect(real.id, 'PVTI_80');
      expect(real.statusOptionId, 'o2');
    });

    test('a lost reply after createIssue resumes at addProjectV2ItemById (no second issue)', () async {
      await loaded();
      var adds = 0;
      gh.replies['AddItem'] = (_) => adds++ == 0
          ? {
              'errors': [
                {'message': 'Something went wrong'},
              ],
            }
          : FakeGitHub._data('addProjectV2ItemById', 'item', 'PVTI_80');
      await repo.createIssue('nestofar', const NewTask(title: 'Once', statusOptionId: 'o1'));
      expect(store.ops.values.single.payload['issueId'], 'I_80');
      await repo.retrySync('nestofar', store.ops.values.single.itemId);
      await repo.worker.drain();
      expect(gh.mutations, ['CreateIssue', 'AddItem', 'AddItem', 'MoveItem']);
    });

    test('a repo without the app labels gets them; unknown optional labels are dropped', () async {
      await loaded();
      final r = await repo.createIssue(
        'nestofar',
        const NewTask(
          title: 'Spec',
          statusOptionId: 'o1',
          labels: ['spec:approved'],
          optionalLabels: ['backend', 'made-up'],
        ),
      );
      expect(r.valueOrNull!.number, 80);
      expect(gh.rest.single.path, '/repos/alfinjiji/nestofar/labels');
      expect(gh.rest.single.body, contains('"spec:approved"'));
      expect(gh.last('CreateIssue').vars['labels'], ['L_new_spec:approved', 'L_be']);
    });

    test('assigning on a repo without the agent label creates it', () async {
      await loaded();
      await repo.updateItem('nestofar', 'PVTI_58', const TaskPatch(labels: ['agent:dev']));
      await repo.worker.drain();
      expect(gh.rest.single.path, '/repos/alfinjiji/nestofar/labels');
      expect(gh.rest.single.body, contains('"agent:dev"'));
      expect(gh.last('UpdateIssue').vars['labels'], ['L_new_agent:dev']);
      expect(store.ops, isEmpty);
    });

    test('a refused issue says why and leaves nothing queued', () async {
      await loaded();
      gh.restReply = (_) => (status: 403, body: {'message': 'Resource not accessible'});
      final r = await repo.createIssue(
        'nestofar',
        const NewTask(title: 'No', statusOptionId: 'o1', labels: ['spec:approved']),
      );
      expect(r.errorOrNull!.message, contains('Resource not accessible'));
      expect(store.ops, isEmpty);
      final board = await repo.watchBoard('nestofar').first;
      expect(board.items.where((i) => i.title == 'No'), isEmpty);
    });

    test('optional labels survive the queue while offline', () async {
      await loaded();
      gh.offline = true;
      final r = await repo.createIssue(
        'nestofar',
        const NewTask(title: 'Later', statusOptionId: 'o1', optionalLabels: ['backend']),
      );
      expect(r.valueOrNull!.number, isNull);
      gh.offline = false;
      await repo.retrySync('nestofar', r.valueOrNull!.id);
      await repo.worker.drain();
      expect(gh.last('CreateIssue').vars['labels'], ['L_be']);
    });

    test('queued ops survive a restart (drift store)', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dbStore = DbOutboxStore(db);
      await repo.dispose();
      store = MemoryOutboxStore();
      repo = GitHubBoardRepoImpl(
        client: GitHubClient(http: gh.client, token: () async => 't'),
        cache: MemoryApiCache(),
        projects: (_) async => project,
        outbox: dbStore,
        backoff: const Backoff(base: Duration(hours: 1)),
      );
      await loaded();
      gh.offline = true;
      await repo.moveItem('nestofar', 'PVTI_58', 'o3');
      await repo.worker.drain();
      await repo.dispose();
      expect((await dbStore.all()).single.payload['statusOptionId'], 'o3');

      gh.offline = false;
      repo = GitHubBoardRepoImpl(
        client: GitHubClient(http: gh.client, token: () async => 't'),
        cache: MemoryApiCache(),
        projects: (_) async => project,
        outbox: dbStore,
      );
      final board = await loaded();
      expect(board.item('PVTI_58')!.statusOptionId, 'o3');
      await repo.worker.drain();
      expect(gh.mutations, ['MoveItem']);
      expect(await dbStore.all(), isEmpty);
    });
  });

  group('conflicts and change events', () {
    test('GitHub wins when its copy is newer: the edit is dropped and a toast says what changed', () async {
      await loaded();
      final conflicts = <SyncConflict>[];
      repo.conflicts().listen(conflicts.add);
      gh.offline = true;
      await repo.updateItem('nestofar', 'PVTI_58', const TaskPatch(title: 'Mine'));
      await repo.worker.drain();

      gh.offline = false;
      gh.replies['Board'] = (_) => boardPage(
        items: [
          {...issueItem('PVTI_58', 58, 'Theirs', 'o1'), 'updatedAt': '2026-11-29T12:00:00Z'},
        ],
      );
      await repo.refresh('nestofar');
      await repo.worker.drain();
      await pumpEventQueue();
      expect(gh.mutations, isEmpty);
      expect(store.ops, isEmpty);
      expect(conflicts.single.message, '#58 changed on GitHub (title); your edit was discarded.');
      expect((await repo.watchBoard('nestofar').first).item('PVTI_58')!.title, 'Theirs');
    });

    test('our own confirmed write is not a conflict for a still-queued change of the card', () async {
      await loaded();
      final conflicts = <SyncConflict>[];
      repo.conflicts().listen(conflicts.add);
      // Both queued offline, based on the 11-28 copy.
      gh.offline = true;
      await repo.moveItem('nestofar', 'PVTI_58', 'o2');
      await repo.updateItem('nestofar', 'PVTI_58', const TaskPatch(title: 'Mine'));
      await repo.worker.drain();
      // Back online: the move goes through, the edit hits a server error and waits.
      gh.offline = false;
      final updateIssue = gh.replies['UpdateIssue']!;
      gh.replies.remove('UpdateIssue');
      await repo.retrySync('nestofar', 'PVTI_58');
      await repo.worker.drain();
      expect(gh.mutations, ['MoveItem', 'UpdateIssue']);
      // The next poll shows our move (newer than the edit's original base).
      gh.replies['Board'] = (_) => boardPage(
        items: [
          {...issueItem('PVTI_58', 58, 'S3 uploads', 'o2'), 'updatedAt': '2026-11-29T10:00:00Z'},
        ],
      );
      await repo.refresh('nestofar');
      await pumpEventQueue();
      expect(conflicts, isEmpty);
      expect(store.ops.values.single.type, OutboxOpType.editItem);
      gh.replies['UpdateIssue'] = updateIssue;
      await repo.retrySync('nestofar', 'PVTI_58');
      expect(gh.mutations, ['MoveItem', 'UpdateIssue', 'UpdateIssue']);
      expect(store.ops, isEmpty);
    });

    test('poll diffs become change events; our own writes do not', () async {
      await loaded();
      final changes = <BoardChange>[];
      repo.changes().listen(changes.add);
      await repo.moveItem('nestofar', 'PVTI_58', 'o2');
      await repo.worker.drain();
      gh.replies['Board'] = (_) => boardPage(
        items: [
          {...issueItem('PVTI_58', 58, 'S3 uploads', 'o2'), 'updatedAt': '2026-11-29T10:00:00Z'},
          {...issueItem('PVTI_90', 90, 'From a teammate', 'o1')},
        ],
      );
      await repo.refresh('nestofar');
      await pumpEventQueue();
      expect(changes.map((c) => '${c.kind.name}:${c.item.number ?? c.item.id}'), [
        'added:90',
        'removed:PVTI_d',
      ]);
    });
  });

  test('BoardWriter refuses a project without a board', () async {
    final w = BoardWriter(GitHubClient(http: gh.client, token: () async => 't'));
    final op = OutboxOp(
      id: '1',
      type: OutboxOpType.moveItem,
      payload: const {'projectId': 'x', 'itemId': 'i'},
      createdAt: DateTime(2026),
      nextTryAt: DateTime(2026),
    );
    final r = await w.send(
      op,
      const SendContext(
        project: Project(id: 'x', name: 'x'),
      ),
      (_) async {},
    );
    expect(r.errorOrNull, isA<NotFoundFailure>());
  });
}
