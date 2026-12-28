import 'package:meta/meta.dart';

import 'github.dart';
import 'pipelines.dart';
import 'vault.dart';

/// The commit status context WorkPulse sets when it ran a recipe's checks
/// outside GitHub Actions.
const kChecksStatusContext = 'workpulse/checks';

/// How one published version of a repo stands (a Release board cell).
enum PublishState {
  /// Published and live.
  ok,

  /// Being rolled out (a staged Play rollout, a draft release).
  rollingOut,

  /// Waiting for a store review.
  inReview,

  /// The last publish failed or was rejected.
  failed,

  /// Nothing published yet.
  missing,

  /// A credential is needed to read it (Connect…).
  needsCredential,

  /// The registry or store couldn't be read.
  error,
}

/// The newest version of one [PublishTarget].
@immutable
class PublishStatus {
  const PublishStatus({required this.target, required this.state, this.version, this.detail, this.url});

  final PublishTarget target;
  final PublishState state;

  /// `v1.4.2`, `2.8.0`, `340 (3.4.0)` …
  final String? version;

  /// A short note: `20% rollout`, `In review`, why it couldn't be read.
  final String? detail;

  /// Where to look at it (release page, package page, store console).
  final Uri? url;

  @override
  bool operator ==(Object other) =>
      other is PublishStatus &&
      other.target == target &&
      other.state == state &&
      other.version == version &&
      other.detail == detail &&
      other.url == url;

  @override
  int get hashCode => Object.hash(target, state, version, detail, url);
}

/// A repo's newest GitHub release.
@immutable
class ReleaseInfo {
  const ReleaseInfo({
    required this.tag,
    required this.publishedAt,
    this.name,
    this.prerelease = false,
    this.draft = false,
    this.url,
  });

  final String tag;
  final String? name;
  final DateTime publishedAt;
  final bool prerelease;
  final bool draft;
  final Uri? url;

  /// [j] is one element of `GET /repos/{o}/{r}/releases`; null when it has
  /// no tag.
  static ReleaseInfo? fromJson(Map<String, Object?> j) {
    final tag = j['tag_name'];
    if (tag is! String || tag.isEmpty) return null;
    final at = DateTime.tryParse('${j['published_at'] ?? j['created_at']}');
    return ReleaseInfo(
      tag: tag,
      name: j['name'] is String && (j['name']! as String).isNotEmpty ? j['name']! as String : null,
      publishedAt: at ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      prerelease: j['prerelease'] == true,
      draft: j['draft'] == true,
      url: j['html_url'] is String ? Uri.tryParse(j['html_url']! as String) : null,
    );
  }
}

/// What the checks on a repo's default branch say, and who ran them.
@immutable
class BoardChecks {
  const BoardChecks({
    required this.state,
    this.byWorkPulse = false,
    this.failing,
    this.notStarted = false,
    this.unread = false,
  });

  static const none = BoardChecks(state: CiState.none);

  final CiState state;

  /// WorkPulse ran them (the `workpulse/checks` status), not GitHub Actions.
  final bool byWorkPulse;

  /// The first failing check or job, when [state] is failed.
  final String? failing;

  /// GitHub refused to start some jobs (Actions billing: failed payment or
  /// spending limit), so they didn't fail: they never ran.
  final bool notStarted;

  /// GitHub's checks couldn't all be read, so a failure may be missing.
  /// [state] is then never passed, and nothing may deploy because of it.
  final bool unread;

  /// Nothing says pass or fail because GitHub didn't run the jobs.
  bool get notRun => notStarted && state == CiState.none;
}

/// What GitHub says on a job it refused to start for billing.
bool isJobNotStartedMessage(String message) => message.startsWith('The job was not started because ');

/// What GitHub says on a matrix job it cancelled because another job of the
/// matrix failed (fail-fast), e.g. `The strategy configuration was canceled
/// because "build.backend" failed`.
bool isMatrixCancelledMessage(String message) =>
    RegExp(r'^The strategy configuration was cancell?ed because .+ failed').hasMatch(message);

/// Everything the Release board knows about one linked repo.
@immutable
class RepoBoardSnapshot {
  const RepoBoardSnapshot({
    required this.projectId,
    required this.repo,
    required this.fetchedAt,
    this.defaultBranch = 'main',
    this.headSha,
    this.checks = BoardChecks.none,
    this.deployments = const [],
    this.release,
    this.tagsBySha = const {},
    this.recipe,
    this.recipeError,
    this.publish = const [],
    this.isPrivate = true,
    this.prodBehindBy,
  });

  final String projectId;
  final RepoRef repo;
  final DateTime fetchedAt;
  final String defaultBranch;
  final String? headSha;
  final BoardChecks checks;

  /// Newest first.
  final List<Deployment> deployments;
  final ReleaseInfo? release;

  /// Commit SHA → tag name, for showing a deployed commit as its version.
  final Map<String, String> tagsBySha;

  /// `.workpulse/deploy.yml` on the default branch (null: none, or it
  /// doesn't parse: see [recipeError]).
  final DeployRecipe? recipe;
  final String? recipeError;
  final List<PublishStatus> publish;
  final bool isPrivate;

  /// How many commits the default branch's head is ahead of prod's last
  /// successful deploy (GitHub compare); null when unknown or never deployed.
  final int? prodBehindBy;

  /// The repo has a recipe, so WorkPulse can check and deploy it.
  bool get isSetUp => recipe != null;

  EnvVersion? get staging => latestVersion(deployments, VaultEnv.staging, tagsBySha);
  EnvVersion? get prod => latestVersion(deployments, VaultEnv.prod, tagsBySha);

  /// Every environment the recipe deploys to runs the default branch's
  /// newest commit, deployed successfully: nothing new to deploy.
  bool get upToDate {
    final r = recipe, head = headSha;
    if (r == null || head == null || r.environments.isEmpty) return false;
    return r.environments.every((e) {
      final v = latestVersion(deployments, e, tagsBySha);
      return v != null && v.sha == head && v.state == DeploymentState.success;
    });
  }

  /// Prod runs an older commit than staging's last good deploy.
  bool get prodBehind => isBehind(staging: staging, prod: prod);
}

/// The newest deploy to one environment.
@immutable
class EnvVersion {
  const EnvVersion({
    required this.environment,
    required this.sha,
    required this.label,
    required this.state,
    required this.source,
    required this.at,
    this.logUrl,
  });

  final VaultEnv environment;
  final String sha;

  /// The tag at [sha], else its short SHA.
  final String label;
  final DeploymentState state;
  final DeploySource source;
  final DateTime at;
  final Uri? logUrl;
}

/// The newest deploy of [deployments] to [env] (GitHub's `production`
/// counts as prod), labelled with its tag when [tagsBySha] has one.
EnvVersion? latestVersion(List<Deployment> deployments, VaultEnv env, Map<String, String> tagsBySha) {
  Deployment? newest;
  for (final d in deployments) {
    if (d.vaultEnv != env) continue;
    if (newest == null || d.createdAt.isAfter(newest.createdAt)) newest = d;
  }
  final d = newest;
  if (d == null) return null;
  return EnvVersion(
    environment: env,
    sha: d.sha,
    label: tagsBySha[d.sha] ?? d.shortSha,
    state: d.state,
    source: d.source,
    at: d.createdAt,
    logUrl: d.logUrl,
  );
}

/// Prod is behind when both last deploys succeeded on different commits
/// and staging's is the newer one.
bool isBehind({EnvVersion? staging, EnvVersion? prod}) =>
    staging != null &&
    prod != null &&
    staging.state == DeploymentState.success &&
    prod.state == DeploymentState.success &&
    staging.sha != prod.sha &&
    staging.at.isAfter(prod.at);

/// The state of a commit from its check runs (`GET …/commits/{sha}/check-runs`
/// → `check_runs`) and its combined statuses (`GET …/commits/{sha}/status` →
/// `statuses`). A `workpulse/checks` status counts like any other and marks
/// the result as WorkPulse's when nothing else ran. [notStarted]: the ids of
/// failed or cancelled jobs that never ran because GitHub refused them (or
/// the matrix they belong to) for billing. [incomplete]: some checks
/// couldn't be read, so the ones here can't prove the commit passed.
BoardChecks checksOfCommit({
  List<Map<String, Object?>> checkRuns = const [],
  List<Map<String, Object?>> statuses = const [],
  Set<Object?> notStarted = const {},
  bool incomplete = false,
}) {
  var refused = false;
  var oursPassed = false;
  var running = false;
  String? failing;
  var any = false;
  var byWorkPulse = false;
  var others = false;
  for (final r in checkRuns) {
    any = true;
    others = true;
    if (r['status'] != 'completed') {
      running = true;
    } else if (const {'failure', 'cancelled'}.contains(r['conclusion']) && notStarted.contains(r['id'])) {
      refused = true;
    } else if (!(RunConclusion.parse(r['conclusion'])?.passes ?? false)) {
      // Anything but a known good conclusion (stale, startup_failure, one
      // this version doesn't know) proves nothing: it counts as failed.
      failing ??= '${r['name'] ?? 'check'}';
    }
  }
  for (final s in statuses) {
    any = true;
    final ours = s['context'] == kChecksStatusContext;
    if (ours) {
      byWorkPulse = true;
    } else {
      others = true;
    }
    if (ours && s['state'] == 'success') oursPassed = true;
    switch (s['state']) {
      case 'success':
        break;
      case 'pending':
        running = true;
      default:
        failing ??= ours ? _failingStep(s['description']) : '${s['context'] ?? 'status'}';
    }
  }
  if (incomplete && failing == null && !running) {
    return BoardChecks(state: CiState.none, notStarted: refused, unread: true);
  }
  if (!any) return BoardChecks.none;
  // Jobs GitHub didn't start prove nothing: the checks WorkPulse ran stand
  // in for them, else nothing is known.
  if (refused && failing == null && !running) {
    return oursPassed
        ? const BoardChecks(state: CiState.passed, byWorkPulse: true, notStarted: true)
        : const BoardChecks(state: CiState.none, notStarted: true);
  }
  final state = failing != null
      ? CiState.failed
      : running
      ? CiState.running
      : CiState.passed;
  return BoardChecks(
    state: state,
    byWorkPulse: byWorkPulse && !others,
    failing: failing,
    notStarted: refused,
    unread: incomplete,
  );
}

/// `Failed: Test` → `Test`.
String? _failingStep(Object? description) {
  if (description is! String) return null;
  final m = RegExp(r'^Failed: (.+?)(?: \(|$)').firstMatch(description);
  return m?.group(1) ?? description;
}

/// The description of a `workpulse/checks` status (at most 140 characters).
String checksStatusDescription({required bool passed, String? failedCheck, String? where}) {
  final text = passed
      ? 'Checks passed${where == null ? '' : ' on $where'}'
      : 'Failed: ${failedCheck ?? 'a check'}${where == null ? '' : ' (on $where)'}';
  return text.length > 140 ? text.substring(0, 140) : text;
}

/// GitHub Actions minutes in the current billing month.
@immutable
class ActionsMinutes {
  const ActionsMinutes({required this.used, required this.included, required this.resetsOn});

  final int used;

  /// The monthly allowance (Settings → Pipelines → Queue policy).
  final int included;

  /// The first day of next month.
  final DateTime resetsOn;

  int get left => used >= included ? 0 : included - used;
  bool get exhausted => left == 0;

  /// 0…1, how much of the allowance is used.
  double get usedFraction => included <= 0 ? 1 : (used / included).clamp(0, 1).toDouble();

  static DateTime nextReset(DateTime now) => DateTime(now.year, now.month + 1);
}

/// The Release board's headline numbers.
@immutable
class BoardSummary {
  const BoardSummary({
    required this.repos,
    required this.ready,
    required this.prodBehind,
    required this.failing,
  });

  final int repos;

  /// Repos with a recipe.
  final int ready;
  final int prodBehind;

  /// Repos whose default branch fails its checks.
  final int failing;

  factory BoardSummary.of(Iterable<RepoBoardSnapshot> rows) {
    var n = 0, ready = 0, behind = 0, failing = 0;
    for (final r in rows) {
      n++;
      if (r.isSetUp) ready++;
      if (r.prodBehind) behind++;
      if (r.checks.state == CiState.failed) failing++;
    }
    return BoardSummary(repos: n, ready: ready, prodBehind: behind, failing: failing);
  }
}

/// Where the Deploy dialog runs a deploy unless the user picks: with Actions
/// minutes used up, the first place outside Actions that can take it.
DeployTarget? defaultTargetWithoutMinutes({
  required ActionsMinutes? minutes,
  required bool laptopAvailable,
  required bool hostAvailable,
}) {
  if (minutes == null || !minutes.exhausted) return null;
  if (laptopAvailable) return DeployTarget.laptop;
  if (hostAvailable) return DeployTarget.host;
  return null;
}
