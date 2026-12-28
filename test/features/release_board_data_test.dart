import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pointycastle/asn1.dart';
import 'package:workpulse/core/github/api_cache.dart';
import 'package:workpulse/core/github/github_client.dart';
import 'package:workpulse/features/deployments/data/github_release_board_source.dart';
import 'package:workpulse/features/deployments/data/github_repo_preparer.dart';
import 'package:workpulse/features/deployments/data/http_publish_status_source.dart';
import 'package:workpulse/features/deployments/data/store_jwt.dart';
import 'package:workpulse_core/workpulse_core.dart';

const _play = PublishTarget(kind: PublishKind.play, package: 'com.example.app', secret: 'PLAY_JSON');
const _ios = PublishTarget(kind: PublishKind.appstore, bundleId: 'com.example.app', secret: 'ASC_KEY');

/// A GitHub API answering [routes] (path with query → JSON), 404 otherwise;
/// every request is recorded.
GitHubClient fakeGitHub(
  Map<String, Object?> routes,
  List<http.Request> seen, {
  Set<String> denied = const {},
}) => GitHubClient(
  http: MockClient((req) async {
    seen.add(req);
    final key = '${req.method} ${req.url.path}${req.url.hasQuery ? '?${req.url.query}' : ''}';
    if (denied.any(key.startsWith)) return http.Response('{"message":"denied"}', 403);
    for (final MapEntry(key: k, value: v) in routes.entries) {
      if (k == key ||
          (!k.contains(' ') && k == '${req.url.path}${req.url.hasQuery ? '?${req.url.query}' : ''}')) {
        return http.Response(jsonEncode(v), 200, headers: {'content-type': 'application/json'});
      }
    }
    if (req.method != 'GET') {
      return http.Response('{}', 201, headers: {'content-type': 'application/json'});
    }
    return http.Response('{"message":"Not Found"}', 404);
  }),
  token: () async => 'tok',
);

String b64(String s) => base64.encode(utf8.encode(s));

/// Verifies [jwt] with openssl against the public half of [keyPem].
Future<bool> opensslVerifies(String jwt, String keyPem, Directory dir, {required bool ec}) async {
  final [h, p, s] = jwt.split('.');
  final sig = base64Url.decode(base64Url.normalize(s));
  File('${dir.path}/key.pem').writeAsStringSync(keyPem);
  File('${dir.path}/data').writeAsStringSync('$h.$p');
  final Uint8List der;
  if (ec) {
    expect(sig.length, 64, reason: 'ES256 is raw r||s');
    BigInt big(List<int> b) => b.fold(BigInt.zero, (v, x) => (v << 8) | BigInt.from(x));
    der =
        (ASN1Sequence()
              ..add(ASN1Integer(big(sig.sublist(0, 32))))
              ..add(ASN1Integer(big(sig.sublist(32)))))
            .encode();
  } else {
    der = sig;
  }
  File('${dir.path}/sig').writeAsBytesSync(der);
  final pub = await Process.run('openssl', [
    'pkey',
    '-in',
    '${dir.path}/key.pem',
    '-pubout',
    '-out',
    '${dir.path}/pub.pem',
  ]);
  expect(pub.exitCode, 0, reason: '${pub.stderr}');
  final r = await Process.run('openssl', [
    'dgst',
    '-sha256',
    '-verify',
    '${dir.path}/pub.pem',
    '-signature',
    '${dir.path}/sig',
    '${dir.path}/data',
  ]);
  return r.exitCode == 0;
}

void main() {
  group('store status', () {
    test('Play: completed, staged rollout, halted, nothing yet', () {
      expect(
        playTrackStatus(_play, {
          'releases': [
            {
              'status': 'completed',
              'versionCodes': ['41'],
              'name': '2.3.0',
            },
          ],
        }),
        isA<PublishStatus>()
            .having((s) => s.state, 'state', PublishState.ok)
            .having((s) => s.version, 'version', '2.3.0'),
      );
      final rolling = playTrackStatus(_play, {
        'releases': [
          {
            'status': 'completed',
            'versionCodes': ['41'],
          },
          {
            'status': 'inProgress',
            'versionCodes': ['42'],
            'userFraction': 0.2,
          },
        ],
      });
      expect(rolling.state, PublishState.rollingOut);
      expect(rolling.version, '42');
      expect(rolling.detail, '20% rollout');
      expect(
        playTrackStatus(_play, {
          'releases': [
            {
              'status': 'halted',
              'versionCodes': ['42'],
            },
          ],
        }).state,
        PublishState.failed,
      );
      expect(playTrackStatus(_play, const <String, Object?>{}).state, PublishState.missing);
    });

    test('App Store: on sale, in review, rejected, none', () {
      Map<String, Object?> v(String state) => {
        'data': [
          {
            'attributes': {'versionString': '2.3.0', 'appStoreState': state},
          },
        ],
      };
      expect(appStoreVersionStatus(_ios, v('READY_FOR_SALE'), null).state, PublishState.ok);
      expect(appStoreVersionStatus(_ios, v('READY_FOR_SALE'), null).version, '2.3.0');
      expect(appStoreVersionStatus(_ios, v('WAITING_FOR_REVIEW'), null).state, PublishState.inReview);
      expect(appStoreVersionStatus(_ios, v('REJECTED'), null).state, PublishState.failed);
      expect(appStoreVersionStatus(_ios, const {'data': <Object?>[]}, null).state, PublishState.missing);
    });
  });

  group('store JWTs', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('wp-jwt'));
    tearDown(() => dir.deleteSync(recursive: true));

    Future<String> key(List<String> args) async {
      final r = await Process.run('openssl', [...args, '-out', '${dir.path}/gen.pem']);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      return File('${dir.path}/gen.pem').readAsStringSync();
    }

    test('RS256 (Google service account) verifies', () async {
      final pem = await key(['genpkey', '-algorithm', 'RSA', '-pkeyopt', 'rsa_keygen_bits:2048']);
      final jwt = rs256Jwt({'iss': 'sa@example.iam', 'aud': 'https://oauth2.googleapis.com/token'}, pem);
      final header = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(jwt.split('.').first))));
      expect(header, {'alg': 'RS256', 'typ': 'JWT'});
      expect(await opensslVerifies(jwt, pem, dir, ec: false), isTrue);
    });

    test('ES256 (App Store Connect) verifies, with the key id', () async {
      final pem = await key(['genpkey', '-algorithm', 'EC', '-pkeyopt', 'ec_paramgen_curve:P-256']);
      final jwt = es256Jwt({'iss': 'issuer', 'aud': 'appstoreconnect-v1'}, pem, keyId: 'ABC123');
      final header = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(jwt.split('.').first))));
      expect(header, containsPair('kid', 'ABC123'));
      expect(header, containsPair('alg', 'ES256'));
      expect(await opensslVerifies(jwt, pem, dir, ec: true), isTrue);
    });
  });

  group('GitHubReleaseBoardSource', () {
    const project = Project(id: 'shop', name: 'Shop', repo: RepoRef('acme', 'shop'));
    const recipe = '''
version: 2
checks:
  - name: Test
    run: make test
command: make deploy
environments: [staging, prod]
publish:
  - kind: github-release
''';

    test('reads checks, newest deployment per environment, release, tags and the recipe', () async {
      final seen = <http.Request>[];
      final gh = fakeGitHub({
        '/repos/acme/shop': {'default_branch': 'main', 'private': true},
        '/repos/acme/shop/branches/main': {
          'commit': {'sha': 'c3'},
        },
        '/repos/acme/shop/commits/c3/check-runs?per_page=50': {
          'check_runs': [
            {'name': 'test', 'status': 'completed', 'conclusion': 'success'},
          ],
        },
        '/repos/acme/shop/commits/c3/status': {'statuses': <Object?>[]},
        '/repos/acme/shop/deployments?per_page=30': [
          {
            'id': 3,
            'sha': 'c3',
            'ref': 'main',
            'environment': 'staging',
            'created_at': '2026-12-01T10:00:00Z',
            'payload': {'source': 'workpulse-host'},
          },
          {
            'id': 2,
            'sha': 'c1',
            'ref': 'v1.0.0',
            'environment': 'prod',
            'created_at': '2026-11-20T10:00:00Z',
          },
          {
            'id': 1,
            'sha': 'c0',
            'ref': 'main',
            'environment': 'staging',
            'created_at': '2026-11-01T10:00:00Z',
          },
        ],
        '/repos/acme/shop/deployments/3/statuses?per_page=1': [
          {'state': 'success', 'created_at': '2026-12-01T10:05:00Z'},
        ],
        '/repos/acme/shop/deployments/2/statuses?per_page=1': [
          {'state': 'success', 'created_at': '2026-11-20T10:05:00Z'},
        ],
        '/repos/acme/shop/releases?per_page=5': [
          {'tag_name': 'v1.1.0-rc', 'draft': true, 'published_at': null},
          {
            'tag_name': 'v1.1.0',
            'name': 'v1.1.0',
            'draft': false,
            'prerelease': false,
            'published_at': '2026-11-30T10:00:00Z',
            'html_url': 'https://github.com/acme/shop/releases/tag/v1.1.0',
          },
        ],
        '/repos/acme/shop/tags?per_page=50': [
          {
            'name': 'v1.1.0',
            'commit': {'sha': 'c3'},
          },
          {
            'name': 'v1.0.0',
            'commit': {'sha': 'c1'},
          },
        ],
        '/repos/acme/shop/contents/.workpulse/deploy.yml?ref=main': {
          'content': b64(recipe),
          'encoding': 'base64',
        },
      }, seen);
      final source = GitHubReleaseBoardSource(
        client: gh,
        cache: MemoryApiCache(),
        publish: _NoPublish(),
        clock: () => DateTime.utc(2026, 12, 2),
      );
      final s = (await source.load(project)).valueOrNull!;
      expect(s.headSha, 'c3');
      expect(s.checks.state, CiState.passed);
      expect(s.deployments.map((d) => d.environment), ['staging', 'prod']);
      expect(s.release?.tag, 'v1.1.0', reason: 'drafts skipped');
      expect(s.tagsBySha, {'c3': 'v1.1.0', 'c1': 'v1.0.0'});
      expect(s.recipe?.checks.single.name, 'Test');
      expect(s.isSetUp, isTrue);
      expect(seen.every((r) => r.method == 'GET'), isTrue, reason: 'the board only reads');
      expect(
        seen.where((r) => r.url.path.contains('/deployments/1/')),
        isEmpty,
        reason: 'older ones skipped',
      );
    });

    test('a repo without a recipe is not set up; an unknown repo fails', () async {
      final gh = fakeGitHub({
        '/repos/acme/shop': {'default_branch': 'main'},
      }, []);
      final source = GitHubReleaseBoardSource(client: gh, cache: MemoryApiCache(), publish: _NoPublish());
      final s = (await source.load(project)).valueOrNull!;
      expect(s.isSetUp, isFalse);
      expect(s.recipeError, isNull);
      final missing = await source.load(const Project(id: 'x', name: 'x', repo: RepoRef('acme', 'gone')));
      expect(missing.errorOrNull, isA<NotFoundFailure>());
    });
  });

  test('prod drift: commits main is ahead of the last good prod deploy (compare by full SHA)', () async {
    const project = Project(id: 'shop', name: 'Shop', repo: RepoRef('acme', 'shop'));
    final head = 'a' * 40, prod = 'b' * 40;
    final seen = <http.Request>[];
    Map<String, Object?> routes({required String deployedSha}) => {
      '/repos/acme/shop': {'default_branch': 'main'},
      '/repos/acme/shop/branches/main': {
        'commit': {'sha': head},
      },
      '/repos/acme/shop/deployments?per_page=30': [
        {
          'id': 5,
          'sha': deployedSha,
          'ref': deployedSha,
          'environment': 'production',
          'creator': {'login': 'me'},
          'created_at': '2026-12-20T10:00:00Z',
          'updated_at': '2026-12-20T10:05:00Z',
        },
      ],
      '/repos/acme/shop/deployments/5/statuses?per_page=1': [
        {'state': 'success', 'created_at': '2026-12-20T10:05:00Z'},
      ],
      '/repos/acme/shop/compare/$prod...$head': {'ahead_by': 7, 'status': 'ahead'},
    };
    final source = GitHubReleaseBoardSource(
      client: fakeGitHub(routes(deployedSha: prod), seen),
      cache: MemoryApiCache(),
      publish: _NoPublish(),
    );
    expect((await source.load(project)).valueOrNull!.prodBehindBy, 7);
    expect(seen.where((r) => r.url.path.contains('/compare/')), hasLength(1));

    final same = GitHubReleaseBoardSource(
      client: fakeGitHub(routes(deployedSha: head), seen..clear()),
      cache: MemoryApiCache(),
      publish: _NoPublish(),
    );
    expect((await same.load(project)).valueOrNull!.prodBehindBy, 0);
    expect(seen.where((r) => r.url.path.contains('/compare/')), isEmpty, reason: 'nothing to compare');

    // A deployment whose sha isn't a full SHA never reaches the URL.
    final odd = GitHubReleaseBoardSource(
      client: fakeGitHub(routes(deployedSha: '../x'), seen..clear()),
      cache: MemoryApiCache(),
      publish: _NoPublish(),
    );
    expect((await odd.load(project)).valueOrNull!.prodBehindBy, isNull);
    expect(seen.where((r) => r.url.path.contains('/compare/')), isEmpty);
  });

  test('jobs GitHub refused to start (billing) read as Not run, not Failed', () async {
    const project = Project(id: 'shop', name: 'Shop', repo: RepoRef('acme', 'shop'));
    Map<String, Object?> job(int id, String conclusion, {int seconds = 7, int annotations = 1}) => {
      'id': id,
      'name': 'job $id',
      'status': 'completed',
      'conclusion': conclusion,
      'started_at': '2026-12-22T14:17:07Z',
      'completed_at': DateTime.utc(2026, 12, 22, 14, 17, 7 + seconds).toIso8601String(),
      'output': {'annotations_count': annotations},
    };
    const refused =
        'The job was not started because recent account payments have failed or your spending limit needs to be increased.';
    final seen = <http.Request>[];
    final gh = fakeGitHub({
      '/repos/acme/shop': {'default_branch': 'main'},
      '/repos/acme/shop/branches/main': {
        'commit': {'sha': 'c3'},
      },
      '/repos/acme/shop/commits/c3/check-runs?per_page=50': {
        'check_runs': [job(1, 'failure'), job(2, 'failure'), job(3, 'success', seconds: 600)],
      },
      '/repos/acme/shop/commits/c3/status': {'statuses': <Object?>[]},
      '/repos/acme/shop/check-runs/1/annotations': [
        {'annotation_level': 'failure', 'message': refused},
      ],
      '/repos/acme/shop/check-runs/2/annotations': [
        {'annotation_level': 'failure', 'message': refused},
      ],
    }, seen);
    final source = GitHubReleaseBoardSource(client: gh, cache: MemoryApiCache(), publish: _NoPublish());
    final checks = (await source.load(project)).valueOrNull!.checks;
    expect(checks.notRun, isTrue);
    expect(checks.state, CiState.none);
    expect(
      seen.where((r) => r.url.path.endsWith('/annotations')),
      hasLength(2),
      reason: 'only failed jobs are read',
    );
  });

  group('GitHubRepoPreparer', () {
    const project = Project(id: 'shop', name: 'Shop', repo: RepoRef('acme', 'shop'));

    test('proposes from the repo files', () async {
      final gh = fakeGitHub({
        '/repos/acme/shop': {'default_branch': 'main'},
        '/repos/acme/shop/contents/package.json?ref=main': {
          'content': b64(
            jsonEncode({
              'name': 'shop',
              'scripts': {'lint': 'eslint .', 'test': 'vitest', 'deploy': './deploy.sh'},
            }),
          ),
          'encoding': 'base64',
        },
      }, []);
      final p = (await GitHubRepoPreparer(client: gh).propose(project)).valueOrNull!;
      expect(p.detected, contains('package.json'));
      expect(p.recipe.checks.map((c) => c.name), containsAll(['Lint', 'Test']));
    });

    test('reads every workflow; an SSH deploy adds scripts/deploy.sh and keeps deploy.yml', () async {
      const wf = r'''
jobs:
  deploy:
    runs-on: ubuntu-latest
    steps:
      - uses: appleboy/ssh-action@v1
        with:
          host: ${{ secrets.SSH_HOST }}
          username: ${{ secrets.SSH_USER }}
          key: ${{ secrets.SSH_PRIVATE_KEY }}
          script: cd ~/shop && make deploy
''';
      final gh = fakeGitHub({
        '/repos/acme/shop': {'default_branch': 'main'},
        '/repos/acme/shop/contents/.github/workflows?ref=main': [
          {'type': 'file', 'path': '.github/workflows/deploy.yml'},
          {'type': 'dir', 'path': '.github/workflows/sub'},
        ],
        '/repos/acme/shop/contents/.github/workflows/deploy.yml?ref=main': {
          'content': b64(wf),
          'encoding': 'base64',
        },
        '/repos/acme/shop/contents/.env.example?ref=main': {
          'content': b64('APP_KEY=\n'),
          'encoding': 'base64',
        },
      }, []);
      final p = (await GitHubRepoPreparer(client: gh).propose(project)).valueOrNull!;
      expect(p.recipe.env, ['SSH_HOST', 'SSH_USER', 'SSH_PRIVATE_KEY']);
      expect(p.writeWorkflow, isFalse);
      expect(p.files.keys, [kDeployScriptPath]);

      final seen = <http.Request>[];
      final writer = fakeGitHub({
        '/repos/acme/shop': {'default_branch': 'main'},
        '/repos/acme/shop/git/ref/heads/main': {
          'object': {'sha': 'base1'},
        },
        'GET /repos/acme/shop/pulls?head=acme:workpulse/prepare-deploy&state=open': <Object?>[],
        'POST /repos/acme/shop/pulls': {'html_url': 'https://github.com/acme/shop/pull/8'},
      }, seen);
      expect((await GitHubRepoPreparer(client: writer).openPullRequest(project, p)).isOk, isTrue);
      final puts = [
        for (final q in seen)
          if (q.method == 'PUT') q.url.path.split('/contents/').last,
      ];
      expect(puts, [kDeployRecipePath, kDeployScriptPath]);
      final pr = jsonDecode(seen.lastWhere((q) => q.url.path.endsWith('/pulls')).body) as Map;
      expect(pr['body'], contains('- Adds: `scripts/deploy.sh`'));
      expect(pr['body'], isNot(contains('could not be added')));
    });

    test('opens one PR; without the workflow scope its text goes in the description', () async {
      final seen = <http.Request>[];
      final gh = fakeGitHub(
        {
          '/repos/acme/shop': {'default_branch': 'main'},
          '/repos/acme/shop/git/ref/heads/main': {
            'object': {'sha': 'base1'},
          },
          'GET /repos/acme/shop/pulls?head=acme:workpulse/prepare-deploy&state=open': <Object?>[],
          'POST /repos/acme/shop/pulls': {'html_url': 'https://github.com/acme/shop/pull/7'},
        },
        seen,
        denied: {'PUT /repos/acme/shop/contents/.github/workflows/deploy.yml'},
      );
      final proposal = proposeRecipe(const RepoRef('acme', 'shop'), const {
        'Makefile': 'test:\n\ttrue\ndeploy:\n\ttrue\n',
      });
      final r = await GitHubRepoPreparer(client: gh).openPullRequest(project, proposal);
      expect(r.valueOrNull, Uri.parse('https://github.com/acme/shop/pull/7'));
      final branch = seen.firstWhere((q) => q.method == 'POST' && q.url.path.endsWith('/git/refs'));
      expect(jsonDecode(branch.body), {'ref': 'refs/heads/$kPrepareBranch', 'sha': 'base1'});
      final put = seen.firstWhere((q) => q.method == 'PUT' && q.url.path.endsWith('deploy.yml'));
      expect(
        utf8.decode(base64.decode((jsonDecode(put.body) as Map)['content'] as String)),
        proposal.recipeYaml,
      );
      final pr = jsonDecode(seen.lastWhere((q) => q.url.path.endsWith('/pulls')).body) as Map;
      expect(pr['head'], kPrepareBranch);
      expect(pr['base'], 'main');
      expect(pr['body'], contains(proposal.workflowYaml.trim().split('\n').first));
    });
  });
}

class _NoPublish implements PublishStatusSource {
  @override
  Future<List<PublishStatus>> statuses(
    Project project,
    List<PublishTarget> targets, {
    ReleaseInfo? release,
  }) async => [for (final t in targets) PublishStatus(target: t, state: PublishState.missing)];
}
