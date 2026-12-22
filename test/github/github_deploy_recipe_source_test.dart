import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workpulse/core/github/github_client.dart';
import 'package:workpulse/features/deployments/data/github_deploy_recipe_source.dart';
import 'package:workpulse_core/workpulse_core.dart';

const _main = '''
version: 2
command: ./scripts/deploy.sh "\$DEPLOY_ENV"
environments: [prod]
env: [SSH_HOST, SSH_USER, SSH_PRIVATE_KEY, SSH_PORT]
''';

const _stale = '''
version: 2
command: ./scripts/deploy.sh "\$DEPLOY_ENV"
environments: [staging, prod]
env: [APP_KEY, DB_PASSWORD]
''';

void main() {
  const project = Project(
    id: 'nestofar-be',
    name: 'nestofar-be',
    repo: RepoRef('alfinjiji', 'nestofar-be'),
    localPath: '~/projects/nestofar/nestofar-be',
  );
  final requests = <String>[];
  late int status;
  late String body;

  GitHubDeployRecipeSource source({String? local = _stale}) => GitHubDeployRecipeSource(
    client: GitHubClient(
      http: MockClient((req) async {
        requests.add(req.url.path);
        return http.Response(body, status);
      }),
      token: () async => 'tok',
    ),
    fallback: FakeDeployRecipeSource({'nestofar-be': ?local}),
  );

  setUp(() {
    requests.clear();
    status = 200;
    body = jsonEncode({'type': 'file', 'encoding': 'base64', 'content': base64.encode(utf8.encode(_main))});
  });

  test("reads the default branch's recipe, not the local checkout", () async {
    final r = (await source().load(project)).valueOrNull!;
    expect(requests, ['/repos/alfinjiji/nestofar-be/contents/.workpulse/deploy.yml']);
    expect(r.env, ['SSH_HOST', 'SSH_USER', 'SSH_PRIVATE_KEY', 'SSH_PORT']);
    expect(r.environments, [VaultEnv.prod]);
    expect(r.origin, 'alfinjiji/nestofar-be on GitHub (default branch)');
  });

  test('no recipe on GitHub: the local clone, labelled', () async {
    status = 404;
    body = jsonEncode({'message': 'Not Found'});
    final r = (await source().load(project)).valueOrNull!;
    expect(r.env, ['APP_KEY', 'DB_PASSWORD']);
    expect(r.origin, contains('local clone; not on the default branch'));
    expect((await source(local: null).load(project)).valueOrNull, isNull);
  });

  test('GitHub unreachable: falls back to the local clone', () async {
    status = 500;
    body = '{}';
    final r = (await source().load(project)).valueOrNull!;
    expect(
      r.origin,
      startsWith('~/projects/nestofar/nestofar-be/.workpulse/deploy.yml (local clone; GitHub'),
    );
  });

  test("a broken recipe on GitHub is an error naming the repo's file", () async {
    body = jsonEncode({'encoding': 'base64', 'content': base64.encode(utf8.encode('version: 9\n'))});
    final f = (await source().load(project)).errorOrNull!;
    expect(f.message, startsWith('alfinjiji/nestofar-be: .workpulse/deploy.yml'));
  });

  test('a project without a repo reads only the local clone', () async {
    const local = Project(id: 'nestofar-be', name: 'x', localPath: '~/x');
    final r = (await source().load(local)).valueOrNull!;
    expect(requests, isEmpty);
    expect(r.origin, '~/x/.workpulse/deploy.yml (local clone)');
  });
}
