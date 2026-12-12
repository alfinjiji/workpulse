import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/app_settings.dart';
import '../../../core/providers.dart';
import '../../board/presentation/board_controller.dart';
import 'agents_controller.dart';

// The requirement chat (#93): the user describes a feature, the requirement
// engineer asks and writes the spec, the user approves and the issue lands
// in Backlog labelled `spec:approved`. On fakes the engineer is
// [FakeAgentRuntime]'s scripted reply; #94 swaps in Claude Code.

/// The requirement chat the page shows; null starts a new one.
class RequirementThread extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? id) => state = id;
}

final requirementThreadProvider = NotifierProvider<RequirementThread, String?>(RequirementThread.new);

@immutable
class RequirementState {
  const RequirementState({this.busyThread, this.errorThread, this.error});

  /// The thread waiting for a reply, or creating its issue.
  final String? busyThread;

  /// The thread whose last reply or approval failed, with why.
  final String? errorThread;
  final String? error;

  bool get busy => busyThread != null;
}

/// What a requirement chat's messages add up to.
@immutable
class RequirementChat {
  const RequirementChat._({
    required this.spec,
    required this.previous,
    required this.version,
    required this.lastReply,
    required this.questions,
    required this.answered,
    required this.awaitingReply,
  });

  factory RequirementChat.of(List<AgentMessage> messages) {
    final specs = [
      for (final m in messages)
        if (m.handoff == HandoffKind.spec) m,
    ];
    SpecDraft draft(AgentMessage m) => SpecDraft.parse(splitReply(m.text).spec ?? m.text);
    final lastAt = messages.lastIndexWhere((m) => !m.isFromUser && m.kind != MessageKind.event);
    final reply = lastAt < 0 ? null : messages[lastAt];
    return RequirementChat._(
      spec: specs.isEmpty ? null : draft(specs.last),
      previous: specs.length < 2 ? null : draft(specs[specs.length - 2]),
      version: specs.length,
      lastReply: reply,
      questions: reply == null ? const [] : parseQuestions(splitReply(reply.text).chat).questions,
      answered: messages.skip(lastAt + 1).any((m) => m.isFromUser),
      awaitingReply: messages.isNotEmpty && messages.last.isFromUser,
    );
  }

  /// The latest draft, and the one before it.
  final SpecDraft? spec;
  final SpecDraft? previous;

  /// How many drafts there have been.
  final int version;

  /// The requirement engineer's latest reply, and the questions it asks.
  final AgentMessage? lastReply;
  final List<AgentQuestion> questions;

  /// The user wrote something after [lastReply].
  final bool answered;

  /// The newest message is the user's.
  final bool awaitingReply;

  /// Nothing left to ask and the spec has all it needs.
  bool get ready => questions.isEmpty && (spec?.isComplete ?? false);
}

/// The latest spec in a thread's messages.
String? latestSpec(List<AgentMessage> messages) {
  for (final m in messages.reversed) {
    if (m.handoff == HandoffKind.spec) return splitReply(m.text).spec ?? m.text;
  }
  return null;
}

class RequirementController extends Notifier<RequirementState> {
  @override
  RequirementState build() => const RequirementState();

  AgentChatRepo get _chat => ref.read(agentChatRepoProvider);

  /// The project new requirements go to: the selected one (its board's repo).
  String _projectId() {
    final selected = ref.read(selectedProjectProvider);
    final projects = ref.read(projectsProvider).value ?? const <Project>[];
    return ProjectGroup.find(projects, selected)?.primary.id ?? selected;
  }

  Future<AgentThread?> _thread(String? id) async =>
      id == null ? null : (await _chat.watchThreads().first).where((t) => t.id == id).firstOrNull;

  Future<String> _ensureThread(String firstLine) async {
    final id = ref.read(requirementThreadProvider);
    if (id != null) return id;
    final now = DateTime.now();
    final thread = AgentThread(
      id: 'req-${now.microsecondsSinceEpoch}',
      projectId: _projectId(),
      kind: ThreadKind.requirement,
      title: firstLine.length > 60 ? '${firstLine.substring(0, 60)}…' : firstLine,
      participants: const ['req'],
      updatedAt: now,
    );
    await _chat.createThread(thread);
    ref.read(requirementThreadProvider.notifier).select(thread.id);
    return thread.id;
  }

  /// Posts the user's message and gets the requirement engineer's reply.
  Future<void> send(String text) async {
    final message = text.trim();
    if (message.isEmpty || state.busy) return;
    state = RequirementState(busyThread: ref.read(requirementThreadProvider) ?? '');
    try {
      final threadId = await _ensureThread(message.split('\n').first);
      if (!ref.mounted) return;
      state = RequirementState(busyThread: threadId);
      await _chat.post(
        AgentMessage(
          id: 'msg-${DateTime.now().microsecondsSinceEpoch}',
          threadId: threadId,
          from: kUserAuthor,
          text: message,
          createdAt: DateTime.now(),
        ),
      );
      await _reply(threadId);
    } finally {
      if (ref.mounted) state = RequirementState(errorThread: state.errorThread, error: state.error);
    }
  }

  /// Asks again for the reply that failed, without posting the message twice.
  Future<void> retry() async {
    final threadId = ref.read(requirementThreadProvider);
    if (threadId == null || state.busy) return;
    state = RequirementState(busyThread: threadId);
    try {
      await _reply(threadId);
    } finally {
      if (ref.mounted) state = RequirementState(errorThread: state.errorThread, error: state.error);
    }
  }

  void _fail(String threadId, String error) =>
      state = RequirementState(busyThread: state.busyThread, errorThread: threadId, error: error);

  Future<void> _reply(String threadId) async {
    final history = await _chat.watchMessages(threadId).first;
    final settings = ref.read(appSettingsProvider);
    // Only the newest draft is sent back; older ones would just cost tokens.
    final newest = history.lastIndexWhere((m) => m.handoff == HandoffKind.spec);
    final invocation = AgentInvocation(
      runId: threadId,
      step: WorkflowStep.spec,
      roleId: requirementEngineer.id,
      model: settings.modelFor(requirementEngineer),
      systemPrefix: kRequirementChatPrompt,
      prompt: [
        for (final (i, m) in history.indexed)
          if (m.kind != MessageKind.event)
            '${m.isFromUser ? 'User' : 'Requirement engineer'}: '
                '${m.handoff == HandoffKind.spec && i != newest ? splitReply(m.text).chat : m.text}',
      ].join('\n'),
      allowedTools: requirementEngineer.allowedTools,
      maxTurns: requirementEngineer.maxTurns,
    );
    RunResult? result;
    String? error;
    await for (final e in ref.read(agentRuntimeProvider).run(invocation)) {
      if (e is RunResult) result = e;
      if (e is RunError) error = e.message;
    }
    if (!ref.mounted) return;
    if (result == null || result.isError) {
      _fail(threadId, error ?? "The requirement engineer didn't answer.");
      return;
    }
    final spec = isSpecReply(result.text);
    await _chat.post(
      AgentMessage(
        id: 'msg-${DateTime.now().microsecondsSinceEpoch}',
        threadId: threadId,
        from: requirementEngineer.id,
        text: result.text,
        kind: spec ? MessageKind.handoff : MessageKind.text,
        handoff: spec ? HandoffKind.spec : null,
        createdAt: DateTime.now(),
      ),
    );
  }

  /// Creates the Backlog issue from the thread's spec and starts its run.
  /// A thread that already led to one is left alone.
  Future<AppResult<BoardItem>> approve() async {
    if (state.busy) return const Err(ConflictFailure('Still working'));
    final threadId = ref.read(requirementThreadProvider);
    if (threadId == null) return const Err(NotFoundFailure('No spec to approve'));
    state = RequirementState(busyThread: threadId);
    try {
      final thread = await _thread(threadId);
      if (thread == null) return const Err(NotFoundFailure('No spec to approve'));
      if (thread.runId != null) return const Err(ConflictFailure('This spec is already approved'));
      final messages = await _chat.watchMessages(thread.id).first;
      final text = latestSpec(messages);
      final spec = RequirementChat.of(messages).spec;
      if (text == null || spec == null || !RequirementChat.of(messages).ready) {
        return const Err(UnknownFailure('The spec still has open questions'));
      }
      final board = await ref.read(boardProvider(thread.projectId).future);
      final created = await ref
          .read(boardActionsProvider)
          .create(
            thread.projectId,
            NewTask(
              title: spec.title,
              body: spec.toIssueBody(),
              statusOptionId: board.columns.first.id,
              labels: const [kSpecApprovedLabel],
              optionalLabels: [
                for (final l in spec.labels)
                  if (l != kSpecApprovedLabel) l,
              ],
            ),
          );
      if (!ref.mounted) return created;
      if (created case Err(:final error)) {
        _fail(thread.id, error.message);
        return created;
      }
      final item = created.valueOrNull!;
      // Remembered first, so nothing later can lead to a second issue.
      await _chat.link(thread.id, runId: 'run-${thread.id}', issueNumber: item.number);
      await _startRun(thread, text, item);
      await _chat.post(
        AgentMessage(
          id: 'evt-${DateTime.now().microsecondsSinceEpoch}',
          threadId: thread.id,
          from: 'system',
          text: item.number == null
              ? 'Issue saved in Backlog; it syncs to GitHub when it can be reached'
              : 'Issue #${item.number} created in Backlog, labelled $kSpecApprovedLabel',
          kind: MessageKind.event,
          createdAt: DateTime.now(),
        ),
      );
      await _chat.markSeen(thread.id);
      return created;
    } finally {
      if (ref.mounted) state = RequirementState(errorThread: state.errorThread, error: state.error);
    }
  }

  /// Moves the thread's run past the spec gate to triage (or unassigned).
  Future<void> _startRun(AgentThread thread, String spec, BoardItem item) async {
    final settings = ref.read(appSettingsProvider).agentSettingsFor(thread.projectId);
    final now = DateTime.now();
    var run = kEngine.startSpec(
      id: 'run-${thread.id}',
      projectId: thread.projectId,
      title: item.title,
      now: now,
    );
    for (final e in <EngineEvent>[
      StepSucceeded(handoff: spec),
      const GateApproved(Gate.spec),
      if (item.number != null) IssueCreated(item.number!, itemId: item.id),
    ]) {
      run = kEngine.next(run, e, settings, now).run;
    }
    await ref.read(agentRunRepoProvider).save(run);
    ref.read(agentLoopProvider).poke();
  }
}

final requirementControllerProvider = NotifierProvider<RequirementController, RequirementState>(
  RequirementController.new,
);
