import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  final head = 'a' * 40;
  final old = 'b' * 40;
  final at = DateTime.utc(2026, 12, 22);
  Deployment dep(String sha, DeploymentState state, {int minutes = 0}) => Deployment(
    id: sha.hashCode + minutes,
    sha: sha,
    ref: sha,
    environment: 'production',
    creator: 'me',
    state: state,
    source: DeploySource.local,
    createdAt: at.add(Duration(minutes: minutes)),
    updatedAt: at,
  );
  const check = RecipeCheck(name: 'Test', run: 'make test');
  RepoBoardSnapshot snap({
    BoardChecks checks = const BoardChecks(state: CiState.passed),
    List<Deployment>? deployments,
    List<VaultEnv> envs = const [VaultEnv.prod],
    List<RecipeCheck> recipeChecks = const [check],
    String? headSha,
    bool recipe = true,
  }) => RepoBoardSnapshot(
    projectId: 'p',
    repo: const RepoRef('o', 'r'),
    fetchedAt: at,
    headSha: headSha ?? head,
    checks: checks,
    deployments: deployments ?? [dep(old, DeploymentState.success)],
    recipe: recipe ? DeployRecipe(command: './deploy.sh', environments: envs, checks: recipeChecks) : null,
    prodBehindBy: 3,
  );

  test('passed checks deploy the pinned full SHA without running them again', () {
    final d = decideProdSync(snap());
    expect(d.verdict, ProdSyncVerdict.deploy);
    expect(d.sha, head);
    expect(d.prodSha, old);
    expect(d.behindBy, 3);
    expect(d.canSync, isTrue);
    expect(d.runChecksLocally, isFalse);
  });

  test('checks GitHub refused to start (billing) run on this machine first', () {
    final d = decideProdSync(snap(checks: const BoardChecks(state: CiState.none, notStarted: true)));
    expect(d.verdict, ProdSyncVerdict.verifyLocally);
    expect(d.runChecksLocally, isTrue);
    expect(d.checksRefused, isTrue);
    expect(d.checkCount, 1);
    expect(d.summary, contains('billing'));
  });

  test("checks that couldn't all be read block, even with recipe checks", () {
    final d = decideProdSync(snap(checks: const BoardChecks(state: CiState.none, unread: true)));
    expect(d.verdict, ProdSyncVerdict.cannotVerify);
    expect(d.canSync, isFalse);
    expect(d.summary, contains("Couldn't read"));
  });

  test('a commit with no CI at all is verified locally too', () {
    final d = decideProdSync(snap(checks: BoardChecks.none));
    expect(d.verdict, ProdSyncVerdict.verifyLocally);
    expect(d.checksRefused, isFalse);
  });

  test('WorkPulse checks that passed after a billing refusal count as passed', () {
    final d = decideProdSync(
      snap(checks: const BoardChecks(state: CiState.passed, byWorkPulse: true, notStarted: true)),
    );
    expect(d.verdict, ProdSyncVerdict.deploy);
  });

  test('a real failure blocks: never retried locally to get around it', () {
    final d = decideProdSync(
      snap(
        checks: const BoardChecks(state: CiState.failed, failing: 'Test'),
      ),
    );
    expect(d.verdict, ProdSyncVerdict.ciFailed);
    expect(d.canSync, isFalse);
    expect(d.summary, contains('Test'));
    // Even when some other jobs were refused for billing.
    expect(
      decideProdSync(
        snap(
          checks: const BoardChecks(state: CiState.failed, failing: 'Lint', notStarted: true),
        ),
      ).verdict,
      ProdSyncVerdict.ciFailed,
    );
  });

  test('running checks block until they finish', () {
    expect(
      decideProdSync(snap(checks: const BoardChecks(state: CiState.running))).verdict,
      ProdSyncVerdict.ciRunning,
    );
  });

  test('nothing to verify with: blocked', () {
    final d = decideProdSync(snap(checks: BoardChecks.none, recipeChecks: const []));
    expect(d.verdict, ProdSyncVerdict.cannotVerify);
    expect(d.canSync, isFalse);
  });

  test('up to date only when prod last deployed the head successfully', () {
    expect(
      decideProdSync(snap(deployments: [dep(head, DeploymentState.success)])).verdict,
      ProdSyncVerdict.upToDate,
    );
    // A failed attempt at the head can be synced again; prod still runs old.
    final retry = decideProdSync(
      snap(deployments: [dep(old, DeploymentState.success), dep(head, DeploymentState.failure, minutes: 5)]),
    );
    expect(retry.verdict, ProdSyncVerdict.deploy);
    expect(retry.prodSha, old);
  });

  test('not set up, no prod in the recipe, unreadable head', () {
    expect(decideProdSync(snap(recipe: false)).verdict, ProdSyncVerdict.notSetUp);
    expect(decideProdSync(snap(envs: const [VaultEnv.staging])).verdict, ProdSyncVerdict.prodNotInRecipe);
    expect(
      decideProdSync(snap(headSha: 'main')).verdict,
      ProdSyncVerdict.noHead,
      reason: 'a branch name is never deployed',
    );
  });

  test('isFullCommitSha', () {
    expect(isFullCommitSha(head), isTrue);
    expect(isFullCommitSha('abc1234'), isFalse);
    expect(isFullCommitSha('main'), isFalse);
  });
}
