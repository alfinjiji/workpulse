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
    this.linkedPr,
    this.syncState = SyncState.synced,
  });

  final String id;
  final BoardItemKind kind;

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

  bool get isDraft => kind == BoardItemKind.draft;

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
  }) => BoardItem(
    id: id,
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
  });
  final String projectId;
  final String title;
  final RepoRef repo;
  final List<BoardColumn> columns;
  final List<BoardItem> items;
  final DateTime? syncedAt;

  List<BoardItem> itemsIn(String columnId) => items.where((i) => i.statusOptionId == columnId).toList();

  Board copyWith({List<BoardItem>? items, DateTime? syncedAt}) => Board(
    projectId: projectId,
    title: title,
    repo: repo,
    columns: columns,
    items: items ?? this.items,
    syncedAt: syncedAt ?? this.syncedAt,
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
    this.assignees = const [],
  });
  final String title;
  final String body;
  final String statusOptionId;
  final bool asDraft;
  final List<String> labels;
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
