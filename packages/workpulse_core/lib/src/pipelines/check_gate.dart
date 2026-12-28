import '../models/deploy_board.dart';
import '../models/pipelines.dart';
import '../models/vault.dart';
import 'deploy_recipe.dart';

// The one rule for whether a commit's checks allow a deploy, shared by Sync
// prod (decideProdSync) and the Deploy dialog. Pure.
//
// Prod:
// - A failed check, checks still running, or checks that couldn't all be
//   read → blocked, wherever the deploy runs. There is no override.
// - Passed → deploy.
// - Nothing ran (Actions billing, no CI) → a direct deploy runs the recipe's
//   checks first and is blocked when there are none. A deploy through GitHub
//   Actions can't run them first; it is allowed unless they must run.
//
// Other environments are never blocked, but a direct deploy only skips the
// recipe's checks when GitHub's all passed.

/// What a commit's checks mean for a deploy of it.
enum CheckGate {
  /// GitHub's checks passed: deploy without running the recipe's.
  passed,

  /// Run the recipe's checks first, deploy only if they all pass.
  runChecks,

  /// Nothing checked the commit, and this kind of deploy can't check it
  /// first (GitHub Actions).
  unchecked,

  /// A check failed: fix it first.
  failed,

  /// Checks are still running: wait for them.
  running,

  /// GitHub's checks couldn't all be read: one may have failed.
  unread,

  /// GitHub ran nothing and the recipe has no checks.
  nothingToRun,

  /// The recipe's checks must run, which only a direct deploy does.
  needsDirect;

  /// Whether the deploy may start.
  bool get allows => this == passed || this == runChecks || this == unchecked;
}

/// Decides [CheckGate] for deploying a commit with [checks] to
/// [environment]. [direct]: the deploy runs the recipe itself (this machine
/// or a runner host), not through GitHub Actions. [hasRecipeChecks]: the
/// recipe at that commit has checks. [mustRunChecks]: run them even when
/// GitHub's passed (Sync prod decided so).
CheckGate decideCheckGate({
  required VaultEnv environment,
  required BoardChecks checks,
  required bool direct,
  required bool hasRecipeChecks,
  bool mustRunChecks = false,
}) {
  final passed = checks.state == CiState.passed && !checks.unread && !mustRunChecks;
  if (environment != VaultEnv.prod) {
    if (passed) return CheckGate.passed;
    return direct ? CheckGate.runChecks : CheckGate.unchecked;
  }
  if (checks.state == CiState.failed) return CheckGate.failed;
  if (checks.state == CiState.running) return CheckGate.running;
  if (checks.unread) return CheckGate.unread;
  if (passed) return CheckGate.passed;
  if (!direct) return mustRunChecks ? CheckGate.needsDirect : CheckGate.unchecked;
  return hasRecipeChecks ? CheckGate.runChecks : CheckGate.nothingToRun;
}

/// Why a deploy to [environment] that has to run [recipe]'s checks first
/// can't: prod with no checks to run. Null when it can. The last guard, for
/// the recipe as it is at the deployed commit.
String? noProdChecksReason(VaultEnv environment, DeployRecipe recipe) =>
    environment == VaultEnv.prod && recipe.checks.isEmpty
    ? '$kDeployRecipePath at this commit has no checks, so nothing can verify it for prod: add checks to it'
    : null;
