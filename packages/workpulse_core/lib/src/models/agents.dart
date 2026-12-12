import 'package:meta/meta.dart';

import 'github.dart';

// Engineering agents (#92): the roles, a task's run through the workflow,
// what a CLI run streams back, handoffs between steps, lessons, token use and
// the chat threads agents and the user share. Pure data, no I/O.

/// Which model a step runs on. [local] is the optional Ollama model; the
/// rest are Claude Code `--model` aliases.
enum ModelTier {
  local,
  haiku,
  sonnet,
  opus;

  /// The `--model` value for the Claude Code CLI; null for [local].
  String? get cliName => this == local ? null : name;
}

/// What an avatar's ring shows.
enum AgentState { idle, thinking, working, waiting, blocked, done }

/// The pieces of the workflow, in order. A run moves forward through them;
/// a failed check or a review that asks for changes sends it back to [code].
enum WorkflowStep {
  /// The requirement engineer drafts the spec with the user.
  spec,

  /// The principal engineer picks the role and size (local model).
  triage,

  /// The principal engineer, with the architect for L/XL, writes the plan.
  plan,

  /// UI tasks only: the UI/UX engineer sketches the screens first.
  design,
  code,

  /// The repo's own checks (format, analyze, tests). No model.
  checks,
  qa,

  /// The principal engineer reviews the diff.
  review,

  /// The app pushes the branch and opens the PR.
  prOpen,
  done,
}

/// Where a run is waiting for the user. [merge] can never be skipped.
enum Gate { spec, plan, merge, budget }

/// Where a run is in its current step.
enum AgentRunStatus {
  /// Waiting for a slot (or for its step to be started).
  queued,
  running,

  /// Stopped at a [Gate] until the user decides.
  waiting,

  /// In Backlog with auto-pick off: waiting for the user to assign an agent.
  unassigned,

  /// Gave up; [AgentRun.blockedReason] says why.
  blocked,
  done,
  cancelled;

  bool get isTerminal => this == done || this == cancelled;
}

/// T-shirt size from triage. L and XL bring the architect into planning.
enum TaskSize {
  s,
  m,
  l,
  xl;

  bool get isLarge => this == l || this == xl;

  String get label => name.toUpperCase();

  static TaskSize? parse(Object? v) =>
      v is String ? TaskSize.values.where((s) => s.name == v.toLowerCase()).firstOrNull : null;
}

/// One of the 8 accessories that mark a role on its avatar.
enum AvatarAccessory { bubble, crown, square, beret, phones, lens, gear, dot }

/// An agent role: built-in (see `builtInRoles`) or made by the user in
/// Settings. [prompt] is the role's system prompt (≤ 400 tokens) and is the
/// stable, cacheable start of every prompt for this role.
@immutable
class AgentRole {
  const AgentRole({
    required this.id,
    required this.name,
    required this.color,
    required this.accessory,
    required this.defaultModel,
    required this.allowedTools,
    required this.prompt,
    this.maxTurns = 30,
    this.canEdit = false,
    this.isCustom = false,
  });

  /// Short id, also used in the `agent:<id>` board label.
  final String id;
  final String name;

  /// 0xAARRGGBB.
  final int color;
  final AvatarAccessory accessory;
  final ModelTier defaultModel;

  /// Claude Code `--allowedTools` entries, e.g. `Read`, `Bash(flutter test:*)`.
  final List<String> allowedTools;
  final String prompt;
  final int maxTurns;

  /// Whether the role may change files (reviewers and triage may not).
  final bool canEdit;
  final bool isCustom;

  AgentRole copyWith({
    String? name,
    int? color,
    AvatarAccessory? accessory,
    ModelTier? defaultModel,
    List<String>? allowedTools,
    String? prompt,
    int? maxTurns,
    bool? canEdit,
  }) => AgentRole(
    id: id,
    name: name ?? this.name,
    color: color ?? this.color,
    accessory: accessory ?? this.accessory,
    defaultModel: defaultModel ?? this.defaultModel,
    allowedTools: allowedTools ?? this.allowedTools,
    prompt: prompt ?? this.prompt,
    maxTurns: maxTurns ?? this.maxTurns,
    canEdit: canEdit ?? this.canEdit,
    isCustom: isCustom,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'color': color,
    'accessory': accessory.name,
    'defaultModel': defaultModel.name,
    'allowedTools': allowedTools,
    'prompt': prompt,
    'maxTurns': maxTurns,
    'canEdit': canEdit,
    'isCustom': isCustom,
  };

  /// Throws [FormatException] when `id` or `name` is missing.
  factory AgentRole.fromJson(Map<String, Object?> j) {
    final id = j['id'];
    final name = j['name'];
    if (id is! String || id.isEmpty || name is! String || name.isEmpty) {
      throw const FormatException('AgentRole needs an id and a name');
    }
    return AgentRole(
      id: id,
      name: name,
      color: j['color'] is int ? j['color']! as int : 0xFF95A0B2,
      accessory: _enumByName(AvatarAccessory.values, j['accessory']) ?? AvatarAccessory.dot,
      defaultModel: _enumByName(ModelTier.values, j['defaultModel']) ?? ModelTier.sonnet,
      allowedTools: _stringList(j['allowedTools']),
      prompt: j['prompt'] is String ? j['prompt']! as String : '',
      maxTurns: j['maxTurns'] is int ? j['maxTurns']! as int : 30,
      canEdit: j['canEdit'] == true,
      isCustom: j['isCustom'] == true,
    );
  }

  @override
  bool operator ==(Object other) => other is AgentRole && other.id == id && _sameJson(this, other);

  @override
  int get hashCode => Object.hash(id, name, color, prompt);
}

bool _sameJson(AgentRole a, AgentRole b) => a.toJson().toString() == b.toJson().toString();

/// Tokens one step (or a whole run) used, as Claude Code reports them.
@immutable
class TokenUsage {
  const TokenUsage({
    this.input = 0,
    this.output = 0,
    this.cacheRead = 0,
    this.cacheWrite = 0,
    this.costUsd = 0,
  });

  static const zero = TokenUsage();

  final int input;
  final int output;
  final int cacheRead;
  final int cacheWrite;
  final double costUsd;

  /// What counts toward a budget: cache reads count at 10%, matching their price.
  int get weighted => input + output + cacheWrite + (cacheRead / 10).round();

  TokenUsage operator +(TokenUsage o) => TokenUsage(
    input: input + o.input,
    output: output + o.output,
    cacheRead: cacheRead + o.cacheRead,
    cacheWrite: cacheWrite + o.cacheWrite,
    costUsd: costUsd + o.costUsd,
  );

  Map<String, Object?> toJson() => {
    'input': input,
    'output': output,
    'cacheRead': cacheRead,
    'cacheWrite': cacheWrite,
    'costUsd': costUsd,
  };

  factory TokenUsage.fromJson(Map<String, Object?> j) => TokenUsage(
    input: _int(j['input']),
    output: _int(j['output']),
    cacheRead: _int(j['cacheRead']),
    cacheWrite: _int(j['cacheWrite']),
    costUsd: j['costUsd'] is num ? (j['costUsd']! as num).toDouble() : 0,
  );

  @override
  bool operator ==(Object other) =>
      other is TokenUsage &&
      other.input == input &&
      other.output == output &&
      other.cacheRead == cacheRead &&
      other.cacheWrite == cacheWrite &&
      other.costUsd == costUsd;

  @override
  int get hashCode => Object.hash(input, output, cacheRead, cacheWrite, costUsd);

  @override
  String toString() => 'TokenUsage(${weighted}w)';
}

/// Token caps for one project.
@immutable
class TokenBudget {
  const TokenBudget({this.perTask = 520000, this.perDay = 1500000});

  /// Weighted tokens one task may use before pausing at [Gate.budget].
  final int perTask;

  /// Weighted tokens the project may use per day before no new step starts.
  final int perDay;

  Map<String, Object?> toJson() => {'perTask': perTask, 'perDay': perDay};

  /// Lenient: missing or non-positive values take the defaults.
  factory TokenBudget.fromJson(Map<String, Object?> j) {
    const d = TokenBudget();
    int pick(String k, int fallback) => j[k] is int && (j[k]! as int) > 0 ? j[k]! as int : fallback;
    return TokenBudget(perTask: pick('perTask', d.perTask), perDay: pick('perDay', d.perDay));
  }

  @override
  bool operator ==(Object other) =>
      other is TokenBudget && other.perTask == perTask && other.perDay == perDay;

  @override
  int get hashCode => Object.hash(perTask, perDay);
}

/// The approval gates a project can turn off. [Gate.merge] is not here: it
/// is always on, because agents never merge.
@immutable
class GateSettings {
  const GateSettings({this.spec = true, this.plan = true, this.budget = true});

  final bool spec;
  final bool plan;
  final bool budget;

  bool isOn(Gate gate) => switch (gate) {
    Gate.spec => spec,
    Gate.plan => plan,
    Gate.budget => budget,
    Gate.merge => true,
  };

  Map<String, Object?> toJson() => {'spec': spec, 'plan': plan, 'budget': budget};

  factory GateSettings.fromJson(Map<String, Object?> j) =>
      GateSettings(spec: j['spec'] != false, plan: j['plan'] != false, budget: j['budget'] != false);

  @override
  bool operator ==(Object other) =>
      other is GateSettings && other.spec == spec && other.plan == plan && other.budget == budget;

  @override
  int get hashCode => Object.hash(spec, plan, budget);
}

/// What the engine needs to know about a project.
@immutable
class ProjectAgentSettings {
  const ProjectAgentSettings({
    this.autoPick = false,
    this.budget = const TokenBudget(),
    this.gates = const GateSettings(),
  });

  /// The principal engineer takes eligible Backlog issues by itself.
  final bool autoPick;
  final TokenBudget budget;
  final GateSettings gates;

  ProjectAgentSettings copyWith({bool? autoPick, TokenBudget? budget, GateSettings? gates}) =>
      ProjectAgentSettings(
        autoPick: autoPick ?? this.autoPick,
        budget: budget ?? this.budget,
        gates: gates ?? this.gates,
      );

  Map<String, Object?> toJson() => {'autoPick': autoPick, 'budget': budget.toJson(), 'gates': gates.toJson()};

  factory ProjectAgentSettings.fromJson(Map<String, Object?> j) => ProjectAgentSettings(
    autoPick: j['autoPick'] == true,
    budget: j['budget'] is Map<String, Object?>
        ? TokenBudget.fromJson(j['budget']! as Map<String, Object?>)
        : const TokenBudget(),
    gates: j['gates'] is Map<String, Object?>
        ? GateSettings.fromJson(j['gates']! as Map<String, Object?>)
        : const GateSettings(),
  );

  @override
  bool operator ==(Object other) =>
      other is ProjectAgentSettings &&
      other.autoPick == autoPick &&
      other.budget == budget &&
      other.gates == gates;

  @override
  int get hashCode => Object.hash(autoPick, budget, gates);
}

/// The written note one step leaves for the next. Steps never share
/// transcripts; this is all the next step sees of the one before.
enum HandoffKind { spec, plan, design, report, review }

/// Most tokens a handoff may hold.
const kMaxHandoffTokens = 800;

/// One task's journey through the workflow, saved after every transition so
/// a restart can pick it up.
@immutable
class AgentRun {
  const AgentRun({
    required this.id,
    required this.projectId,
    required this.title,
    required this.roleId,
    required this.step,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.repo,
    this.itemId,
    this.issueNumber,
    this.gate,
    this.size,
    this.isUi = false,
    this.withArchitect = false,
    this.sessionId,
    this.resumeSession = false,
    this.attempts = 0,
    this.escalated = false,
    this.reviewRounds = 0,
    this.usage = TokenUsage.zero,
    this.extraBudget = 0,
    this.diffLines,
    this.branch,
    this.prNumber,
    this.blockedReason,
    this.feedback,
    this.failures = const [],
    this.handoffs = const {},
  });

  final String id;
  final String projectId;
  final RepoRef? repo;

  /// The board item, once the issue exists.
  final String? itemId;
  final int? issueNumber;
  final String title;

  /// The role that owns the work (codes it). Triage or manual assignment sets it.
  final String roleId;
  final WorkflowStep step;
  final AgentRunStatus status;

  /// Set while [status] is [AgentRunStatus.waiting].
  final Gate? gate;
  final TaskSize? size;
  final bool isUi;
  final bool withArchitect;

  /// Claude Code session of the current step, for `--resume`.
  final String? sessionId;

  /// The next start of [step] continues [sessionId] instead of a fresh session.
  final bool resumeSession;

  /// Failed attempts in the current code → checks loop.
  final int attempts;

  /// The one escalation to a stronger model has been used.
  final bool escalated;
  final int reviewRounds;
  final TokenUsage usage;

  /// Tokens the user allowed beyond the project's per-task cap (gate 4).
  final int extraBudget;

  /// Size of the diff after coding; small diffs get a cheaper review.
  final int? diffLines;
  final String? branch;
  final int? prNumber;
  final String? blockedReason;

  /// The user's or reviewer's notes for the next attempt of [step].
  final String? feedback;

  /// Trimmed check failures for a fix attempt.
  final List<String> failures;
  final Map<HandoffKind, String> handoffs;

  AgentRun copyWith({
    RepoRef? repo,
    String? itemId,
    int? issueNumber,
    String? title,
    String? roleId,
    WorkflowStep? step,
    AgentRunStatus? status,
    Gate? gate,
    bool clearGate = false,
    TaskSize? size,
    bool? isUi,
    bool? withArchitect,
    String? sessionId,
    bool clearSession = false,
    bool? resumeSession,
    int? attempts,
    bool? escalated,
    int? reviewRounds,
    TokenUsage? usage,
    int? extraBudget,
    int? diffLines,
    String? branch,
    int? prNumber,
    String? blockedReason,
    bool clearBlockedReason = false,
    String? feedback,
    bool clearFeedback = false,
    List<String>? failures,
    Map<HandoffKind, String>? handoffs,
    DateTime? updatedAt,
  }) => AgentRun(
    id: id,
    projectId: projectId,
    repo: repo ?? this.repo,
    itemId: itemId ?? this.itemId,
    issueNumber: issueNumber ?? this.issueNumber,
    title: title ?? this.title,
    roleId: roleId ?? this.roleId,
    step: step ?? this.step,
    status: status ?? this.status,
    gate: clearGate ? null : (gate ?? this.gate),
    size: size ?? this.size,
    isUi: isUi ?? this.isUi,
    withArchitect: withArchitect ?? this.withArchitect,
    sessionId: clearSession ? null : (sessionId ?? this.sessionId),
    resumeSession: resumeSession ?? this.resumeSession,
    attempts: attempts ?? this.attempts,
    escalated: escalated ?? this.escalated,
    reviewRounds: reviewRounds ?? this.reviewRounds,
    usage: usage ?? this.usage,
    extraBudget: extraBudget ?? this.extraBudget,
    diffLines: diffLines ?? this.diffLines,
    branch: branch ?? this.branch,
    prNumber: prNumber ?? this.prNumber,
    blockedReason: clearBlockedReason ? null : (blockedReason ?? this.blockedReason),
    feedback: clearFeedback ? null : (feedback ?? this.feedback),
    failures: failures ?? this.failures,
    handoffs: handoffs ?? this.handoffs,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  final DateTime createdAt;
  final DateTime updatedAt;

  Map<String, Object?> toJson() => {
    'id': id,
    'projectId': projectId,
    'repo': repo?.fullName,
    'itemId': itemId,
    'issueNumber': issueNumber,
    'title': title,
    'roleId': roleId,
    'step': step.name,
    'status': status.name,
    'gate': gate?.name,
    'size': size?.name,
    'isUi': isUi,
    'withArchitect': withArchitect,
    'sessionId': sessionId,
    'resumeSession': resumeSession,
    'attempts': attempts,
    'escalated': escalated,
    'reviewRounds': reviewRounds,
    'usage': usage.toJson(),
    'extraBudget': extraBudget,
    'diffLines': diffLines,
    'branch': branch,
    'prNumber': prNumber,
    'blockedReason': blockedReason,
    'feedback': feedback,
    'failures': failures,
    'handoffs': {for (final e in handoffs.entries) e.key.name: e.value},
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  /// Throws [FormatException] when an id, the step or the status is unreadable.
  factory AgentRun.fromJson(Map<String, Object?> j) {
    final id = j['id'];
    final projectId = j['projectId'];
    final step = _enumByName(WorkflowStep.values, j['step']);
    final status = _enumByName(AgentRunStatus.values, j['status']);
    if (id is! String || projectId is! String || step == null || status == null) {
      throw const FormatException('AgentRun needs id, projectId, step and status');
    }
    final h = j['handoffs'];
    return AgentRun(
      id: id,
      projectId: projectId,
      repo: RepoRef.parse(j['repo'] as String?),
      itemId: j['itemId'] as String?,
      issueNumber: j['issueNumber'] as int?,
      title: j['title'] is String ? j['title']! as String : '',
      roleId: j['roleId'] is String ? j['roleId']! as String : 'principal',
      step: step,
      status: status,
      gate: _enumByName(Gate.values, j['gate']),
      size: TaskSize.parse(j['size']),
      isUi: j['isUi'] == true,
      withArchitect: j['withArchitect'] == true,
      sessionId: j['sessionId'] as String?,
      resumeSession: j['resumeSession'] == true,
      attempts: _int(j['attempts']),
      escalated: j['escalated'] == true,
      reviewRounds: _int(j['reviewRounds']),
      usage: j['usage'] is Map<String, Object?>
          ? TokenUsage.fromJson(j['usage']! as Map<String, Object?>)
          : TokenUsage.zero,
      extraBudget: _int(j['extraBudget']),
      diffLines: j['diffLines'] as int?,
      branch: j['branch'] as String?,
      prNumber: j['prNumber'] as int?,
      blockedReason: j['blockedReason'] as String?,
      feedback: j['feedback'] as String?,
      failures: _stringList(j['failures']),
      handoffs: h is Map
          ? {
              for (final e in h.entries)
                if (_enumByName(HandoffKind.values, e.key) case final k? when e.value is String)
                  k: e.value as String,
            }
          : const {},
      createdAt: _date(j['createdAt']),
      updatedAt: _date(j['updatedAt']),
    );
  }

  @override
  bool operator ==(Object other) => other is AgentRun && other.toJson().toString() == toJson().toString();

  @override
  int get hashCode => Object.hash(id, step, status, updatedAt);

  @override
  String toString() => 'AgentRun($id, ${step.name}/${status.name}${gate == null ? '' : ' @${gate!.name}'})';
}

/// One line of what a Claude Code run streams back (`--output-format stream-json`).
@immutable
sealed class RunEvent {
  const RunEvent();
}

/// Assistant text, shown live in the run drawer.
final class RunText extends RunEvent {
  const RunText(this.text);
  final String text;
}

/// The agent used a tool (read a file, ran a command …).
final class RunToolUse extends RunEvent {
  const RunToolUse(this.tool, {this.summary = ''});
  final String tool;
  final String summary;
}

/// Token use so far, reported during the run.
final class RunUsage extends RunEvent {
  const RunUsage(this.usage);
  final TokenUsage usage;
}

/// The run finished. [text] is the final answer (the handoff).
final class RunResult extends RunEvent {
  const RunResult({required this.text, required this.sessionId, required this.usage, this.isError = false});
  final String text;
  final String sessionId;
  final TokenUsage usage;
  final bool isError;
}

/// The run could not start or crashed.
final class RunError extends RunEvent {
  const RunError(this.message, {this.rateLimited = false});
  final String message;
  final bool rateLimited;
}

/// What a run log line is.
enum RunLogKind { text, tool, error, info }

/// One line of a run's live output.
@immutable
class RunLogLine {
  const RunLogLine({required this.kind, required this.body, required this.at});
  final RunLogKind kind;
  final String body;
  final DateTime at;

  @override
  bool operator ==(Object other) =>
      other is RunLogLine && other.kind == kind && other.body == body && other.at == at;

  @override
  int get hashCode => Object.hash(kind, body, at);
}

/// How many log lines are kept per run.
const kKeepRunLogLines = 400;

/// What `claude` on this machine is.
@immutable
class CliInfo {
  const CliInfo({required this.path, required this.version, required this.signedIn});
  final String path;
  final String version;
  final bool signedIn;
}

/// Everything needed to start one CLI run for one step.
@immutable
class AgentInvocation {
  const AgentInvocation({
    required this.runId,
    required this.step,
    required this.roleId,
    required this.model,
    required this.systemPrefix,
    required this.prompt,
    required this.allowedTools,
    required this.maxTurns,
    this.workingDirectory,
    this.resumeSessionId,
  });

  final String runId;
  final WorkflowStep step;
  final String roleId;
  final ModelTier model;

  /// Role prompt + project rules: identical across a role's tasks, so it caches.
  final String systemPrefix;

  /// The task-specific part: handoff, failures, feedback, lessons.
  final String prompt;
  final List<String> allowedTools;
  final int maxTurns;
  final String? workingDirectory;
  final String? resumeSessionId;
}

/// A short structured request to the local model (JSON out).
@immutable
class LocalPrompt {
  const LocalPrompt({required this.system, required this.user, this.maxOutputTokens = 512});
  final String system;
  final String user;
  final int maxOutputTokens;
}

/// Lessons are kept active, pinned (always first) or archived (never used).
enum LessonStatus { active, pinned, archived }

/// What made a lesson.
enum LessonSource { failedChecks, principalReview, prComment, userRejection, revertedCommit }

/// A short rule learned from a mistake, put into later prompts that match.
@immutable
class Lesson {
  const Lesson({
    required this.id,
    required this.rule,
    required this.source,
    required this.evidence,
    required this.createdAt,
    this.projectId,
    this.roleId,
    this.tags = const [],
    this.hits = 1,
    this.hitProjects = const {},
    this.lastUsedAt,
    this.status = LessonStatus.active,
    this.userEdited = false,
  });

  final String id;

  /// Null: applies to every project (promoted).
  final String? projectId;

  /// Null: applies to every role.
  final String? roleId;
  final List<String> tags;

  /// The rule itself, at most [kMaxLessonWords] words.
  final String rule;
  final LessonSource source;

  /// Where it came from, e.g. `PR #71 review`.
  final String evidence;

  /// Times the same mistake was seen.
  final int hits;
  final Set<String> hitProjects;
  final DateTime createdAt;
  final DateTime? lastUsedAt;
  final LessonStatus status;

  /// Edited by the user: never rewritten automatically.
  final bool userEdited;

  Lesson copyWith({
    String? projectId,
    bool clearProject = false,
    String? rule,
    List<String>? tags,
    int? hits,
    Set<String>? hitProjects,
    DateTime? lastUsedAt,
    LessonStatus? status,
    bool? userEdited,
    String? evidence,
  }) => Lesson(
    id: id,
    projectId: clearProject ? null : (projectId ?? this.projectId),
    roleId: roleId,
    tags: tags ?? this.tags,
    rule: rule ?? this.rule,
    source: source,
    evidence: evidence ?? this.evidence,
    hits: hits ?? this.hits,
    hitProjects: hitProjects ?? this.hitProjects,
    createdAt: createdAt,
    lastUsedAt: lastUsedAt ?? this.lastUsedAt,
    status: status ?? this.status,
    userEdited: userEdited ?? this.userEdited,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'projectId': projectId,
    'roleId': roleId,
    'tags': tags,
    'rule': rule,
    'source': source.name,
    'evidence': evidence,
    'hits': hits,
    'hitProjects': hitProjects.toList()..sort(),
    'createdAt': createdAt.toUtc().toIso8601String(),
    'lastUsedAt': lastUsedAt?.toUtc().toIso8601String(),
    'status': status.name,
    'userEdited': userEdited,
  };

  /// Throws [FormatException] when the id or rule is missing.
  factory Lesson.fromJson(Map<String, Object?> j) {
    final id = j['id'];
    final rule = j['rule'];
    if (id is! String || rule is! String || rule.isEmpty) {
      throw const FormatException('Lesson needs an id and a rule');
    }
    return Lesson(
      id: id,
      projectId: j['projectId'] as String?,
      roleId: j['roleId'] as String?,
      tags: _stringList(j['tags']),
      rule: rule,
      source: _enumByName(LessonSource.values, j['source']) ?? LessonSource.failedChecks,
      evidence: j['evidence'] is String ? j['evidence']! as String : '',
      hits: j['hits'] is int ? j['hits']! as int : 1,
      hitProjects: _stringList(j['hitProjects']).toSet(),
      createdAt: _date(j['createdAt']),
      lastUsedAt: j['lastUsedAt'] == null ? null : _date(j['lastUsedAt']),
      status: _enumByName(LessonStatus.values, j['status']) ?? LessonStatus.active,
      userEdited: j['userEdited'] == true,
    );
  }

  @override
  bool operator ==(Object other) => other is Lesson && other.toJson().toString() == toJson().toString();

  @override
  int get hashCode => Object.hash(id, rule, hits, status);

  @override
  String toString() => 'Lesson($id: $rule)';
}

/// Longest a lesson's rule may be, in words.
const kMaxLessonWords = 40;

/// Which lessons a prompt wants.
@immutable
class LessonQuery {
  const LessonQuery({required this.projectId, required this.roleId, this.terms = const []});
  final String projectId;
  final String roleId;

  /// Words from the task title, labels and changed file paths.
  final List<String> terms;
}

/// A task's git worktree.
@immutable
class Worktree {
  const Worktree({required this.repo, required this.path, required this.branch});
  final RepoRef repo;
  final String path;
  final String branch;
}

/// What the repo's checks said.
@immutable
class CheckReport {
  const CheckReport({required this.passed, this.failures = const [], this.diffLines = 0});
  final bool passed;

  /// Trimmed failure lines (see `trimFailures`), empty when [passed].
  final List<String> failures;
  final int diffLines;
}

/// A chat: the user with the requirement engineer, or a task's thread where
/// agents talk to each other (and the user can join).
enum ThreadKind { requirement, task }

@immutable
class AgentThread {
  const AgentThread({
    required this.id,
    required this.projectId,
    required this.kind,
    required this.title,
    required this.updatedAt,
    this.runId,
    this.issueNumber,
    this.participants = const [],
    this.needsYou = false,
  });

  final String id;
  final String projectId;
  final ThreadKind kind;
  final String title;
  final String? runId;
  final int? issueNumber;

  /// Role ids that have posted.
  final List<String> participants;
  final bool needsYou;
  final DateTime updatedAt;

  AgentThread copyWith({
    String? runId,
    int? issueNumber,
    List<String>? participants,
    bool? needsYou,
    DateTime? updatedAt,
  }) => AgentThread(
    id: id,
    projectId: projectId,
    kind: kind,
    title: title,
    runId: runId ?? this.runId,
    issueNumber: issueNumber ?? this.issueNumber,
    participants: participants ?? this.participants,
    needsYou: needsYou ?? this.needsYou,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}

/// What a message carries besides its text.
enum MessageKind {
  text,

  /// A step's handoff (spec, plan …) shown as a card.
  handoff,

  /// A thin system line: "Issue #93 created", "Lesson saved …".
  event,
}

/// One message in a thread. [from] is a role id, or [kUserAuthor] for the user.
@immutable
class AgentMessage {
  const AgentMessage({
    required this.id,
    required this.threadId,
    required this.from,
    required this.text,
    required this.createdAt,
    this.to,
    this.kind = MessageKind.text,
    this.handoff,
  });

  final String id;
  final String threadId;
  final String from;

  /// The role this is addressed to (agent → agent, or an @mention).
  final String? to;
  final String text;
  final MessageKind kind;
  final HandoffKind? handoff;
  final DateTime createdAt;

  bool get isFromUser => from == kUserAuthor;

  Map<String, Object?> toJson() => {
    'id': id,
    'threadId': threadId,
    'from': from,
    'to': to,
    'text': text,
    'kind': kind.name,
    'handoff': handoff?.name,
    'createdAt': createdAt.toUtc().toIso8601String(),
  };

  factory AgentMessage.fromJson(Map<String, Object?> j) {
    final id = j['id'];
    final threadId = j['threadId'];
    final from = j['from'];
    if (id is! String || threadId is! String || from is! String) {
      throw const FormatException('AgentMessage needs id, threadId and from');
    }
    return AgentMessage(
      id: id,
      threadId: threadId,
      from: from,
      to: j['to'] as String?,
      text: j['text'] is String ? j['text']! as String : '',
      kind: _enumByName(MessageKind.values, j['kind']) ?? MessageKind.text,
      handoff: _enumByName(HandoffKind.values, j['handoff']),
      createdAt: _date(j['createdAt']),
    );
  }
}

/// [AgentMessage.from] for messages the user wrote.
const kUserAuthor = 'you';

T? _enumByName<T extends Enum>(List<T> values, Object? name) =>
    name is String ? values.where((v) => v.name == name).firstOrNull : null;

int _int(Object? v) => v is int ? v : 0;

List<String> _stringList(Object? v) => v is List ? v.whereType<String>().toList() : const [];

DateTime _date(Object? v) {
  final parsed = v is String ? DateTime.tryParse(v) : null;
  return parsed?.toLocal() ?? DateTime.fromMillisecondsSinceEpoch(0);
}
