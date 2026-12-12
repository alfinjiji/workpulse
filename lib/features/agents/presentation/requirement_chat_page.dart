import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/app_settings.dart';
import '../../../core/providers.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/agent_avatar.dart';
import '../../../core/widgets/atoms.dart';
import '../../../core/widgets/chat_list.dart';
import 'requirement_controller.dart';

/// The requirement chat (#93): describe → clarify → approve → issue, with
/// the spec filling in on the right as the requirement engineer writes it.
class RequirementChatPage extends ConsumerStatefulWidget {
  const RequirementChatPage({super.key});

  @override
  ConsumerState<RequirementChatPage> createState() => _RequirementChatPageState();
}

class _RequirementChatPageState extends ConsumerState<RequirementChatPage> {
  final _input = TextEditingController();

  /// (reply id, question index) → the picked option.
  final _picked = <(String, int), String>{};

  /// (reply id, question index) → the typed answer (Other, or a question
  /// without options).
  final _typed = <(String, int), TextEditingController>{};

  static const _other = 'Other…';

  @override
  void dispose() {
    _input.dispose();
    for (final c in _typed.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _typedFor((String, int) key) => _typed.putIfAbsent(key, TextEditingController.new);

  /// The answer to [q]; null while it has none.
  String? _answer((String, int) key, AgentQuestion q) {
    final picked = _picked[key];
    if (q.options.isNotEmpty && picked != _other) return picked;
    final typed = _typed[key]?.text.trim() ?? '';
    return typed.isEmpty ? null : typed;
  }

  /// The filled-in cards of [chat]'s latest reply, one line each.
  List<String> _answerLines(RequirementChat chat) => [
    for (final (i, q) in chat.questions.indexed)
      if (_answer((chat.lastReply!.id, i), q) case final a?) '${i + 1}. ${q.text} → $a',
  ];

  Future<void> _send() async {
    final chat = _chatNow();
    final typed = _input.text.trim();
    final text = [if (!chat.answered) ..._answerLines(chat), if (typed.isNotEmpty) typed].join('\n');
    if (text.isEmpty || ref.read(requirementControllerProvider).busy) return;
    _input.clear();
    await ref.read(requirementControllerProvider.notifier).send(text);
  }

  Future<void> _sendAnswers(RequirementChat chat) async {
    final text = _answerLines(chat).join('\n');
    if (text.isEmpty || ref.read(requirementControllerProvider).busy) return;
    await ref.read(requirementControllerProvider.notifier).send(text);
  }

  RequirementChat _chatNow() {
    final id = ref.read(requirementThreadProvider);
    return RequirementChat.of(
      id == null ? const [] : ref.read(agentMessagesProvider(id)).value ?? const <AgentMessage>[],
    );
  }

  Future<void> _approve() async {
    final r = await ref.read(requirementControllerProvider.notifier).approve();
    if (!mounted) return;
    final text = switch (r) {
      Ok(:final value) when value.number != null => 'Created #${value.number} in Backlog',
      Ok() => 'Saved in Backlog. It will sync to GitHub when it can be reached.',
      Err(:final error) => error.message,
    };
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final threadId = ref.watch(requirementThreadProvider);
    final threads = ref.watch(agentThreadsProvider).value ?? const <AgentThread>[];
    final thread = threads.where((t) => t.id == threadId).firstOrNull;
    final messages = threadId == null
        ? const <AgentMessage>[]
        : ref.watch(agentMessagesProvider(threadId)).value ?? const <AgentMessage>[];
    final state = ref.watch(requirementControllerProvider);
    final chat = RequirementChat.of(messages);
    final busy = state.busy && (state.busyThread == threadId);
    final error = state.errorThread == threadId ? state.error : null;
    final approved = thread?.runId != null;
    final ready = chat.ready && !approved;
    final step = approved
        ? 3
        : ready
        ? 2
        : messages.any((m) => m.isFromUser)
        ? 1
        : 0;
    final open = chat.answered || busy || approved ? null : chat.lastReply?.id;
    final model = ref.watch(appSettingsProvider).modelFor(requirementEngineer);

    final next = approved
        ? (thread!.issueNumber == null ? 'Saved in Backlog.' : 'Created #${thread.issueNumber}.')
        : busy
        ? 'Waiting for the reply.'
        : error != null
        ? 'Retry, or send another message.'
        : chat.questions.isNotEmpty && !chat.answered
        ? 'Answer ${_count(chat.questions.length, 'question')} to continue.'
        : ready
        ? 'Review the spec and approve.'
        : chat.spec != null && chat.spec!.open.isNotEmpty
        ? 'Answer what is still open, in a reply.'
        : chat.awaitingReply
        ? 'No reply yet.'
        : messages.isEmpty
        ? 'Describe what you need.'
        : 'Add details in a reply.';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(title: thread?.title ?? 'New requirement', step: step, busy: busy),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: ChatList(
                        conversation: threadId,
                        padding: const EdgeInsets.fromLTRB(28, 20, 28, 20),
                        header: messages.isEmpty ? const _Intro() : null,
                        entries: [
                          for (final (i, m) in messages.indexed)
                            ChatEntry(
                              id: m.id,
                              mine: m.isFromUser,
                              child: _message(m, chat: chat, open: open, next: messages.skip(i + 1)),
                            ),
                        ],
                      ),
                    ),
                    if (busy && !approved) const _Thinking(),
                    if (chat.awaitingReply && !busy && !approved)
                      _Failed(
                        message: error ?? "The requirement engineer hasn't answered.",
                        onRetry: () => unawaited(ref.read(requirementControllerProvider.notifier).retry()),
                      ),
                    _Composer(
                      controller: _input,
                      busy: state.busy,
                      onSend: _send,
                      nextStep: next,
                      footer: '${_modelName(model)} · requirement engineer',
                      hint: messages.isEmpty
                          ? 'Describe what you need, in your own words…'
                          : 'Or type a reply…',
                    ),
                  ],
                ),
              ),
              const VerticalDivider(width: 1),
              SizedBox(
                width: 400,
                child: _SpecPanel(
                  chat: chat,
                  project: thread?.projectId ?? ref.watch(selectedProjectProvider),
                  approved: approved,
                  issueNumber: thread?.issueNumber,
                  error: error,
                  busy: state.busy,
                  onApprove: () => unawaited(_approve()),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// [open] is the reply whose question cards can still be answered; [next]
  /// are the messages after [m].
  Widget _message(
    AgentMessage m, {
    required RequirementChat chat,
    required String? open,
    required Iterable<AgentMessage> next,
  }) {
    final time = TimeOfDay.fromDateTime(m.createdAt).format(context);
    if (m.kind == MessageKind.event) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            const Icon(Icons.check_circle_outline, size: 16, color: AppColors.success),
            const SizedBox(width: 8),
            Expanded(
              child: Text(m.text, style: const TextStyle(fontSize: 13, color: AppColors.successText)),
            ),
          ],
        ),
      );
    }
    if (m.isFromUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 8),
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            decoration: BoxDecoration(
              color: AppColors.accentBg,
              borderRadius: BorderRadius.circular(AppRadii.lg),
              border: Border.all(color: const Color(0xFF253A63)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(m.text, style: const TextStyle(fontSize: 14, height: 1.4)),
                const SizedBox(height: 4),
                Text('You · $time', style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
              ],
            ),
          ),
        ),
      );
    }
    final reply = splitReply(m.text);
    final parsed = parseQuestions(reply.chat);
    final latest = m.id == chat.lastReply?.id;
    final note = reply.chat.isNotEmpty
        ? parsed.intro
        : latest && chat.ready
        ? 'The spec is ready. Check it on the right, then approve to create the issue.'
        : 'I updated the draft on the right.';
    final active = m.id == open;
    final answers = _sentAnswers(next.where((n) => n.isFromUser).firstOrNull?.text);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const AgentAvatar(role: requirementEngineer, size: 28),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Requirement engineer · $time',
                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
                const SizedBox(height: 4),
                if (note.isNotEmpty) Text(note, style: const TextStyle(fontSize: 14, height: 1.45)),
                for (final (i, q) in parsed.questions.indexed)
                  _question((m.id, i), q, active: active, sent: answers[q.text]),
                if (active && parsed.questions.isNotEmpty) _submitRow(chat),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Question → answer, read back from a sent `1. question → answer` reply.
  Map<String, String> _sentAnswers(String? text) => {
    for (final line in (text ?? '').split('\n'))
      if (RegExp(r'^\d+\. (.+?) → (.+)$').firstMatch(line) case final m?) m.group(1)!: m.group(2)!,
  };

  Widget _submitRow(RequirementChat chat) {
    final questions = chat.questions;
    final done = _answerLines(chat).length;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        children: [
          Text(
            '$done of ${questions.length} answered',
            style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
          const Spacer(),
          FilledButton(
            key: const Key('req.sendAnswers'),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 34)),
            onPressed: done == 0 ? null : () => unawaited(_sendAnswers(chat)),
            child: Text(
              done > 0 && done < questions.length ? 'Send $done of ${questions.length}' : 'Send answers',
            ),
          ),
        ],
      ),
    );
  }

  /// One question card. A card that is no longer [active] is locked and
  /// shows what was [sent] for it.
  Widget _question((String, int) key, AgentQuestion q, {required bool active, String? sent}) {
    final i = key.$2;
    final other = q.options.isEmpty || _picked[key] == _other;
    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: AppColors.borderStrong),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 20,
                height: 20,
                alignment: Alignment.center,
                decoration: const BoxDecoration(color: AppColors.navActive, shape: BoxShape.circle),
                child: Text('${i + 1}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(q.text, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
              ),
            ],
          ),
          if (active) ...[
            if (q.options.isNotEmpty) ...[
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final o in [...q.options, _other])
                    ToggleChip(
                      key: Key(o == _other ? 'req.other.$i' : 'req.option.$o'),
                      label: o,
                      selected: _picked[key] == o,
                      onTap: () => setState(() {
                        if (_picked[key] == o) {
                          _picked.remove(key);
                        } else {
                          _picked[key] = o;
                        }
                      }),
                    ),
                ],
              ),
            ],
            if (other) ...[
              const SizedBox(height: 14),
              TextField(
                key: Key('req.answer.$i'),
                controller: _typedFor(key),
                autofocus: q.options.isNotEmpty,
                decoration: InputDecoration(hintText: 'Type your answer', labelText: 'Answer ${i + 1}'),
                onChanged: (_) => setState(() {}),
              ),
            ],
          ] else if (sent != null) ...[
            const SizedBox(height: 10),
            Text(sent, style: const TextStyle(fontSize: 13, color: AppColors.accentSoft)),
          ],
        ],
      ),
    );
  }
}

String _count(int n, String word) => '$n $word${n == 1 ? '' : 's'}';

class _Thinking extends StatelessWidget {
  const _Thinking();

  @override
  Widget build(BuildContext context) => const Padding(
    key: Key('req.thinking'),
    padding: EdgeInsets.fromLTRB(28, 8, 28, 8),
    child: Row(
      children: [
        AgentAvatar(role: requirementEngineer, size: 28, state: AgentState.thinking),
        SizedBox(width: 10),
        Text('Requirement engineer is thinking…', style: TextStyle(fontSize: 13, color: AppColors.textMuted)),
      ],
    ),
  );
}

/// A reply that never came, with a way to ask again.
class _Failed extends StatelessWidget {
  const _Failed({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(28, 8, 28, 8),
    child: Row(
      children: [
        Expanded(
          child: Text(message, style: const TextStyle(fontSize: 13, color: AppColors.dangerText)),
        ),
        const SizedBox(width: 12),
        OutlinedButton(key: const Key('req.retry'), onPressed: onRetry, child: const Text('Retry')),
      ],
    ),
  );
}

String _modelName(ModelTier t) =>
    t == ModelTier.local ? 'Local model' : t.name[0].toUpperCase() + t.name.substring(1);

class _Header extends StatelessWidget {
  const _Header({required this.title, required this.step, required this.busy});
  final String title;
  final int step;
  final bool busy;

  static const _steps = ['Describe', 'Clarify', 'Approve', 'Issue'];

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(24, 14, 24, 14),
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: AppColors.border)),
    ),
    child: Row(
      children: [
        AgentAvatar(
          role: requirementEngineer,
          size: 40,
          state: busy
              ? AgentState.thinking
              : step == 2
              ? AgentState.waiting
              : AgentState.idle,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                key: const Key('req.back'),
                onTap: () => context.go(AppRoute.chats.path),
                child: const Text(
                  'Chats / New requirement',
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
        for (final (i, s) in _steps.indexed) ...[
          if (i > 0)
            Container(
              width: 24,
              height: 1,
              color: AppColors.borderInput,
              margin: const EdgeInsets.symmetric(horizontal: 6),
            ),
          Semantics(
            label:
                '$s${i < step
                    ? ', done'
                    : i == step
                    ? ', current step'
                    : ''}',
            child: Row(
              key: Key('req.step.$i'),
              children: [
                Container(
                  width: 22,
                  height: 22,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i < step
                        ? AppColors.success
                        : i == step
                        ? AppColors.accent
                        : AppColors.navActive,
                  ),
                  child: i < step
                      ? const Icon(Icons.check, size: 13, color: AppColors.onAccent)
                      : Text(
                          '${i + 1}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: i == step ? AppColors.onAccent : AppColors.textMuted,
                          ),
                        ),
                ),
                const SizedBox(width: 6),
                Text(
                  s,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: i == step ? FontWeight.w600 : FontWeight.w500,
                    color: i <= step ? AppColors.text : AppColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    ),
  );
}

class _Intro extends StatelessWidget {
  const _Intro();

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.column,
      borderRadius: BorderRadius.circular(AppRadii.lg),
      border: Border.all(color: AppColors.border),
    ),
    child: const Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AgentAvatar(role: requirementEngineer, size: 32),
        SizedBox(width: 12),
        Expanded(
          child: Text(
            "Tell me what you need. I'll ask a few short questions, write the spec on the right, and once "
            'you approve it I create the issue in Backlog.',
            style: TextStyle(fontSize: 14, height: 1.45),
          ),
        ),
      ],
    ),
  );
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.busy,
    required this.onSend,
    required this.footer,
    required this.hint,
    required this.nextStep,
  });
  final String nextStep;
  final TextEditingController controller;
  final bool busy;
  final VoidCallback onSend;
  final String footer;
  final String hint;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(28, 14, 28, 16),
    decoration: const BoxDecoration(
      border: Border(top: BorderSide(color: AppColors.border)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          nextStep,
          key: const Key('req.next'),
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
        ),
        const SizedBox(height: 8),
        TextField(
          key: const Key('req.input'),
          controller: controller,
          minLines: 2,
          maxLines: 5,
          decoration: InputDecoration(hintText: hint),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Text(footer, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
            const Spacer(),
            FilledButton(
              key: const Key('req.send'),
              onPressed: busy ? null : onSend,
              child: const Text('Send'),
            ),
          ],
        ),
      ],
    ),
  );
}

class _SpecPanel extends StatelessWidget {
  const _SpecPanel({
    required this.chat,
    required this.project,
    required this.approved,
    required this.issueNumber,
    required this.error,
    required this.busy,
    required this.onApprove,
  });
  final RequirementChat chat;
  final String project;
  final bool approved;
  final int? issueNumber;
  final String? error;
  final bool busy;
  final VoidCallback onApprove;

  @override
  Widget build(BuildContext context) {
    final spec = chat.spec;
    final before = chat.previous;
    bool changed(Object? Function(SpecDraft s) part) =>
        spec != null && before != null && '${part(spec)}' != '${part(before)}';
    Widget heading(String t, {bool updated = false}) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 6),
      child: Row(
        children: [
          Text(
            t,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textMuted),
          ),
          if (updated) ...[const SizedBox(width: 8), const TagChip('Updated')],
        ],
      ),
    );
    Widget kv(String k, String v) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(k, style: const TextStyle(fontSize: 11.5, color: AppColors.textFaint)),
          const SizedBox(height: 2),
          Text(v, style: const TextStyle(fontSize: 13)),
        ],
      ),
    );
    // Why Approve is off, so the button is never silently disabled.
    final blocked = chat.questions.isNotEmpty
        ? 'Answer ${_count(chat.questions.length, 'question')} to enable approval.'
        : spec == null
        ? null
        : spec.open.isNotEmpty
        ? '${_count(spec.open.length, 'open point')} to settle before approval.'
        : !spec.isComplete
        ? 'The draft still needs a title, a story and acceptance criteria.'
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: Row(
            children: [
              const Text('Spec', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
              const Spacer(),
              Text(
                spec == null
                    ? 'Not started'
                    : 'v${chat.version} · ${spec.open.isNotEmpty
                          ? '${spec.open.length} open'
                          : chat.ready
                          ? 'ready'
                          : 'draft'}',
                key: const Key('req.specProgress'),
                style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
            ],
          ),
        ),
        const Divider(),
        Expanded(
          child: spec == null
              ? const Padding(
                  padding: EdgeInsets.all(20),
                  child: Text(
                    'The spec fills in here as you answer: story, acceptance criteria, what is out of scope, '
                    'size and labels.',
                    style: TextStyle(fontSize: 13, color: AppColors.textMuted, height: 1.45),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                  children: [
                    heading('Title', updated: changed((s) => s.title)),
                    Text(spec.title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                    heading('User story', updated: changed((s) => s.story)),
                    Text(spec.story, style: const TextStyle(fontSize: 13.5, height: 1.45)),
                    heading('Acceptance criteria', updated: changed((s) => s.criteria.join('\n'))),
                    for (final c in spec.criteria)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Padding(
                              padding: EdgeInsets.only(top: 2),
                              child: Icon(
                                Icons.check_box_outline_blank,
                                size: 14,
                                color: AppColors.textMuted,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(child: Text(c, style: const TextStyle(fontSize: 13.5, height: 1.4))),
                          ],
                        ),
                      ),
                    if (spec.open.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Container(
                        key: const Key('req.open'),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AgentColors.waitingBg,
                          borderRadius: BorderRadius.circular(AppRadii.md),
                          border: Border.all(color: AgentColors.waiting.withValues(alpha: .4)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final o in spec.open)
                              Text(
                                'Open: $o',
                                style: const TextStyle(fontSize: 13, color: AgentColors.waiting),
                              ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    Row(children: [kv('Project', project), kv('Size', spec.size?.label ?? '—')]),
                    const SizedBox(height: 10),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        kv('Labels', spec.labels.isEmpty ? '—' : spec.labels.join(', ')),
                        kv('Out of scope', spec.outOfScope.isEmpty ? '—' : spec.outOfScope.join(', ')),
                      ],
                    ),
                  ],
                ),
        ),
        const Divider(),
        Container(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          child: approved
              ? Row(
                  children: [
                    const Icon(Icons.check_circle, size: 18, color: AppColors.success),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        issueNumber == null ? 'Saved in Backlog' : 'Issue #$issueNumber is in Backlog',
                        key: const Key('req.created'),
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                    TextButton(
                      key: const Key('req.openBoard'),
                      onPressed: () => context.go(AppRoute.board.path),
                      child: const Text('Open board'),
                    ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      blocked ?? 'Creates a Backlog issue labelled $kSpecApprovedLabel.',
                      key: const Key('req.approveHint'),
                      style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                    ),
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      key: const Key('req.approve'),
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(34)),
                      onPressed: chat.ready && !busy ? onApprove : null,
                      icon: const Icon(Icons.check, size: 16),
                      label: const Text('Approve & create issue'),
                    ),
                    if (error != null && !chat.awaitingReply) ...[
                      const SizedBox(height: 8),
                      Text(
                        error!,
                        key: const Key('req.approveError'),
                        style: const TextStyle(fontSize: 12, color: AppColors.dangerText),
                      ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}
