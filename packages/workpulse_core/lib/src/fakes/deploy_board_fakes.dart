import '../failures.dart';
import '../models/deploy_board.dart';
import '../models/pipelines.dart';
import '../models/project.dart';
import '../models/vault.dart';
import '../pipelines/deploy_recipe.dart';
import '../pipelines/prod_sync.dart';
import '../pipelines/repo_prepare.dart';
import '../ports/ports.dart';
import '../result.dart';
import 'seed.dart';

/// Sample Release board data: [Seed.deployments], [Seed.deployRecipes] and
/// a release per repo, with publish statuses for each recipe target.
class FakeReleaseBoardSource implements ReleaseBoardSource {
  FakeReleaseBoardSource({
    this.latency = Duration.zero,
    Map<String, String>? recipes,
    this.minutes,
    this.checks = const {},
  }) : recipes = recipes ?? Seed.deployRecipes;

  /// Checks per project id, over [Seed.boardChecks].
  final Map<String, BoardChecks> checks;

  final Duration latency;
  final Map<String, String> recipes;

  /// What [actionsMinutes] returns; null: 1,640 of 2,000 used.
  ActionsMinutes? minutes;

  /// Projects whose load fails.
  final failing = <String>{};

  @override
  Future<AppResult<RepoBoardSnapshot>> load(Project project) async {
    await Future<void>.delayed(latency);
    final repo = project.repo;
    if (repo == null) return const Err(NotFoundFailure('This project has no GitHub repo'));
    if (failing.contains(project.id)) return const Err(NetworkFailure("Couldn't reach GitHub"));
    DeployRecipe? recipe;
    String? recipeError;
    if (recipes[project.id] case final text?) {
      try {
        recipe = parseDeployRecipe(text);
      } on FormatException catch (e) {
        recipeError = e.message;
      }
    }
    final release = Seed.releases[project.id];
    return Ok(
      RepoBoardSnapshot(
        projectId: project.id,
        repo: repo,
        fetchedAt: Seed.now,
        headSha: Seed.boardHeads[project.id],
        checks: checks[project.id] ?? Seed.boardChecks[project.id] ?? BoardChecks.none,
        deployments: Seed.deployments(project.id),
        release: release,
        tagsBySha: Seed.tagsBySha,
        recipe: recipe,
        recipeError: recipeError,
        publish: [for (final t in recipe?.publish ?? const <PublishTarget>[]) Seed.publishStatus(t, release)],
        prodBehindBy: _behind(project.id),
      ),
    );
  }

  /// 0 when prod last deployed the head, else 4 commits (null: never deployed).
  static int? _behind(String projectId) {
    final prod = lastGoodVersion(Seed.deployments(projectId), VaultEnv.prod, Seed.tagsBySha)?.sha;
    if (prod == null) return null;
    return prod == Seed.boardHeads[projectId] ? 0 : 4;
  }

  @override
  Future<AppResult<ActionsMinutes>> actionsMinutes({required String account, required int included}) async {
    await Future<void>.delayed(latency);
    return Ok(
      minutes ?? ActionsMinutes(used: 1640, included: included, resetsOn: ActionsMinutes.nextReset(Seed.now)),
    );
  }
}

/// Proposes from [files] (repo name → path → text; default: a Makefile and
/// a Dockerfile) and "opens" PRs numbered from 900.
class FakeRepoPreparer implements RepoPreparer {
  FakeRepoPreparer({this.latency = Duration.zero, Map<String, Map<String, String>>? files})
    : files = files ?? const {};

  final Duration latency;
  final Map<String, Map<String, String>> files;

  /// Proposals a PR was opened for.
  final opened = <RepoProposal>[];
  var _next = 900;

  static const _defaultFiles = {
    'Makefile': 'lint:\n\t./lint.sh\ntest:\n\t./test.sh\ndeploy:\n\t./deploy.sh \$(ENV)\n',
    'Dockerfile': 'FROM alpine\n',
    '.env.example': 'SSH_PRIVATE_KEY=\n',
  };

  @override
  Future<AppResult<RepoProposal>> propose(Project project) async {
    await Future<void>.delayed(latency);
    final repo = project.repo;
    if (repo == null) return const Err(NotFoundFailure('This project has no GitHub repo'));
    return Ok(proposeRecipe(repo, files[repo.name] ?? _defaultFiles));
  }

  @override
  Future<AppResult<Uri>> openPullRequest(Project project, RepoProposal proposal) async {
    await Future<void>.delayed(latency);
    opened.add(proposal);
    return Ok(Uri.parse('https://github.com/${proposal.repo.fullName}/pull/${_next++}'));
  }
}
