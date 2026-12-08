import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Routes requests by path (and GraphQL query keyword) to canned responses.
MockClient mockGitHub(Map<String, List<http.Response> Function()> routes, {List<http.Request>? log}) {
  final queues = <String, List<http.Response>>{};
  return MockClient((req) async {
    log?.add(req);
    var key = req.url.path;
    if (key == '/graphql') {
      final q = (jsonDecode(req.body) as Map)['query'] as String;
      key = routes.keys.firstWhere(
        (k) => k.startsWith('graphql:') && q.contains(k.substring(8)),
        orElse: () => key,
      );
    }
    final queue = queues.putIfAbsent(key, () => routes[key]?.call() ?? []);
    if (queue.isEmpty) return http.Response('{"message":"no route for $key"}', 500);
    return queue.length == 1 ? queue.first : queue.removeAt(0);
  });
}

http.Response json(Object body, {int status = 200, Map<String, String> headers = const {}}) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json', ...headers});

Map<String, Object?> boardPage({
  required List<Map<String, Object?>> items,
  bool hasNext = false,
  String? cursor,
}) => {
  'data': {
    'rateLimit': {'remaining': 4800, 'resetAt': '2026-11-29T12:00:00Z'},
    'node': {
      'id': 'PVT_1',
      'title': 'Roadmap',
      'url': 'https://github.com/orgs/acme/projects/3',
      'field': {
        'id': 'F1',
        'options': [
          {'id': 'o1', 'name': 'Todo', 'color': 'GRAY'},
          {'id': 'o2', 'name': 'In progress', 'color': 'BLUE'},
          {'id': 'o3', 'name': 'Done', 'color': 'GREEN'},
        ],
      },
      'items': {
        'pageInfo': {'hasNextPage': hasNext, 'endCursor': cursor},
        'nodes': items,
      },
    },
  },
};

Map<String, Object?> issueItem(
  String id,
  int number,
  String title,
  String? option, {
  List<String> labels = const [],
  Map<String, Object?>? pr,
}) => {
  'id': id,
  'fullDatabaseId': '${9000 + number}',
  'updatedAt': '2026-11-28T10:00:00Z',
  'fieldValueByName': option == null ? null : {'optionId': option},
  'content': {
    '__typename': 'Issue',
    'id': 'I_$number',
    'number': number,
    'title': title,
    'body': 'b',
    'assignees': {
      'nodes': [
        {'login': 'alfinjiji'},
      ],
    },
    'labels': {
      'nodes': [
        for (final l in labels) {'name': l, 'color': l == 'bug' ? 'd73a4a' : '1d76db'},
      ],
    },
    'closedByPullRequestsReferences': {
      'nodes': [?pr],
    },
  },
};

Map<String, Object?> draftItem(String id, String title, String option) => {
  'id': id,
  'updatedAt': '2026-11-28T10:00:00Z',
  'fieldValueByName': {'optionId': option},
  'content': {
    '__typename': 'DraftIssue',
    'id': 'DI_$id',
    'title': title,
    'body': '',
    'assignees': {'nodes': <Object>[]},
  },
};

Map<String, Object?> pullNode(
  int number,
  String repo, {
  String state = 'OPEN',
  bool draft = false,
  String? review,
  String? rollup,
  List<Map<String, Object?>> contexts = const [],
}) => {
  'id': 'PR_$number',
  'number': number,
  'title': 'PR $number',
  'isDraft': draft,
  'state': state,
  'updatedAt': '2026-11-28T10:00:00Z',
  'additions': 10,
  'deletions': 2,
  'reviewDecision': review,
  'headRefName': 'feat/$number',
  'baseRefName': 'main',
  'author': {'login': 'alfinjiji'},
  'repository': {
    'name': repo.split('/')[1],
    'owner': {'login': repo.split('/')[0]},
  },
  'closingIssuesReferences': {
    'nodes': [
      {'number': number - 10},
    ],
  },
  'commits': {
    'nodes': [
      {
        'commit': {
          'statusCheckRollup': rollup == null
              ? null
              : {
                  'state': rollup,
                  'contexts': {'nodes': contexts},
                },
        },
      },
    ],
  },
};
