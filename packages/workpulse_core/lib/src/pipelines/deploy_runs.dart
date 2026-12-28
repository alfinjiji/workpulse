import '../models/pipelines.dart';
import '../models/vault.dart';

// What a workflow run on GitHub deployed, as far as its names tell. Pure.
//
// Re-running a deploy run starts a deploy, but without the check gate or the
// typed confirmation, and a run dispatched with a branch name checks out
// that branch as it is today. So a run that may deploy prod is deployed
// again through the Deploy dialog instead.

/// Why a run that deploys prod isn't re-run.
const kNoProdRerun =
    'This run deploys to prod, so a re-run would skip the checks and the confirmation: '
    'use Deploy on the desktop instead';

/// Whether re-running [run] may deploy prod: it is a deploy and nothing
/// reliable says it only goes to staging.
bool rerunMayDeployProd(WorkflowRun run) => _isDeploy(run) && deployEnvOf(run) != VaultEnv.staging;

/// Whether [job] of a run that isn't a deploy itself (CI that calls
/// `deploy.yml`) may have deployed prod: it deploys, and its name doesn't
/// say it was only staging, a preview or the docs. A skipped one never started: re-running the
/// tests before it is an ordinary CI re-run.
bool jobDeployedProd(WorkflowJob job) =>
    job.conclusion != RunConclusion.skipped &&
    _deployWord.hasMatch(job.name) &&
    (_prodWord.hasMatch(job.name) || !_harmlessWord.hasMatch(job.name));

/// The environment [run] deployed to; null when its names don't say. A
/// dispatched run's title comes first (the template's run-name), then the
/// workflow's name and file. Never the ref, nor a commit message.
VaultEnv? deployEnvOf(WorkflowRun run) {
  final names = '${run.name} ${_fileOf(run)}';
  if (_titleOf(run)?.group(1) case final env? when !_prodWord.hasMatch(names)) {
    return _prodWord.hasMatch(env) ? VaultEnv.prod : VaultEnv.staging;
  }
  if (_prodWord.hasMatch(names)) return VaultEnv.prod;
  return _stagingWord.hasMatch(names) ? VaultEnv.staging : null;
}

/// The ref a dispatched [run] says it deployed, or its head commit when
/// that is the branch it ran from. Null when a dispatched run doesn't say:
/// its head commit is only where the workflow file came from.
String? deployedRefOf(WorkflowRun run) {
  if (run.event != 'workflow_dispatch') return run.headSha;
  final ref = _titleOf(run)?.group(2)?.trim();
  if (ref == null || ref.isEmpty) return null;
  return ref == run.headBranch ? run.headSha : ref;
}

/// The template's run-name: `Deploy <environment> (<ref>)`. On a push the
/// title is the commit message, so it doesn't count.
RegExpMatch? _titleOf(WorkflowRun run) =>
    run.event == 'workflow_dispatch' ? _title.firstMatch(run.displayTitle ?? '') : null;

final _title = RegExp(r'^Deploy (prod|production|live|staging|stage|stg) \((.+)\)$', caseSensitive: false);

// Words may be joined by - or _ (`deploy-prod.yml`, `k8s_deploy`).
final _deployWord = RegExp('deploy', caseSensitive: false);
final _stagingWord = RegExp('(?<![a-z])(staging|stage|stg)(?![a-z])', caseSensitive: false);
final _harmlessWord = RegExp('(?<![a-z])(staging|stage|stg|preview|docs)(?![a-z])', caseSensitive: false);
final _prodWord = RegExp('(?<![a-z])(prod|production|live)(?![a-z])', caseSensitive: false);

String _fileOf(WorkflowRun run) => run.path?.split('@').first.split('/').last ?? '';

bool _isDeploy(WorkflowRun run) {
  final names = '${run.name} ${_fileOf(run)}';
  return _deployWord.hasMatch(names) ||
      _prodWord.hasMatch(names) ||
      (run.event == 'workflow_dispatch' && _deployWord.hasMatch(run.displayTitle ?? ''));
}
