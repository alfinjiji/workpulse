import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  AppResult<DeployDispatch> plan(String? yaml, {VaultEnv env = VaultEnv.prod, String ref = 'main'}) =>
      planDeployDispatch(workflowYaml: yaml, environment: env, ref: ref, defaultBranch: 'main');

  // The shape of a hand-written prod deploy (no environment / ref inputs).
  const handWritten = '''
name: Deploy
on:
  push:
    branches: [main]
  workflow_dispatch:
    inputs:
      diagnose:
        description: Read service status without deploying
        type: boolean
        default: false
jobs:
  build:
    runs-on: ubuntu-latest
    steps: [{run: make build}]
  deploy:
    needs: build
    environment: production
    runs-on: ubuntu-latest
    steps: [{run: make deploy}]
''';

  test('the contract workflow gets environment and ref, from the default branch', () {
    final yaml = renderDeployWorkflow(
      const DeployRecipe(command: 'make deploy', environments: [VaultEnv.staging, VaultEnv.prod]),
    );
    expect(
      plan(yaml, env: VaultEnv.staging, ref: 'release/1.2').valueOrNull,
      const DeployDispatch(workflowRef: 'main', inputs: {'environment': 'staging', 'ref': 'release/1.2'}),
    );
  });

  test('an unreadable workflow falls back to the contract', () {
    final contract = const DeployDispatch(workflowRef: 'main', inputs: {'environment': 'prod', 'ref': 'v2'});
    expect(plan(null, ref: 'v2').valueOrNull, contract);
    expect(plan('on: [push\n  bad', ref: 'v2').valueOrNull, contract);
  });

  test('a workflow without those inputs gets none, and runs from the ref itself', () {
    expect(plan(handWritten).valueOrNull, const DeployDispatch(workflowRef: 'main', inputs: {}));
    expect(
      plan(handWritten, ref: ' v1.4.0 ').valueOrNull,
      const DeployDispatch(workflowRef: 'v1.4.0', inputs: {}),
    );
  });

  test('without an environment input, only the environment its jobs deploy to', () {
    final r = plan(handWritten, env: VaultEnv.staging);
    expect(r.errorOrNull?.message, contains('always deploys to production'));
    expect(r.errorOrNull?.message, contains('Pick prod'));
  });

  test('without a ref input, a commit is refused (GitHub dispatches branches and tags)', () {
    expect(plan(handWritten, ref: 'c39ef92').errorOrNull?.message, contains('Enter a branch or tag'));
  });

  test('an environment choice is matched by name, production for prod', () {
    const yaml = '''
on:
  workflow_dispatch:
    inputs:
      environment: {type: choice, options: [staging, production]}
jobs: {}
''';
    expect(plan(yaml, ref: 'main').valueOrNull?.inputs, {'environment': 'production'});
    const stagingOnly = '''
on:
  workflow_dispatch:
    inputs:
      environment: {type: choice, options: [staging]}
''';
    expect(plan(stagingOnly).errorOrNull?.message, contains('allows staging'));
  });

  test('environment from a job map name; expressions are ignored', () {
    const yaml = '''
on: workflow_dispatch
jobs:
  a: {environment: {name: staging}}
  b: {environment: "\${{ inputs.target }}"}
''';
    expect(plan(yaml, env: VaultEnv.staging).isOk, isTrue);
    expect(plan(yaml).errorOrNull?.message, contains('always deploys to staging'));
  });

  test('a workflow with no environment anywhere deploys as asked', () {
    expect(plan('on: [workflow_dispatch]\njobs: {a: {runs-on: x}}').valueOrNull?.inputs, isEmpty);
  });

  test('no workflow_dispatch trigger is a clear error', () {
    expect(plan('on: {push: {}}\njobs: {}').errorOrNull?.message, contains('no workflow_dispatch trigger'));
  });

  test('a required input without a default is reported', () {
    const yaml = '''
on:
  workflow_dispatch:
    inputs:
      version: {required: true}
      dry_run: {required: true, default: false}
''';
    expect(plan(yaml).errorOrNull?.message, contains('needs version with no default'));
  });
}
