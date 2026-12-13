import 'dart:async';

import 'package:logging/logging.dart';
import 'package:workpulse_core/workpulse_core.dart';

import 'agent_step_runner.dart';
import 'lesson_capture.dart';

/// Labels that let auto-pick take a Backlog issue.
const kPickLabels = {'spec:approved', 'agent-ok'};

/// The run loop (one per app):
/// - picks Backlog issues labelled [kPickLabels] in projects with auto-pick on,
///   and starts that project's runs that were waiting for an agent;
/// - triages them on the local model (or Haiku), then runs each queued step
///   through [AgentStepRunner] (plan, design, code, checks, QA, review);
/// - carries out the engine's effects: pushes the branch and opens the PR
///   (`Closes #n`), merges only after the user approved, records lessons,
///   notifies, removes worktrees;
/// - writes handoffs and events to the task's chat thread, delivers the
///   user's @mentions to the named agent, and moves the board card.
class AgentScheduler implements AgentLoop {
  AgentScheduler({
    required AgentRunRepo runs,
    required AgentChatRepo chats,
    required GitHubBoardRepo board,
    required AgentStepRunner steps,
    required AgentWorkspace workspace,
    required AgentPublisher publisher,
    required LocalModel localModel,
    required LessonCapture lessons,
    required LessonStore lessonStore,
    required Future<void> Function(AppNotification notification) notify,
    required ProjectAgentSettings Function(String projectId) settingsFor,
    required Iterable<String> Function() autoPickProjects,
    required bool Function() enabled,
    WorkflowEngine engine = const WorkflowEngine(),
    DateTime Function()? clock,
    this.idle = const Duration(seconds: 30),
    this.maxInFlight = 2,
  }) : _runs = runs,
       _chats = chats,
       _board = board,
       _steps = steps,
       _workspace = workspace,
       _publisher = publisher,
       _local = localModel,
       _capture = lessons,
       _lessons = lessonStore,
       _notify = notify,
       _settingsFor = settingsFor,
       _autoPick = autoPickProjects,
       _enabled = enabled,
       _engine = engine,
       _clock = clock ?? DateTime.now;

  final AgentRunRepo _runs;
  final AgentChatRepo _chats;
  final GitHubBoardRepo _board;
  final AgentStepRunner _steps;
  final AgentWorkspace _workspace;
  final AgentPublisher _publisher;
  final LocalModel _local;
  final LessonCapture _capture;
  final LessonStore _lessons;
  final Future<void> Function(AppNotification) _notify;
  final ProjectAgentSettings Function(String) _settingsFor;
  final Iterable<String> Function() _autoPick;
  final bool Function() _enabled;
  final WorkflowEngine _engine;
  final DateTime Function() _clock;

  /// How often to look for work when nothing pokes the loop.
  final Duration idle;

  /// Steps running at once (coding steps are further limited by the governor).
  final int maxInFlight;

  static final _log = Logger('agents.loop');

  final _pending = <String, Future<void>>{};
  final _notBefore = <String, DateTime>{};
  final _notesSeen = <String, DateTime>{};
  final _dayCapNotified = <String>{};
  final _subs = <StreamSubscription<Object?>>[];
  Timer? _timer;
  Future<void>? _ticking;
  var _again = false;
  var _disposed = false;
  var _seq = 0;

  /// Starts listening: run changes, board changes and an idle timer poke the loop.
  void start() {
    _subs
      ..add(_runs.watchActive().listen((_) => poke(), onError: (Object _) {}))
      ..add(_board.changes().listen((_) => poke(), onError: (Object _) {}));
    _timer = Timer.periodic(idle, (_) => poke());
    poke();
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    for (final s in _subs) {
      unawaited(s.cancel());
    }
  }

  @override
  void poke() {
    if (!_disposed) unawaited(tick());
  }

  /// One pass: pick new issues, start queued steps. Overlapping calls fold
  /// into one more pass; the returned future completes when the passes do.
  Future<void> tick() {
    if (_ticking case final running?) {
      _again = true;
      return running;
    }
    return _ticking = _passes().whenComplete(() => _ticking = null);
  }

  Future<void> _passes() async {
    try {
      do {
        _again = false;
        await _pass();
      } while (_again && !_disposed);
    } on Object catch (e, st) {
      _log.warning('agent loop pass failed', e, st);
    }
  }

  /// Runs passes until nothing is running and nothing new starts (tests).
  Future<void> drain({int maxPasses = 200}) async {
    for (var i = 0; i < maxPasses; i++) {
      await tick();
      if (_pending.isEmpty) return;
      await Future.wait(_pending.values.toList());
    }
  }

  Future<void> _pass() async {
    if (_disposed || !_enabled()) return;
    await _pick();
    final now = _clock();
    final queued = (await _runs.watchActive().first).where((r) => r.status == AgentRunStatus.queued).toList()
      ..sort((a, b) => a.updatedAt.compareTo(b.updatedAt));
    for (final r in queued) {
      if (_pending.length >= maxInFlight) break;
      if (_pending.containsKey(r.id)) continue;
      if (_notBefore[r.id] case final t? when t.isAfter(now)) continue;
      _pending[r.id] = _dispatch(r)
          .catchError((Object e, StackTrace st) {
            _log.warning('step of ${r.id} failed', e, st);
          })
          .whenComplete(() {
            _pending.remove(r.id);
            poke();
          });
    }
  }

  // --- picking -------------------------------------------------------------------

  Future<void> _pick() async {
    final projects = _autoPick().toList();
    if (projects.isEmpty) return;
    final active = await _runs.watchActive().first;
    for (final projectId in projects) {
      final settings = _settingsFor(projectId);
      if (!settings.autoPick) continue;
      final board = await _board.watchBoard(projectId).first;
      for (final run in active) {
        if (run.projectId == projectId && run.status == AgentRunStatus.unassigned) {
          await _startWaiting(run, board, settings);
        }
      }
      final backlog = backlogColumn(board);
      if (backlog == null) continue;
      for (final item in board.items) {
        final n = item.number;
        if (n == null || item.statusOptionId != backlog.id) continue;
        if (!item.labels.any(kPickLabels.contains)) continue;
        if (active.any((r) => r.projectId == projectId && r.issueNumber == n)) continue;
        final id = 'run-$projectId-$n';
        if (await _runs.byId(id) != null) continue;
        final now = _clock();
        final run = _engine
            .startFromIssue(
              id: id,
              projectId: projectId,
              title: item.title,
              issueNumber: n,
              itemId: item.id,
              roleId: roleFromLabels(item.labels),
              settings: settings,
              now: now,
            )
            .copyWith(repo: item.repo ?? board.repo);
        await _runs.save(run);
        final thread = await _threadFor(run);
        if (thread != null) await _event(thread, 'Picked #$n from ${backlog.name}');
      }
    }
  }

  /// Queues a run that waited for an agent, unless its card is gone or done.
  Future<void> _startWaiting(AgentRun run, Board board, ProjectAgentSettings settings) async {
    final item = board.items.where((i) => i.id == run.itemId || i.number == run.issueNumber).firstOrNull;
    if (item == null) return;
    final column = board.columns.where((c) => c.id == item.statusOptionId).firstOrNull;
    if (column?.name.toLowerCase() == 'done') return;
    final role = roleFromLabels(item.labels);
    final t = _engine.next(
      run,
      role == null ? const AutoPicked() : AssignedManually(role),
      settings,
      _clock(),
    );
    if (t.run.status == run.status) return;
    await _runs.save(t.run);
    final thread = await _threadFor(t.run);
    if (thread != null) await _event(thread, 'Auto-pick started #${run.issueNumber}');
    await handle(run, t);
  }

  // --- steps ---------------------------------------------------------------------

  Future<void> _dispatch(AgentRun queued) async {
    var run = queued;
    final now = _clock();
    if (run.repo == null || run.itemId == null) {
      final board = await _board.watchBoard(run.projectId).first;
      final item = board.items.where((i) => i.number == run.issueNumber).firstOrNull;
      run = run.copyWith(repo: run.repo ?? item?.repo ?? board.repo, itemId: run.itemId ?? item?.id);
      await _runs.save(run);
    }
    final settings = _settingsFor(run.projectId);

    // The daily cap: wait (and say so once a day per project).
    final used = await _runs.usedOn(run.projectId, now);
    if (dayRemaining(settings.budget, used) <= 0) {
      _notBefore[run.id] = now.add(const Duration(minutes: 30));
      final key = '${run.projectId}@${now.year}-${now.month}-${now.day}';
      if (_dayCapNotified.add(key)) {
        await _runs.log(run.id, RunLogKind.info, "Paused: today's token budget for this project is used up");
        await _notifyUser(run, "Agents paused: today's token budget is used up", 'They carry on tomorrow.');
      }
      return;
    }

    switch (run.step) {
      case WorkflowStep.triage:
        return _triage(run, settings);
      case WorkflowStep.prOpen:
        return _openPr(run);
      default:
        final role = _engine.planFor(run).roleId;
        final out = await _steps.runStep(
          run,
          handoff: run.step == WorkflowStep.review ? await _reviewHandoff(run) : null,
          notes: role == null ? null : await _notesFor(run, role),
        );
        if (out.retryAfter case final wait?) _notBefore[run.id] = _clock().add(wait);
        await handle(run, out.transition);
    }
  }

  static const _triagePrompt =
      'You are the principal engineer triaging an issue. Pick who codes it: "dev" (full-stack), '
      '"uiux" (mostly UI) or "ops" (CI, Docker, release). Size it S, M, L or XL. '
      'Reply as JSON: {"role": "dev", "size": "M", "ui": false}.';

  Future<void> _triage(AgentRun run, ProjectAgentSettings settings) async {
    final started = _engine.next(run, const StepStarted(), settings, _clock()).run;
    final board = await _board.watchBoard(run.projectId).first;
    final item = board.items.where((i) => i.id == run.itemId || i.number == run.issueNumber).firstOrNull;
    await _runs.log(run.id, RunLogKind.info, 'Triage on the local model');
    final reply = await _local.json(
      LocalPrompt(
        system: _triagePrompt,
        user: [
          'Title: ${run.title}',
          if (item != null && item.labels.isNotEmpty) 'Labels: ${item.labels.join(', ')}',
          if (item != null && item.body.isNotEmpty)
            item.body.length > 3000 ? item.body.substring(0, 3000) : item.body,
        ].join('\n'),
        maxOutputTokens: 64,
      ),
    );
    final EngineEvent event = switch (reply) {
      Ok(:final value) => StepSucceeded(
        roleId: value['role'] is String ? value['role']! as String : null,
        size: TaskSize.values.where((s) => s.name == '${value['size']}'.toLowerCase()).firstOrNull,
        isUi: value['ui'] is bool ? value['ui']! as bool : null,
      ),
      Err(:final error) => StepFailed('Triage failed: ${error.message}'),
    };
    final t = _engine.next(started, event, settings, _clock());
    await _runs.save(t.run);
    await handle(run, t);
  }

  /// The review reads the diff, the check result, the plan and the lessons the
  /// coder was given: never the coder's transcript.
  Future<String> _reviewHandoff(AgentRun run) async {
    var diff = '(no diff)';
    if (run.repo != null && run.branch != null) {
      final wt = await _workspace.open(run.repo!, run.branch!);
      if (wt case Ok(:final value)) {
        if (await _workspace.diff(value) case Ok(value: final d) when d.trim().isNotEmpty) diff = d;
      }
    }
    final given = await _lessons.relevant(
      LessonQuery(projectId: run.projectId, roleId: run.roleId, terms: [run.title]),
    );
    return [
      if (run.handoffs[HandoffKind.plan] case final p?) '## Plan\n$p',
      if (run.handoffs[HandoffKind.report] case final r?) '## Report\n$r',
      '## Checks\nAll checks pass${run.diffLines == null ? '' : ' (${run.diffLines} lines changed)'}.',
      '## Diff\n```diff\n$diff\n```',
      if (given.isNotEmpty) '## Lessons the coder was given\n${given.map((l) => '- ${l.rule}').join('\n')}',
      'Review the diff against the plan and the acceptance criteria, and check each lesson was followed. '
          'Start your reply with `VERDICT: APPROVE` or `VERDICT: CHANGES`, then at most 10 short notes.',
    ].join('\n\n');
  }

  /// The user's messages in the task thread since the agent's last step,
  /// addressed to [roleId] (an @mention) or to nobody in particular.
  Future<String?> _notesFor(AgentRun run, String roleId) async {
    final thread = await _threadFor(run, create: false);
    if (thread == null) return null;
    final since = _notesSeen[run.id] ?? run.createdAt;
    final msgs = await _chats.watchMessages(thread.id).first;
    final notes = [
      for (final m in msgs)
        if (m.isFromUser && m.createdAt.isAfter(since) && (m.to == null || m.to == roleId)) m.text,
    ];
    _notesSeen[run.id] = _clock();
    return notes.isEmpty ? null : notes.join('\n');
  }

  // --- effects, chat, board --------------------------------------------------------

  @override
  Future<void> handle(AgentRun before, Transition transition) async {
    final run = transition.run;
    final thread = await _threadFor(run);
    if (thread != null) {
      final from = _engine.planFor(before).roleId ?? before.roleId;
      final to = _engine.planFor(run).roleId;
      for (final e in run.handoffs.entries) {
        if (before.handoffs[e.key] == e.value) continue;
        await _post(thread, from: from, to: to, text: e.value, kind: MessageKind.handoff, handoff: e.key);
      }
      if (run.status == AgentRunStatus.waiting &&
          (before.status != AgentRunStatus.waiting || before.gate != run.gate)) {
        await _event(thread, switch (run.gate) {
          Gate.plan => 'The plan is waiting for your approval',
          Gate.merge => 'PR #${run.prNumber} is ready: review and merge it',
          Gate.budget => 'This task used its token budget: add more or stop it',
          Gate.spec || null => 'Waiting for you',
        });
        await _chats.flag(thread.id);
      }
      if (run.status == AgentRunStatus.blocked && before.status != AgentRunStatus.blocked) {
        await _event(thread, 'Blocked: ${run.blockedReason ?? 'see the run'}');
        await _chats.flag(thread.id);
      }
    }
    await _moveCard(before, run);
    for (final effect in transition.effects) {
      await _effect(run, effect, thread);
    }
    poke();
  }

  Future<void> _effect(AgentRun run, EngineEffect effect, AgentThread? thread) async {
    switch (effect) {
      case Notify(:final message):
        await _notifyUser(run, message, run.title);
      case RecordLesson(:final source, :final evidence, :final roleId):
        final lesson = await _capture.capture(
          source: source,
          evidence: evidence,
          projectId: run.projectId,
          roleId: roleId,
          label: run.issueNumber == null ? run.title : '#${run.issueNumber} ${source.name}',
        );
        if (lesson != null && thread != null) await _event(thread, 'Lesson saved: ${lesson.rule}');
      case PushAndOpenPr():
        await _openPr(run);
      case MergePr(:final prNumber):
        await _merge(run, prNumber);
      case CleanupWorktree():
        if (run.repo != null && run.branch != null) {
          await _workspace.remove(Worktree(repo: run.repo!, path: '', branch: run.branch!));
        }
      case CreateIssue():
        break; // the requirement chat creates the issue itself
    }
  }

  Future<void> _openPr(AgentRun run) async {
    final repo = run.repo;
    final branch = run.branch;
    final issue = run.issueNumber;
    if (repo == null || branch == null || issue == null) {
      return _blockRun(run, 'Nothing to open a PR from (no branch)');
    }
    final wt = await _workspace.open(repo, branch);
    if (wt case Err(:final error)) return _blockRun(run, error.message);
    final body = [
      'Closes #$issue',
      if (run.handoffs[HandoffKind.plan] case final p?) '### Plan\n$p',
      if (run.handoffs[HandoffKind.review] case final r?) '### Review\n$r',
      '_Opened by WorkPulse agents. Agents never merge: review it, then merge it in WorkPulse or on GitHub._',
    ].join('\n\n');
    final pr = await _publisher.openPr((wt as Ok<Worktree, AppFailure>).value, title: run.title, body: body);
    switch (pr) {
      case Ok(:final value):
        final t = _engine.next(run, PrOpened(value, branch: branch), _settingsFor(run.projectId), _clock());
        await _runs.save(t.run);
        await handle(run, t);
      case Err(:final error):
        await _blockRun(run, "Couldn't open the PR: ${error.message}");
    }
  }

  Future<void> _merge(AgentRun run, int prNumber) async {
    final repo = run.repo;
    final r = repo == null
        ? const Err<void, AppFailure>(NotFoundFailure('no repo'))
        : await _publisher.merge(repo, prNumber);
    switch (r) {
      case Ok():
        final t = _engine.next(run, const PrMerged(), _settingsFor(run.projectId), _clock());
        await _runs.save(t.run);
        await handle(run, t);
      case Err(:final error):
        // Back to the merge gate: the user can merge on GitHub or retry.
        await _runs.save(run.copyWith(status: AgentRunStatus.waiting, gate: Gate.merge, updatedAt: _clock()));
        await _notifyUser(run, "Couldn't merge PR #$prNumber", error.message);
    }
  }

  Future<void> _blockRun(AgentRun run, String reason) async {
    final blocked = run.copyWith(status: AgentRunStatus.blocked, blockedReason: reason, updatedAt: _clock());
    await _runs.save(blocked);
    await handle(run, Transition(blocked, [Notify('“${run.title}” is blocked: $reason')]));
  }

  /// Where the card belongs for [run], by column name; null: leave it.
  static String? cardColumn(AgentRun run) {
    if (run.status == AgentRunStatus.blocked) return 'blocked';
    if (run.status == AgentRunStatus.unassigned) return null;
    return switch (run.step) {
      WorkflowStep.plan ||
      WorkflowStep.design ||
      WorkflowStep.code ||
      WorkflowStep.checks ||
      WorkflowStep.qa ||
      WorkflowStep.review => 'in progress',
      WorkflowStep.prOpen => 'in review',
      _ => null,
    };
  }

  Future<void> _moveCard(AgentRun before, AgentRun run) async {
    final want = cardColumn(run);
    if (want == null || want == cardColumn(before)) return;
    final itemId = run.itemId;
    if (itemId == null) return;
    final board = await _board.watchBoard(run.projectId).first;
    final column = board.columns.where((c) => c.name.toLowerCase() == want).firstOrNull;
    final item = board.items.where((i) => i.id == itemId).firstOrNull;
    if (column == null || item == null || item.statusOptionId == column.id) return;
    await _board.moveItem(run.projectId, itemId, column.id);
  }

  Future<AgentThread?> _threadFor(AgentRun run, {bool create = true}) async {
    final threads = await _chats.watchThreads(projectId: run.projectId).first;
    final found = threads.where((t) => t.kind == ThreadKind.task && t.runId == run.id).firstOrNull;
    if (found != null || !create || run.issueNumber == null) return found;
    final t = AgentThread(
      id: 'thread-${run.id}',
      projectId: run.projectId,
      kind: ThreadKind.task,
      title: run.title,
      runId: run.id,
      issueNumber: run.issueNumber,
      updatedAt: _clock(),
    );
    return switch (await _chats.createThread(t)) {
      Ok(:final value) => value,
      Err() => null,
    };
  }

  Future<void> _post(
    AgentThread thread, {
    required String from,
    required String text,
    String? to,
    MessageKind kind = MessageKind.text,
    HandoffKind? handoff,
  }) => _chats.post(
    AgentMessage(
      id: 'msg-${_clock().microsecondsSinceEpoch}-${_seq++}',
      threadId: thread.id,
      from: from,
      to: to == from ? null : to,
      text: text,
      kind: kind,
      handoff: handoff,
      createdAt: _clock(),
    ),
  );

  Future<void> _event(AgentThread thread, String text) =>
      _post(thread, from: 'system', text: text, kind: MessageKind.event);

  Future<void> _notifyUser(AgentRun run, String title, String body) async {
    try {
      await _notify(
        AppNotification(
          id: 'agents-${run.id}-${_clock().microsecondsSinceEpoch}-${_seq++}',
          category: NotificationCategory.board,
          title: title,
          body: body,
          at: _clock(),
          projectId: run.projectId,
          subject: run.id,
        ),
      );
    } on Object catch (e) {
      _log.info('notification failed: $e');
    }
  }
}

/// The board's first column, where new issues and approved specs land.
BoardColumn? backlogColumn(Board board) {
  if (board.columns.isEmpty) return null;
  final sorted = [...board.columns]..sort((a, b) => a.position.compareTo(b.position));
  return sorted.firstWhere((c) => c.name.toLowerCase() == 'backlog', orElse: () => sorted.first);
}
