import 'package:meta/meta.dart';

/// A GitHub repository, `owner/name`.
@immutable
class RepoRef {
  const RepoRef(this.owner, this.name);
  final String owner;
  final String name;

  String get fullName => '$owner/$name';

  @override
  bool operator ==(Object other) => other is RepoRef && other.owner == owner && other.name == name;

  @override
  int get hashCode => Object.hash(owner, name);

  @override
  String toString() => fullName;

  /// `owner/name` → RepoRef; null for anything else.
  static RepoRef? parse(String? fullName) {
    final parts = fullName?.split('/') ?? const [];
    return parts.length == 2 && parts.every((s) => s.isNotEmpty) ? RepoRef(parts[0], parts[1]) : null;
  }
}

/// The signed-in GitHub user.
@immutable
class GitHubAccount {
  const GitHubAccount({required this.login, this.name, this.avatarUrl});
  final String login;
  final String? name;
  final String? avatarUrl;

  /// Two-letter initials for avatar placeholders.
  String get initials {
    final source = (name?.trim().isNotEmpty ?? false) ? name!.trim() : login;
    final parts = source.split(RegExp(r'[\s_\-]+')).where((p) => p.isNotEmpty);
    final letters = parts.length >= 2
        ? '${parts.first[0]}${parts.elementAt(1)[0]}'
        : source.substring(0, source.length >= 2 ? 2 : 1);
    return letters.toUpperCase();
  }
}

/// A device-flow code the user enters at github.com/login/device.
@immutable
class DeviceCode {
  const DeviceCode({
    required this.deviceCode,
    required this.userCode,
    required this.verificationUri,
    required this.expiresAt,
    required this.interval,
  });
  final String deviceCode;
  final String userCode;
  final Uri verificationUri;
  final DateTime expiresAt;
  final Duration interval;
}

/// One column of a board, taken from a Status single-select option.
@immutable
class BoardColumn {
  const BoardColumn({
    required this.id,
    required this.name,
    required this.position,
    this.color = ColumnColor.gray,
  });
  final String id;
  final String name;
  final int position;
  final ColumnColor color;
}

/// Projects (v2) single-select option colours.
enum ColumnColor { gray, blue, green, yellow, orange, red, pink, purple }

enum BoardItemKind { issue, pullRequest, draft }

/// Whether a local change has reached GitHub yet.
enum SyncState { synced, syncing, failed }

enum LinkedPrStatus { checksRunning, checksFailed, approved, changesRequested, open, merged }

@immutable
class LinkedPr {
  const LinkedPr({required this.number, required this.status, this.summary});
  final int number;
  final LinkedPrStatus status;

  /// e.g. "12/12 ✓"
  final String? summary;
}

/// A card on a board: an issue, a pull request, or a draft issue.
@immutable
class BoardItem {
  const BoardItem({
    required this.id,
    required this.kind,
    required this.title,
    required this.statusOptionId,
    required this.updatedAt,
    this.number,
    this.body = '',
    this.assignees = const [],
    this.labels = const [],
    this.contentId,
    this.linkedPr,
    this.syncState = SyncState.synced,
    this.syncError,
    this.repo,
    this.itemDbId,
  });

  /// The Projects (v2) item id (`PVTI_…`), or `local:<op id>` for a card
  /// created offline that GitHub has not confirmed yet.
  final String id;
  final BoardItemKind kind;

  /// The issue / pull request / draft node id behind the card.
  final String? contentId;

  /// Null for drafts.
  final int? number;
  final String title;
  final String body;
  final String statusOptionId;
  final List<String> assignees;
  final List<String> labels;
  final LinkedPr? linkedPr;
  final DateTime updatedAt;
  final SyncState syncState;

  /// Why the last local change did not reach GitHub (shown with Retry).
  final String? syncError;

  /// The repo of the issue / PR (null for drafts, or when unknown). Boards
  /// of combined projects hold cards from several repos.
  final RepoRef? repo;

  /// The project item's database id: the `itemId` of its GitHub link
  /// (`…/projects/3?pane=issue&itemId=…`). Null for cards GitHub hasn't
  /// confirmed yet.
  final String? itemDbId;

  bool get isDraft => kind == BoardItemKind.draft;

  /// Created here and not on GitHub yet.
  bool get isLocal => id.startsWith('local:');

  BoardItem copyWith({
    BoardItemKind? kind,
    int? number,
    String? title,
    String? body,
    String? statusOptionId,
    List<String>? assignees,
    List<String>? labels,
    LinkedPr? linkedPr,
    DateTime? updatedAt,
    SyncState? syncState,
    String? syncError,
    String? id,
    String? contentId,
  }) => BoardItem(
    id: id ?? this.id,
    contentId: contentId ?? this.contentId,
    repo: repo,
    itemDbId: itemDbId,
    kind: kind ?? this.kind,
    number: number ?? this.number,
    title: title ?? this.title,
    body: body ?? this.body,
    statusOptionId: statusOptionId ?? this.statusOptionId,
    assignees: assignees ?? this.assignees,
    labels: labels ?? this.labels,
    linkedPr: linkedPr ?? this.linkedPr,
    updatedAt: updatedAt ?? this.updatedAt,
    syncState: syncState ?? this.syncState,
    // A change of sync state without a message clears the old message.
    syncError: syncError ?? (syncState == null ? this.syncError : null),
  );
}

/// A Projects (v2) board linked to one repository.
@immutable
class Board {
  const Board({
    required this.projectId,
    required this.title,
    required this.repo,
    required this.columns,
    required this.items,
    this.syncedAt,
    this.statusFieldId,
    this.url,
    this.labelColors = const {},
  });
  final String projectId;
  final String title;
  final RepoRef repo;
  final List<BoardColumn> columns;
  final List<BoardItem> items;
  final DateTime? syncedAt;

  /// The board on GitHub (`https://github.com/orgs/acme/projects/3`).
  final Uri? url;

  /// GitHub's colour of each label on the board's cards, as `rrggbb`.
  final Map<String, String> labelColors;

  /// The card's issue / pull request page on GitHub; null for drafts and
  /// cards without a number yet.
  Uri? issueUrl(BoardItem item) => item.number == null || item.isDraft
      ? null
      : Uri.parse(
          'https://github.com/${(item.repo ?? repo).fullName}/'
          '${item.kind == BoardItemKind.pullRequest ? 'pull' : 'issues'}/${item.number}',
        );

  /// The card in the board's side pane on GitHub; null when the board's or
  /// the card's id isn't known yet.
  Uri? itemUrl(BoardItem item) => switch ((url, item.itemDbId)) {
    (final u?, final id?) => u.replace(queryParameters: {'pane': 'issue', 'itemId': id}),
    _ => null,
  };

  /// The Status single-select field (`PVTSSF_…`) moves write to.
  final String? statusFieldId;

  BoardItem? item(String id) => items.where((i) => i.id == id).firstOrNull;

  List<BoardItem> itemsIn(String columnId) => items.where((i) => i.statusOptionId == columnId).toList();

  Board copyWith({List<BoardItem>? items, DateTime? syncedAt}) => Board(
    projectId: projectId,
    title: title,
    repo: repo,
    columns: columns,
    items: items ?? this.items,
    syncedAt: syncedAt ?? this.syncedAt,
    statusFieldId: statusFieldId,
    url: url,
    labelColors: labelColors,
  );
}

/// Input for the New task dialog.
@immutable
class NewTask {
  const NewTask({
    required this.title,
    required this.statusOptionId,
    this.body = '',
    this.asDraft = false,
    this.labels = const [],
    this.optionalLabels = const [],
    this.assignees = const [],
    this.repo,
  });
  final String title;
  final String body;
  final String statusOptionId;
  final bool asDraft;

  /// Repo to open the issue in; null: the board's own repo. A combined
  /// project shares one board across several repos.
  final RepoRef? repo;
  final List<String> labels;

  /// Set when the repo already has them, left out otherwise (labels a model
  /// suggested).
  final List<String> optionalLabels;
  final List<String> assignees;
}

/// A partial edit of a task; null fields are left unchanged.
@immutable
class TaskPatch {
  const TaskPatch({this.title, this.body, this.labels, this.assignees});
  final String? title;
  final String? body;
  final List<String>? labels;
  final List<String>? assignees;

  bool get isEmpty => title == null && body == null && labels == null && assignees == null;

  /// [other]'s fields win where set.
  TaskPatch merge(TaskPatch other) => TaskPatch(
    title: other.title ?? title,
    body: other.body ?? body,
    labels: other.labels ?? labels,
    assignees: other.assignees ?? assignees,
  );

  BoardItem applyTo(BoardItem item) =>
      item.copyWith(title: title, body: body, labels: labels, assignees: assignees);

  Map<String, Object?> toJson() => {
    'title': ?title,
    'body': ?body,
    'labels': ?labels,
    'assignees': ?assignees,
  };

  factory TaskPatch.fromJson(Map<String, Object?> j) => TaskPatch(
    title: j['title'] as String?,
    body: j['body'] as String?,
    labels: (j['labels'] as List<Object?>?)?.cast<String>(),
    assignees: (j['assignees'] as List<Object?>?)?.cast<String>(),
  );
}

enum PrState { open, draft, merged, closed }

enum ReviewDecision { none, reviewRequired, approved, changesRequested }

enum ChecksState { none, pending, success, failure }

@immutable
class CheckRun {
  const CheckRun({required this.name, required this.state, this.duration});
  final String name;
  final ChecksState state;
  final Duration? duration;
}

/// How a pull request is merged, as on GitHub's merge button.
enum MergeMethod {
  merge('Create a merge commit', 'MERGE'),
  squash('Squash and merge', 'SQUASH'),
  rebase('Rebase and merge', 'REBASE');

  const MergeMethod(this.label, this.graphql);
  final String label;

  /// The `PullRequestMergeMethod` value.
  final String graphql;
}

/// How "Update branch" brings a PR's branch up to its base.
enum BranchUpdateMethod {
  merge('Update with merge commit', 'MERGE'),
  rebase('Update with rebase', 'REBASE');

  const BranchUpdateMethod(this.label, this.graphql);
  final String label;

  /// The `PullRequestBranchUpdateMethod` value.
  final String graphql;
}

/// Where a PR's branch stands against its base.
@immutable
class BranchStatus {
  const BranchStatus({required this.behindBy});

  /// Commits on the base that the branch doesn't have.
  final int behindBy;

  bool get isBehind => behindBy > 0;
}

/// Whether GitHub can merge a PR's head into its base without conflicts.
enum Mergeable { mergeable, conflicting, unknown }

@immutable
class PullRequest {
  const PullRequest({
    required this.id,
    required this.projectId,
    required this.repo,
    required this.number,
    required this.title,
    required this.author,
    required this.state,
    required this.updatedAt,
    this.reviewDecision = ReviewDecision.none,
    this.checks = ChecksState.none,
    this.checkRuns = const [],
    this.headRef = '',
    this.baseRef = 'main',
    this.linkedIssues = const [],
    this.additions = 0,
    this.deletions = 0,
    this.mergeable = Mergeable.unknown,
    this.mergeMethods = MergeMethod.values,
    this.headRefId,
    this.headRefOid,
    this.viewerCanUpdateBranch = false,
    this.deleteBranchOnMerge = false,
  });
  final String id;
  final String projectId;
  final RepoRef repo;
  final int number;
  final String title;
  final String author;
  final PrState state;
  final ReviewDecision reviewDecision;
  final ChecksState checks;
  final List<CheckRun> checkRuns;
  final String headRef;
  final String baseRef;
  final List<int> linkedIssues;
  final int additions;
  final int deletions;
  final DateTime updatedAt;

  /// GitHub computes this lazily: `unknown` right after a push.
  final Mergeable mergeable;

  /// The methods the repo allows, in [MergeMethod] order.
  final List<MergeMethod> mergeMethods;

  /// Node id of the head branch, when it lives in the same repo (null for a
  /// fork's branch, which WorkPulse can't delete).
  final String? headRefId;

  /// The head commit: what "Update branch" expects to be updating.
  final String? headRefOid;

  /// Whether this sign-in may update the branch from its base.
  final bool viewerCanUpdateBranch;

  /// The repo's "Automatically delete head branches" setting.
  final bool deleteBranchOnMerge;

  /// Not merged or closed (drafts included).
  bool get isOpen => state == PrState.open || state == PrState.draft;

  /// Open and ready for review (drafts, merged and closed PRs can't merge).
  bool get canMerge => state == PrState.open;

  /// The same PR in another [state] (e.g. merged from here).
  PullRequest withState(PrState state, {DateTime? at}) => PullRequest(
    id: id,
    projectId: projectId,
    repo: repo,
    number: number,
    title: title,
    author: author,
    state: state,
    updatedAt: at ?? updatedAt,
    reviewDecision: reviewDecision,
    checks: checks,
    checkRuns: checkRuns,
    headRef: headRef,
    baseRef: baseRef,
    linkedIssues: linkedIssues,
    additions: additions,
    deletions: deletions,
    mergeable: mergeable,
    mergeMethods: mergeMethods,
    headRefId: headRefId,
    headRefOid: headRefOid,
    viewerCanUpdateBranch: viewerCanUpdateBranch,
    deleteBranchOnMerge: deleteBranchOnMerge,
  );

  /// Why a merge from WorkPulse is blocked right now, or null when it may go
  /// ahead: conflicts, and failing or still running checks.
  String? get mergeBlocker => switch ((mergeable, checks)) {
    (Mergeable.conflicting, _) => 'This branch has conflicts with $baseRef. Resolve them before merging.',
    (_, ChecksState.failure) => 'Some checks are failing. Merging is off until they pass.',
    (_, ChecksState.pending) => 'Checks are still running. Merging is off until they pass.',
    _ => null,
  };

  int get checksPassed => checkRuns.where((c) => c.state == ChecksState.success).length;
  int get checksFailed => checkRuns.where((c) => c.state == ChecksState.failure).length;

  /// e.g. `8/12 running`, `12/12 passed`, `1 failing`, `not run`.
  String get checksSummary => switch (checks) {
    ChecksState.none => 'not run',
    ChecksState.pending => '$checksPassed/${checkRuns.length} running',
    ChecksState.success => '${checkRuns.length}/${checkRuns.length} passed',
    ChecksState.failure => '$checksFailed failing',
  };

  /// e.g. `#71 · feat/58-multipart → main`.
  String get branchSummary => switch (state) {
    PrState.merged => '#$number · merged into $baseRef',
    PrState.closed => '#$number · closed without merging',
    _ => '#$number · $headRef → $baseRef',
  };

  Uri get htmlUrl => Uri.parse('https://github.com/${repo.fullName}/pull/$number');
}

/// The single-choice Status chips on the Pull requests screen.
enum PrStatusFilter {
  open('Open'),
  draft('Draft'),
  merged('Merged'),
  closed('Closed'),
  all('All');

  const PrStatusFilter(this.label);
  final String label;

  /// "Open" includes drafts, as on GitHub.
  bool matches(PrState s) => switch (this) {
    PrStatusFilter.open => s == PrState.open || s == PrState.draft,
    PrStatusFilter.draft => s == PrState.draft,
    PrStatusFilter.merged => s == PrState.merged,
    PrStatusFilter.closed => s == PrState.closed,
    PrStatusFilter.all => true,
  };

  Set<PrState> get states => PrState.values.where(matches).toSet();
}

/// Which cards the board shows.
@immutable
/// Where a card goes in the board's manual order. GitHub keeps one order
/// for the whole project, so "after card X" (or the top) also orders the
/// card within its column.
@immutable
class CardPosition {
  /// Right after [afterId], or at the very top when null.
  const CardPosition.after(this.afterId);
  const CardPosition.top() : afterId = null;
  final String? afterId;

  @override
  bool operator ==(Object other) => other is CardPosition && other.afterId == afterId;

  @override
  int get hashCode => afterId.hashCode;
}

class BoardFilter {
  const BoardFilter({this.query = '', this.mineOnly = false, this.labels = const {}});
  final String query;
  final bool mineOnly;
  final Set<String> labels;

  bool get isActive => query.trim().isNotEmpty || mineOnly || labels.isNotEmpty;

  /// [query] matches the title, `#number` / number, or a label.
  bool matches(BoardItem item, {String? me}) {
    if (mineOnly && (me == null || !item.assignees.contains(me))) return false;
    if (labels.isNotEmpty && !item.labels.any(labels.contains)) return false;
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    final number = q.startsWith('#') ? q.substring(1) : q;
    return item.title.toLowerCase().contains(q) ||
        (item.number != null && '${item.number}' == number) ||
        item.labels.any((l) => l.toLowerCase().contains(q));
  }

  BoardFilter copyWith({String? query, bool? mineOnly, Set<String>? labels}) => BoardFilter(
    query: query ?? this.query,
    mineOnly: mineOnly ?? this.mineOnly,
    labels: labels ?? this.labels,
  );
}

/// What the Pull requests screen shows. Empty [projectIds] means all projects.
@immutable
class PullFilter {
  const PullFilter({this.projectIds = const {}, this.states = const {PrState.open, PrState.draft}});
  final Set<String> projectIds;
  final Set<PrState> states;

  bool matches(PullRequest pr) =>
      (projectIds.isEmpty || projectIds.contains(pr.projectId)) &&
      (states.isEmpty || states.contains(pr.state));
}
