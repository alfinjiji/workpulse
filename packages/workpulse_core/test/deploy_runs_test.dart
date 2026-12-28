import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  WorkflowRun run(String name, {String? title, String event = 'workflow_dispatch', String? path}) =>
      WorkflowRun(
        id: 1,
        name: name,
        runNumber: 1,
        headBranch: 'main',
        headSha: 'a' * 40,
        event: event,
        actor: 'me',
        status: RunStatus.completed,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        htmlUrl: Uri(),
        displayTitle: title,
        path: path,
      );

  test('prod and unclear deploys go through the dialog', () {
    for (final r in [
      run('Deploy', title: 'Deploy prod (main)'),
      run('Deploy', title: 'Deploy production (staging)'),
      run('Deploy'),
      run('Deploy Frontend to Production', event: 'push'),
      run('Deploy staging and prod'),
      run('Production', event: 'push'),
      run('k8s_deploy', event: 'push'),
      run('Ship', path: '.github/workflows/deploy-prod.yml', event: 'push'),
      run('Release', path: '.github/workflows/deploy.yml@refs/heads/main', event: 'push'),
      // A commit message can't make it staging.
      run('Deploy', title: 'Deploy staging (main)', event: 'push'),
      run('Deploy', title: 'Fix the staging banner', event: 'push'),
    ]) {
      expect(rerunMayDeployProd(r), isTrue, reason: '${r.name} / ${r.displayTitle}');
    }
  });

  test('staging deploys and CI re-run as before', () {
    for (final r in [
      run('Deploy', title: 'Deploy staging (prod-fix)'),
      run('Deploy to staging', event: 'push'),
      run('CI', event: 'push'),
      run('CI', title: 'Fix the prod deploy', event: 'push'),
    ]) {
      expect(rerunMayDeployProd(r), isFalse, reason: '${r.name} / ${r.displayTitle}');
    }
  });

  test('the ref comes from the title when the run deployed something else than its own branch', () {
    expect(deployedRefOf(run('Deploy', title: 'Deploy prod (v1.2)')), 'v1.2');
    expect(deployedRefOf(run('Deploy', title: 'Deploy prod (main)')), 'a' * 40);
    expect(deployedRefOf(run('Deploy', title: 'Deploy prod (v1.2)', event: 'push')), 'a' * 40);
    expect(deployedRefOf(run('Deploy')), isNull, reason: 'dispatched, and it does not say');
    expect(deployedRefOf(run('Deploy', title: 'Deploy web (prod)')), isNull, reason: 'web is no environment');
  });

  test('the environment never comes from the ref or a commit message', () {
    expect(deployEnvOf(run('Deploy', title: 'Deploy staging (prod-fix)')), VaultEnv.staging);
    expect(deployEnvOf(run('Deploy', title: 'Deploy live (v1)')), VaultEnv.prod);
    expect(deployEnvOf(run('Deploy', title: 'Deploy prod (main)', event: 'push')), isNull);
  });

  test('a CI job that deployed prod counts, unless it was skipped', () {
    WorkflowJob job(String name, RunConclusion c) =>
        WorkflowJob(id: 1, runId: 1, name: name, status: RunStatus.completed, conclusion: c, htmlUrl: Uri());
    expect(jobDeployedProd(job('deploy / deploy prod', RunConclusion.failure)), isTrue);
    expect(jobDeployedProd(job('deploy / deploy prod', RunConclusion.skipped)), isFalse);
    for (final unclear in ['deploy', 'deployProd', 'deploy docs to production']) {
      expect(jobDeployedProd(job(unclear, RunConclusion.failure)), isTrue, reason: unclear);
    }
    for (final other in ['deploy staging', 'deploy-preview', 'deploy docs']) {
      expect(jobDeployedProd(job(other, RunConclusion.failure)), isFalse, reason: other);
    }
    expect(jobDeployedProd(job('build production bundle', RunConclusion.failure)), isFalse);
  });

  test('path is read from the API', () {
    final r = WorkflowRun.fromJson({
      'id': 1,
      'created_at': '2026-12-01T10:00:00Z',
      'path': '.github/workflows/deploy.yml',
    });
    expect(r.path, '.github/workflows/deploy.yml');
    expect(r.copyWith(status: RunStatus.queued).path, r.path);
  });
}
