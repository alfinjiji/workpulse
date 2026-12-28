import 'package:meta/meta.dart';

import '../models/deploy_board.dart';
import '../models/pipelines.dart';
import '../models/vault.dart';
import 'check_gate.dart';

// Sync prod to the default branch: prod should run the newest commit of the
// default branch, but never "the branch" itself. The head is pinned to its
// full SHA, that SHA must pass a gate, and only then is it deployed from this
// machine (LocalDeployer). Pure: the caller fetches the board snapshot.
//
// The gate (decideCheckGate, shared with the Deploy dialog):
// - GitHub's checks passed (or WorkPulse's own `workpulse/checks` passed) →
//   deploy, without running the checks again.
// - GitHub refused to start the jobs (Actions billing: minutes or spending
//   limit, failed payment), or there is no CI at all → run the recipe's
//   checks on this machine first; the deploy only happens if they all pass.
// - A real failure, or checks still running → blocked. A failing test is
//   never "retried locally" to get around it.
// - GitHub's checks couldn't all be read → blocked: one may have failed.
// - Nothing can verify the commit (no CI and no recipe checks) → blocked.

/// What a Sync prod would do with the default branch's head.
enum ProdSyncVerdict {
  /// No `.workpulse/deploy.yml` on the default branch.
  notSetUp,

  /// The recipe doesn't deploy to prod.
  prodNotInRecipe,

  /// The default branch's head couldn't be read.
  noHead,

  /// Prod already runs the head (successfully deployed).
  upToDate,

  /// The head's checks are still running: wait for them.
  ciRunning,

  /// The head's checks failed: fix them first.
  ciFailed,

  /// Neither GitHub nor the recipe can verify the head.
  cannotVerify,

  /// GitHub's checks passed: deploy the pinned SHA.
  deploy,

  /// GitHub couldn't run the checks: run the recipe's checks on this
  /// machine, then deploy the pinned SHA if they pass.
  verifyLocally;

  bool get canSync => this == deploy || this == verifyLocally;
}

/// The outcome of [decideProdSync].
@immutable
class ProdSyncDecision {
  const ProdSyncDecision({
    required this.verdict,
    required this.branch,
    this.sha,
    this.prodSha,
    this.behindBy,
    this.failing,
    this.checksRefused = false,
    this.checksUnread = false,
    this.checkCount = 0,
  });

  final ProdSyncVerdict verdict;

  /// The default branch, e.g. `main`.
  final String branch;

  /// The full commit SHA that gets deployed (the head, pinned).
  final String? sha;

  /// The commit prod last deployed successfully.
  final String? prodSha;

  /// Commits [sha] is ahead of [prodSha] (null: unknown).
  final int? behindBy;

  /// The failing check, for [ProdSyncVerdict.ciFailed].
  final String? failing;

  /// GitHub refused to start the checks (Actions billing).
  final bool checksRefused;

  /// GitHub's checks couldn't all be read: one may have failed.
  final bool checksUnread;

  /// How many recipe checks run locally for [ProdSyncVerdict.verifyLocally].
  final int checkCount;

  bool get canSync => verdict.canSync;

  /// Whether LocalDeployer should run the recipe's checks before deploying.
  bool get runChecksLocally => verdict == ProdSyncVerdict.verifyLocally;

  String? get shortSha => sha == null ? null : shortOf(sha!);

  static String shortOf(String sha) => sha.length > 7 ? sha.substring(0, 7) : sha;

  /// One sentence on what happens (or why it can't).
  String get summary => switch (verdict) {
    ProdSyncVerdict.notSetUp => 'Not set up: no $_recipe on $branch',
    ProdSyncVerdict.prodNotInRecipe => "$_recipe doesn't deploy to prod",
    ProdSyncVerdict.noHead => "Couldn't read the newest commit of $branch",
    ProdSyncVerdict.upToDate => 'Prod runs the newest commit of $branch',
    ProdSyncVerdict.ciRunning => 'Checks on $branch @ $shortSha are still running',
    ProdSyncVerdict.ciFailed =>
      'Checks failed on $branch @ $shortSha${failing == null ? '' : ' ($failing)'}: fix them first',
    ProdSyncVerdict.cannotVerify when checksUnread =>
      "Couldn't read all of GitHub's checks on $branch @ $shortSha: refresh and try again",
    ProdSyncVerdict.cannotVerify =>
      "Nothing can verify $branch @ $shortSha: GitHub didn't run checks and $_recipe has none",
    ProdSyncVerdict.deploy => 'Checks passed: deploy $branch @ $shortSha to prod',
    ProdSyncVerdict.verifyLocally =>
      checksRefused
          ? "GitHub Actions couldn't run (billing limit): run $checkCount check(s) on this machine, then deploy"
          : 'No CI ran for this commit: run $checkCount check(s) on this machine, then deploy',
  };

  static const _recipe = '.workpulse/deploy.yml';
}

/// The newest *successful* deploy to [env] (a failed attempt doesn't change
/// what runs there).
EnvVersion? lastGoodVersion(List<Deployment> deployments, VaultEnv env, Map<String, String> tagsBySha) =>
    latestVersion(
      [
        for (final d in deployments)
          if (d.state == DeploymentState.success) d,
      ],
      env,
      tagsBySha,
    );

/// Decides what Sync prod does for the repo in [s]. See the file comment.
ProdSyncDecision decideProdSync(RepoBoardSnapshot s) {
  final branch = s.defaultBranch;
  final recipe = s.recipe;
  ProdSyncDecision d(
    ProdSyncVerdict v, {
    String? sha,
    String? prodSha,
    String? failing,
    int checkCount = 0,
  }) => ProdSyncDecision(
    verdict: v,
    branch: branch,
    sha: sha,
    prodSha: prodSha,
    behindBy: s.prodBehindBy,
    failing: failing,
    checksRefused: s.checks.notStarted,
    checksUnread: s.checks.unread,
    checkCount: checkCount,
  );
  if (recipe == null) return d(ProdSyncVerdict.notSetUp);
  if (!recipe.environments.contains(VaultEnv.prod)) return d(ProdSyncVerdict.prodNotInRecipe);
  final head = s.headSha;
  if (head == null || !_fullSha.hasMatch(head)) return d(ProdSyncVerdict.noHead);
  final prodSha = lastGoodVersion(s.deployments, VaultEnv.prod, s.tagsBySha)?.sha;
  final latest = s.prod;
  if (latest != null && latest.sha == head && latest.state == DeploymentState.success) {
    return d(ProdSyncVerdict.upToDate, sha: head, prodSha: prodSha);
  }
  final gate = decideCheckGate(
    environment: VaultEnv.prod,
    checks: s.checks,
    direct: true,
    hasRecipeChecks: recipe.checks.isNotEmpty,
  );
  return switch (gate) {
    CheckGate.failed => d(ProdSyncVerdict.ciFailed, sha: head, prodSha: prodSha, failing: s.checks.failing),
    CheckGate.running => d(ProdSyncVerdict.ciRunning, sha: head, prodSha: prodSha),
    CheckGate.passed => d(ProdSyncVerdict.deploy, sha: head, prodSha: prodSha),
    CheckGate.runChecks => d(
      ProdSyncVerdict.verifyLocally,
      sha: head,
      prodSha: prodSha,
      checkCount: recipe.checks.length,
    ),
    // The last two only happen for deploys through GitHub Actions.
    CheckGate.unread ||
    CheckGate.nothingToRun ||
    CheckGate.unchecked ||
    CheckGate.needsDirect => d(ProdSyncVerdict.cannotVerify, sha: head, prodSha: prodSha),
  };
}

/// A full 40-hex commit SHA: what a prod sync deploys (never a branch name).
final _fullSha = RegExp(r'^[0-9a-f]{40}$');

/// Whether [sha] is a full lowercase commit SHA.
bool isFullCommitSha(String sha) => _fullSha.hasMatch(sha);
