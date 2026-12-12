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
  final _scroll = ScrollController();

  /// (message id, question index) → the picked option.
  final _answers = <(String, int), String>{};

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final picked = [for (final e in _answers.entries) e.value];
    final typed = _input.text.trim();
    final text = [?(picked.isEmpty ? null : picked.join('; ')), if (typed.isNotEmpty) typed].join('\n');
    if (text.isEmpty) return;
    _input.clear();
    setState(_answers.clear);
    await ref.read(requirementControllerProvider.notifier).send(text);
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
    final specText = latestSpec(messages);
    final spec = specText == null ? null : SpecDraft.parse(specText);
    final created = threadId == null ? null : state.created[threadId];
    final step = created != null
        ? 3
        : spec != null
        ? 2
        : messages.any((m) => m.isFromUser)
        ? 1
        : 0;
    final model = ref.watch(appSettingsProvider).modelFor(requirementEngineer);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(title: thread?.title ?? 'New requirement', step: step, busy: state.busy),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: ListView(
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(28, 20, 28, 20),
                        children: [
                          if (messages.isEmpty) const _Intro(),
                          for (final m in messages) _message(m),
                          if (state.busy && created == null)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 8),
                              child: Row(
                                children: [
                                  AgentAvatar(
                                    role: requirementEngineer,
                                    size: 28,
                                    state: AgentState.thinking,
                                  ),
                                  SizedBox(width: 10),
                                  Text(
                                    'Requirement engineer is thinking…',
                                    style: TextStyle(fontSize: 13, color: AppColors.textMuted),
                                  ),
                                ],
                              ),
                            ),
                          if (state.error != null)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Text(state.error!, style: const TextStyle(color: AppColors.dangerText)),
                            ),
                        ],
                      ),
                    ),
                    _Composer(
                      controller: _input,
                      busy: state.busy,
                      onSend: _send,
                      footer: '${_modelName(model)} · requirement engineer',
                      hint: messages.isEmpty
                          ? 'Describe what you need, in your own words…'
                          : 'Answer, or add details…',
                    ),
                  ],
                ),
              ),
              const VerticalDivider(width: 1),
              SizedBox(
                width: 400,
                child: _SpecPanel(
                  spec: spec,
                  project: thread?.projectId ?? ref.watch(selectedProjectProvider),
                  created: created,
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

  Widget _message(AgentMessage m) {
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
    final isSpec = m.handoff == HandoffKind.spec;
    final parsed = parseQuestions(m.text);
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
                if (isSpec)
                  const Text(
                    'The spec is ready. Check it on the right, then approve to create the issue.',
                    style: TextStyle(fontSize: 14, height: 1.45),
                  )
                else ...[
                  if (parsed.intro.isNotEmpty)
                    Text(parsed.intro, style: const TextStyle(fontSize: 14, height: 1.45)),
                  for (final (i, q) in parsed.questions.indexed) _question(m.id, i, q),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _question(String messageId, int i, AgentQuestion q) => Container(
    margin: const EdgeInsets.only(top: 10),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(AppRadii.lg),
      border: Border.all(color: AppColors.borderStrong),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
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
        if (q.options.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final o in q.options)
                ToggleChip(
                  key: Key('req.option.$o'),
                  label: o,
                  selected: _answers[(messageId, i)] == o,
                  onTap: () => setState(() {
                    if (_answers[(messageId, i)] == o) {
                      _answers.remove((messageId, i));
                    } else {
                      _answers[(messageId, i)] = o;
                    }
                  }),
                ),
            ],
          ),
        ],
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
  });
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
    required this.spec,
    required this.project,
    required this.created,
    required this.busy,
    required this.onApprove,
  });
  final SpecDraft? spec;
  final String project;
  final BoardItem? created;
  final bool busy;
  final VoidCallback onApprove;

  @override
  Widget build(BuildContext context) {
    final spec = this.spec;
    Widget heading(String t) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 6),
      child: Text(
        t,
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textMuted),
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
                spec == null ? 'Not started' : 'Draft · ${spec.filled} of ${SpecDraft.fieldCount}',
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
                    heading('Title'),
                    Text(spec.title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                    heading('User story'),
                    Text(spec.story, style: const TextStyle(fontSize: 13.5, height: 1.45)),
                    heading('Acceptance criteria'),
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
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final o in spec.open)
                              Text(
                                'Open: $o',
                                style: const TextStyle(fontSize: 13, color: AgentColors.waiting),
                              ),
                            const SizedBox(height: 2),
                            const Text(
                              'Answer it in the chat.',
                              style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    Row(children: [kv('Project', project), kv('Size', spec.size?.label ?? '—')]),
                    const SizedBox(height: 10),
                    Row(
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
          child: created != null
              ? Row(
                  children: [
                    const Icon(Icons.check_circle, size: 18, color: AppColors.success),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        created!.number == null
                            ? 'Saved in Backlog'
                            : 'Issue #${created!.number} is in Backlog',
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
                    const Text(
                      'Creates a Backlog issue labelled $kSpecApprovedLabel.',
                      style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                    ),
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      key: const Key('req.approve'),
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(40)),
                      onPressed: spec != null && spec.isComplete && !busy ? onApprove : null,
                      icon: const Icon(Icons.check, size: 16),
                      label: const Text('Approve & create issue'),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}
