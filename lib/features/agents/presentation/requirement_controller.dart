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
  const RequirementState({this.busy = false, this.error, this.created = const {}});

  /// Waiting for the requirement engineer, or creating the issue.
  final bool busy;
  final String? error;

  /// Thread id → the issue created from it.
  final Map<String, BoardItem> created;

  RequirementState copyWith({
    bool? busy,
    String? error,
    bool clearError = false,
    Map<String, BoardItem>? created,
  }) => RequirementState(
    busy: busy ?? this.busy,
    error: clearError ? null : (error ?? this.error),
    created: created ?? this.created,
  );
}

/// The latest spec in a thread's messages.
String? latestSpec(List<AgentMessage> messages) =>
    messages.lastWhere((m) => m.handoff == HandoffKind.spec, orElse: () => _none).text.nullIfEmpty;

final _none = AgentMessage(id: '', threadId: '', from: '', text: '', createdAt: DateTime(0));

extension on String {
  String? get nullIfEmpty => isEmpty ? null : this;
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

  AgentThread? _thread(String? id) =>
      (ref.read(agentThreadsProvider).value ?? const <AgentThread>[]).where((t) => t.id == id).firstOrNull;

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
    state = state.copyWith(busy: true, clearError: true);
    try {
      final threadId = await _ensureThread(message.split('\n').first);
      await _chat.post(
        AgentMessage(
          id: 'msg-${DateTime.now().microsecondsSinceEpoch}',
          threadId: threadId,
          from: kUserAuthor,
          text: message,
          createdAt: DateTime.now(),
        ),
      );
      final history = await _chat.watchMessages(threadId).first;
      final settings = ref.read(appSettingsProvider);
      final invocation = AgentInvocation(
        runId: threadId,
        step: WorkflowStep.spec,
        roleId: requirementEngineer.id,
        model: settings.modelFor(requirementEngineer),
        systemPrefix: buildPrefix(requirementEngineer),
        prompt: [
          for (final m in history)
            if (m.kind != MessageKind.event) '${m.isFromUser ? 'User' : 'Requirement engineer'}: ${m.text}',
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
        state = state.copyWith(error: error ?? "The requirement engineer didn't answer. Try again.");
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
    } finally {
      if (ref.mounted) state = state.copyWith(busy: false);
    }
  }

  /// Creates the Backlog issue from the thread's spec and starts its run.
  Future<AppResult<BoardItem>> approve() async {
    final threadId = ref.read(requirementThreadProvider);
    final thread = _thread(threadId);
    if (thread == null || state.busy) return const Err(NotFoundFailure('No spec to approve'));
    final messages = await _chat.watchMessages(thread.id).first;
    final text = latestSpec(messages);
    final spec = text == null ? null : SpecDraft.parse(text);
    if (text == null || spec == null || !spec.isComplete) {
      return const Err(UnknownFailure('The spec still has open questions'));
    }
    state = state.copyWith(busy: true, clearError: true);
    try {
      final board = await ref.read(boardProvider(thread.projectId).future);
      final created = await ref
          .read(boardActionsProvider)
          .create(
            thread.projectId,
            NewTask(
              title: spec.title,
              body: spec.toIssueBody(),
              statusOptionId: board.columns.first.id,
              labels: spec.issueLabels,
            ),
          );
      if (!ref.mounted) return created;
      if (created case Err(:final error)) {
        state = state.copyWith(error: error.message);
        return created;
      }
      final item = created.valueOrNull!;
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
      if (ref.mounted) state = state.copyWith(created: {...state.created, thread.id: item});
      return created;
    } finally {
      if (ref.mounted) state = state.copyWith(busy: false);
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
