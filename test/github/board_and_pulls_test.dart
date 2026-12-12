import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workpulse/core/github/api_cache.dart';
import 'package:workpulse/core/github/github_client.dart';
import 'package:workpulse/core/settings_store.dart';
import 'package:workpulse/features/board/data/github_board_repo.dart';
import 'package:workpulse/features/projects/data/github_project_registry.dart';
import 'package:workpulse/features/pulls/data/github_pull_repo.dart';
import 'package:workpulse_core/workpulse_core.dart';

import 'fixtures.dart';

const project = Project(
  id: 'nestofar',
  name: 'nestofar',
  repo: RepoRef('alfinjiji', 'nestofar'),
  boardId: 'PVT_1',
);

void main() {
  group('boardFromGraphQL', () {
    test('columns from Status options, item kinds, labels, linked PR, No Status', () {
      final data =
          boardPage(
                items: [
                  issueItem(
                    'i1',
                    58,
                    'S3 uploads',
                    'o2',
                    labels: ['backend'],
                    pr: {
                      'number': 71,
                      'state': 'OPEN',
                      'statusCheckRollup': {'state': 'PENDING'},
                    },
                  ),
                  issueItem('i2', 52, 'Wizard', 'o3', pr: {'number': 66, 'state': 'MERGED'}),
                  draftItem('d1', 'Idea', 'o1'),
                  issueItem('i3', 70, 'Untriaged', null),
                ],
              )['data']!
              as Map<String, Object?>;
      final b = boardFromGraphQL(project, data);
      expect(b.title, 'Roadmap');
      expect(b.columns.map((c) => c.name), ['No Status', 'Todo', 'In progress', 'Done']);
      expect(b.columns[2].color, ColumnColor.blue);
      final s3 = b.items.firstWhere((i) => i.number == 58);
      expect(s3.statusOptionId, 'o2');
      expect(s3.labels, ['backend']);
      expect(s3.linkedPr?.status, LinkedPrStatus.checksRunning);
      expect(b.items.firstWhere((i) => i.number == 52).linkedPr?.status, LinkedPrStatus.merged);
      expect(b.items.firstWhere((i) => i.id == 'd1').isDraft, isTrue);
      expect(b.itemsIn('').single.number, 70);
    });

    test('GitHub links of a card and label colours', () {
      final data =
          boardPage(
                items: [
                  issueItem('i1', 58, 'S3 uploads', 'o2', labels: ['backend', 'bug']),
                  draftItem('d1', 'Idea', 'o1'),
                ],
              )['data']!
              as Map<String, Object?>;
      final b = boardFromGraphQL(project, data);
      final s3 = b.items.firstWhere((i) => i.number == 58);
      expect(b.issueUrl(s3).toString(), 'https://github.com/${project.repo!.fullName}/issues/58');
      expect(b.itemUrl(s3).toString(), 'https://github.com/orgs/acme/projects/3?pane=issue&itemId=9058');
      final draft = b.items.firstWhere((i) => i.isDraft);
      expect(b.issueUrl(draft), isNull);
      expect(b.labelColors, {'backend': '1d76db', 'bug': 'd73a4a'});
    });
  });

  group('GitHubBoardRepoImpl', () {
    test('follows pages, caches, and shows the cache when offline', () async {
      final log = <http.Request>[];
      final cache = MemoryApiCache();
      final online = mockGitHub({
        'graphql:ProjectV2': () => [
          json(boardPage(items: [issueItem('i1', 1, 'One', 'o1')], hasNext: true, cursor: 'c1')),
          json(boardPage(items: [issueItem('i2', 2, 'Two', 'o2')])),
        ],
      }, log: log);
      final repo = GitHubBoardRepoImpl(
        client: GitHubClient(http: online, token: () async => 't'),
        cache: cache,
        projects: (_) async => project,
      );
      final board = await repo.watchBoard('nestofar').firstWhere((b) => b.syncedAt != null);
      expect(board.items.map((i) => i.number), [1, 2]);
      expect(log, hasLength(2));
      expect(cache.values.keys, ['board:nestofar']);

      final offline = GitHubBoardRepoImpl(
        client: GitHubClient(
          http: MockClient((_) async => throw const SocketException('offline')),
          token: () async => 't',
        ),
        cache: cache,
        projects: (_) async => project,
      );
      final cached = await offline.watchBoard('nestofar').first;
      expect(cached.items, hasLength(2));
      expect((await offline.refresh('nestofar')).errorOrNull, isA<NetworkFailure>());
    });
  });

  group('pulls', () {
    test('search string', () {
      expect(
        pullsSearch(const [RepoRef('a', 'x'), RepoRef('b', 'y')]),
        'is:pr repo:a/x repo:b/y sort:updated-desc',
      );
    });

    test('maps state, review, checks and drops unknown repos', () {
      final data = {
        'search': {
          'nodes': [
            pullNode(
              71,
              'alfinjiji/nestofar',
              rollup: 'PENDING',
              contexts: [
                {
                  '__typename': 'CheckRun',
                  'name': 'test',
                  'status': 'COMPLETED',
                  'conclusion': 'SUCCESS',
                  'startedAt': '2026-11-28T10:00:00Z',
                  'completedAt': '2026-11-28T10:00:42Z',
                },
                {'__typename': 'CheckRun', 'name': 'build', 'status': 'IN_PROGRESS'},
                {'__typename': 'StatusContext', 'context': 'ci/legacy', 'state': 'FAILURE'},
              ],
            ),
            pullNode(70, 'alfinjiji/nestofar', review: 'CHANGES_REQUESTED', rollup: 'FAILURE'),
            pullNode(72, 'alfinjiji/nestofar', draft: true),
            pullNode(66, 'alfinjiji/nestofar', state: 'MERGED', review: 'APPROVED', rollup: 'SUCCESS'),
            pullNode(9, 'someone/else'),
          ],
        },
      };
      final prs = pullsFromGraphQL(data, (r) => r.fullName == 'alfinjiji/nestofar' ? 'nestofar' : null);
      expect(prs.map((p) => p.number), [71, 70, 72, 66]);
      final p71 = prs.first;
      expect(p71.checks, ChecksState.pending);
      expect(p71.checkRuns.map((c) => c.state), [
        ChecksState.success,
        ChecksState.pending,
        ChecksState.failure,
      ]);
      expect(p71.checkRuns.first.duration, const Duration(seconds: 42));
      expect(p71.linkedIssues, [61]);
      expect(prs[1].reviewDecision, ReviewDecision.changesRequested);
      expect(prs[2].state, PrState.draft);
      expect(prs[3].state, PrState.merged);
    });

    test('watch follows the linked repos', () async {
      final store = MemorySettingsStore();
      final http = mockGitHub({
        'graphql:search': () => [
          json({
            'data': {
              'search': {
                'nodes': [pullNode(5, 'alfinjiji/nestofar')],
              },
            },
          }),
        ],
      });
      final client = GitHubClient(http: http, token: () async => 't');
      final registry = GitHubProjectRegistry(store, client);
      final repo = GitHubPullRepoImpl(client: client, cache: MemoryApiCache(), projects: registry);
      final seen = <List<PullRequest>>[];
      final sub = repo.watch().listen(seen.add);
      await pumpEventQueue();
      expect(seen.last, isEmpty); // nothing linked yet
      await registry.link(const LinkedRepo(owner: 'alfinjiji', name: 'nestofar', boardId: 'PVT_1'));
      await pumpEventQueue();
      expect(seen.last.single.number, 5);
      await sub.cancel();
    });

    group('update branch', () {
      final sent = <Map<String, Object?>>[];
      late Map<String, Object?> reply;

      GitHubPullRepoImpl repo() {
        final client = GitHubClient(
          http: MockClient((req) async {
            sent.add(jsonDecode(req.body) as Map<String, Object?>);
            return json(reply);
          }),
          token: () async => 't',
        );
        return GitHubPullRepoImpl(
          client: client,
          cache: MemoryApiCache(),
          projects: GitHubProjectRegistry(MemorySettingsStore(), client),
        );
      }

      // A fork's PR: its branch is only known by the head commit.
      final pr = PullRequest(
        id: 'PR_1',
        projectId: 'nestofar',
        repo: const RepoRef('alfinjiji', 'nestofar'),
        number: 5,
        title: 't',
        author: 'someone',
        state: PrState.open,
        updatedAt: DateTime(2026),
        baseRef: 'main',
        headRefOid: 'abc123',
      );

      Map<String, Object?> compared(int behindBy) => {
        'data': {
          'repository': {
            'ref': {
              'compare': {'behindBy': behindBy},
            },
          },
        },
      };

      setUp(sent.clear);

      test('behind and up to date, compared by head commit', () async {
        reply = compared(3);
        expect((await repo().branchStatus(pr)).valueOrNull!.behindBy, 3);
        expect(sent.single['variables'], {
          'owner': 'alfinjiji',
          'name': 'nestofar',
          'base': 'refs/heads/main',
          'head': 'abc123',
        });
        reply = compared(0);
        expect((await repo().branchStatus(pr)).valueOrNull!.isBehind, isFalse);
      });

      test('a head GitHub cannot compare is an error', () async {
        reply = {
          'data': {
            'repository': {
              'ref': {'compare': null},
            },
          },
          'errors': [
            {'type': 'NOT_FOUND', 'message': "Could not resolve head ref 'abc123'."},
          ],
        };
        expect((await repo().branchStatus(pr)).errorOrNull, isA<NotFoundFailure>());
      });

      test('update sends the expected head and the method', () async {
        reply = {
          'data': {
            'updatePullRequestBranch': {
              'pullRequest': {'headRefOid': 'def'},
            },
          },
        };
        expect((await repo().updateBranch(pr, BranchUpdateMethod.rebase)).errorOrNull, isNull);
        expect(sent.first['variables'], {'id': 'PR_1', 'head': 'abc123', 'method': 'REBASE'});
      });

      test("GitHub's refusal is passed on", () async {
        reply = {
          'errors': [
            {'message': 'Head sha was not up to date'},
          ],
        };
        final r = await repo().updateBranch(pr, BranchUpdateMethod.merge);
        expect(r.errorOrNull!.message, 'Head sha was not up to date');
      });
    });
  });

  group('GitHubProjectRegistry', () {
    test('link, unlink and persist', () async {
      final store = MemorySettingsStore();
      final client = GitHubClient(http: MockClient((_) async => json({})), token: () async => 't');
      final reg = GitHubProjectRegistry(store, client);
      await reg.link(const LinkedRepo(owner: 'a', name: 'x', boardId: 'B1', boardTitle: 'X board'));
      await reg.link(const LinkedRepo(owner: 'a', name: 'y'));
      final again = GitHubProjectRegistry(store, client);
      expect((await again.watchProjects().first).map((p) => p.boardTitle), ['X board', null]);
      await again.unlink('a/x');
      expect((await again.watchProjects().first).single.id, 'y');
    });

    test('candidates: repos with their boards, plus the user boards', () async {
      final client = GitHubClient(
        http: MockClient(
          (_) async => json({
            'data': {
              'viewer': {
                'login': 'alfinjiji',
                'projectsV2': {
                  'nodes': [
                    {'id': 'U1', 'title': 'Personal', 'number': 1, 'closed': false},
                    {'id': 'U2', 'title': 'Old', 'number': 2, 'closed': true},
                  ],
                },
                'repositories': {
                  'nodes': [
                    {
                      'name': 'nestofar',
                      'owner': {'login': 'alfinjiji'},
                      'projectsV2': {
                        'nodes': [
                          {'id': 'R1', 'title': 'Roadmap', 'number': 10, 'closed': false},
                        ],
                      },
                    },
                  ],
                },
              },
            },
          }),
        ),
        token: () async => 't',
      );
      final (repos, boards) = (await GitHubProjectRegistry(
        MemorySettingsStore(),
        client,
      ).candidates()).valueOrNull!;
      expect(repos.single.fullName, 'alfinjiji/nestofar');
      expect(repos.single.boards.single.title, 'Roadmap');
      expect(boards.map((b) => b.title), ['Personal']); // closed boards hidden
    });
  });
}
