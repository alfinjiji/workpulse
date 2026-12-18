import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/agent_avatar.dart';
import '../../../core/widgets/atoms.dart';
import '../../../core/widgets/chat_list.dart';
import 'agents_controller.dart';
import 'requirement_controller.dart';
import 'run_drawer.dart';
import 'phone_chats.dart';

enum ChatFilter {
  all('All'),
  needsYou('Needs you'),
  requirements('Requirements'),
  tasks('Task threads');

  const ChatFilter(this.label);
  final String label;

  bool matches(AgentThread t) => switch (this) {
    ChatFilter.all => true,
    ChatFilter.needsYou => t.needsYou,
    ChatFilter.requirements => t.kind == ThreadKind.requirement,
    ChatFilter.tasks => t.kind == ThreadKind.task,
  };
}

class ChatFilterController extends Notifier<ChatFilter> {
  @override
  ChatFilter build() => ChatFilter.all;

  void select(ChatFilter f) => state = f;
}

final chatFilterProvider = NotifierProvider<ChatFilterController, ChatFilter>(ChatFilterController.new);

/// Chats (#93): requirement chats with the user and task threads where the
/// agents hand work to each other. The user can join any thread.
class ChatsPage extends ConsumerWidget {
  const ChatsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(phoneChatsProvider)) return const PhoneChats();
    final threads = ref.watch(agentThreadsProvider).value ?? const <AgentThread>[];
    final filter = ref.watch(chatFilterProvider);
    final shown = threads.where(filter.matches).toList();
    final selectedId = ref.watch(selectedThreadProvider);
    final current =
        threads.where((t) => t.id == selectedId).firstOrNull ??
        threads.where((t) => t.kind == ThreadKind.task).firstOrNull ??
        threads.firstOrNull;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 320,
          child: _ThreadList(threads: threads, shown: shown, current: current),
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: current == null
              ? const Center(
                  child: Text('No chats yet.', style: TextStyle(color: AppColors.textMuted)),
                )
              : _ThreadView(thread: current),
        ),
        if (current != null) ...[
          const VerticalDivider(width: 1),
          SizedBox(width: 280, child: _ThreadInfo(thread: current)),
        ],
      ],
    );
  }
}

String _ago(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'now';
  if (d.inHours < 1) return '${d.inMinutes}m';
  if (d.inDays < 1) return '${d.inHours}h';
  return '${d.inDays}d';
}

class _ThreadList extends ConsumerWidget {
  const _ThreadList({required this.threads, required this.shown, required this.current});
  final List<AgentThread> threads;
  final List<AgentThread> shown;
  final AgentThread? current;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(chatFilterProvider);
    final roles = ref.watch(agentRolesProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 14, 10),
          child: Row(
            children: [
              const Expanded(child: Text('Chats', style: AppText.pageTitle)),
              FilledButton.icon(
                key: const Key('chats.newRequirement'),
                onPressed: () {
                  ref.read(requirementThreadProvider.notifier).select(null);
                  context.go(AppRoute.requirement.path);
                },
                icon: const Icon(Icons.add, size: 16),
                label: const Text('New requirement'),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 14, 10),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final f in ChatFilter.values)
                ToggleChip(
                  key: Key('chats.filter.${f.name}'),
                  label: f.label,
                  selected: f == filter,
                  count: f == ChatFilter.needsYou ? threads.where(f.matches).length : null,
                  onTap: () => ref.read(chatFilterProvider.notifier).select(f),
                ),
            ],
          ),
        ),
        const Divider(),
        Expanded(
          child: shown.isEmpty
              ? const Center(
                  child: Text('Nothing here.', style: TextStyle(fontSize: 13, color: AppColors.textMuted)),
                )
              : ListView(
                  children: [
                    for (final t in shown)
                      _ThreadTile(
                        thread: t,
                        selected: t.id == current?.id,
                        roles: roles,
                        onTap: () {
                          if (t.kind == ThreadKind.requirement) {
                            ref.read(requirementThreadProvider.notifier).select(t.id);
                            context.go(AppRoute.requirement.path);
                          } else {
                            ref.read(selectedThreadProvider.notifier).select(t.id);
                          }
                        },
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _ThreadTile extends ConsumerWidget {
  const _ThreadTile({required this.thread, required this.selected, required this.roles, required this.onTap});
  final AgentThread thread;
  final bool selected;
  final List<AgentRole> roles;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final last = ref.watch(agentMessagesProvider(thread.id)).value?.lastOrNull;
    final lead = thread.participants.isEmpty ? 'req' : thread.participants.last;
    return Material(
      color: selected ? AppColors.navActive : Colors.transparent,
      child: InkWell(
        key: Key('thread.${thread.id}'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 14, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AgentAvatar(
                role: roleOrCustom(lead, roles),
                size: 32,
                state: thread.needsYou ? AgentState.waiting : AgentState.idle,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            thread.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                          ),
                        ),
                        Text(
                          _ago(thread.updatedAt),
                          style: const TextStyle(fontSize: 11, color: AppColors.textFaint),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      last?.text.split('\n').first ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        TagChip(
                          thread.kind == ThreadKind.requirement
                              ? 'Requirement'
                              : '#${thread.issueNumber ?? '—'}',
                        ),
                        if (thread.needsYou) ...[
                          const SizedBox(width: 6),
                          const StatusPill(
                            label: 'Needs you',
                            fg: AgentColors.waiting,
                            bg: AgentColors.waitingBg,
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThreadView extends ConsumerStatefulWidget {
  const _ThreadView({required this.thread});
  final AgentThread thread;

  @override
  ConsumerState<_ThreadView> createState() => _ThreadViewState();
}

class _ThreadViewState extends ConsumerState<_ThreadView> {
  final _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _send(List<AgentRole> roles) async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    final mention = RegExp(r'@([a-z]+)').firstMatch(text)?.group(1);
    final to = mention != null && roleById(mention, roles: roles) != null ? mention : null;
    _input.clear();
    await ref
        .read(agentChatRepoProvider)
        .post(
          AgentMessage(
            id: 'msg-${DateTime.now().microsecondsSinceEpoch}',
            threadId: widget.thread.id,
            from: kUserAuthor,
            to: to,
            text: text,
            createdAt: DateTime.now(),
          ),
        );
  }

  @override
  Widget build(BuildContext context) {
    final thread = widget.thread;
    final roles = ref.watch(agentRolesProvider);
    final messages = ref.watch(agentMessagesProvider(thread.id)).value ?? const <AgentMessage>[];
    final runs = ref.watch(agentRunsProvider).value ?? const <AgentRun>[];
    final run = runs.where((r) => r.id == thread.runId).firstOrNull;
    final waiting = run != null && run.status == AgentRunStatus.waiting && run.gate != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(22, 14, 22, 14),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: AppColors.border)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      thread.title,
                      key: const Key('chats.title'),
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        if (thread.issueNumber != null) '#${thread.issueNumber}',
                        thread.projectId,
                        '${thread.participants.length} agents',
                      ].join(' · '),
                      style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                    ),
                  ],
                ),
              ),
              if (run != null) RunStatusPill(run),
            ],
          ),
        ),
        Expanded(
          child: ChatList(
            conversation: thread.id,
            entries: [
              for (final m in messages)
                ChatEntry(
                  id: m.id,
                  mine: m.isFromUser,
                  child: _MessageView(message: m, roles: roles),
                ),
            ],
          ),
        ),
        if (run != null && agentStateOf(run) == AgentState.thinking)
          Padding(
            key: const Key('chats.thinking'),
            padding: const EdgeInsets.fromLTRB(22, 8, 22, 8),
            child: Row(
              children: [
                AgentAvatar(
                  role: roleOrCustom(activeRoleOf(run), roles),
                  size: 28,
                  state: AgentState.thinking,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${roleOrCustom(activeRoleOf(run), roles).name} · ${stepLabel(run.step).toLowerCase()}…',
                    style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
                  ),
                ),
              ],
            ),
          ),
        if (waiting)
          Container(
            key: const Key('chats.gateBar'),
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 12),
            decoration: const BoxDecoration(
              color: AgentColors.waitingBg,
              border: Border(top: BorderSide(color: AppColors.border)),
            ),
            child: Row(
              children: [
                const Icon(Icons.pan_tool_outlined, size: 16, color: AgentColors.waiting),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(switch (run.gate!) {
                    Gate.plan => 'The plan is waiting for your approval before coding starts.',
                    Gate.spec => 'The spec is waiting for your approval.',
                    Gate.merge => 'PR #${run.prNumber} is ready. Agents never merge on their own.',
                    Gate.budget => 'This task used its token budget.',
                  }, style: const TextStyle(fontSize: 13)),
                ),
                OutlinedButton(
                  key: const Key('chats.reject'),
                  onPressed: () => rejectWithReason(context, ref, run),
                  child: Text(run.gate == Gate.budget ? 'Stop task' : 'Request changes'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  key: const Key('chats.approve'),
                  onPressed: () => unawaited(ref.read(agentActionsProvider).approve(run)),
                  child: Text(gateAction(run.gate!)),
                ),
              ],
            ),
          ),
        Container(
          padding: const EdgeInsets.fromLTRB(22, 12, 22, 14),
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: AppColors.border)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('chats.input'),
                      controller: _input,
                      minLines: 1,
                      maxLines: 4,
                      decoration: const InputDecoration(
                        hintText: 'Message the thread, or @dev, @qa … to ask one agent',
                      ),
                      onSubmitted: (_) => _send(roles),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    key: const Key('chats.send'),
                    onPressed: () => _send(roles),
                    child: const Text('Send'),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'Agents reply in this thread and post their handoffs here.',
                style: TextStyle(fontSize: 11.5, color: AppColors.textFaint),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MessageView extends StatefulWidget {
  const _MessageView({required this.message, required this.roles});
  final AgentMessage message;
  final List<AgentRole> roles;

  @override
  State<_MessageView> createState() => _MessageViewState();
}

class _MessageViewState extends State<_MessageView> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final m = widget.message;
    final time = TimeOfDay.fromDateTime(m.createdAt).format(context);
    if (m.kind == MessageKind.event) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            const Expanded(child: Divider()),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(m.text, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
            ),
            const Expanded(child: Divider()),
          ],
        ),
      );
    }
    if (m.isFromUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 6),
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            decoration: BoxDecoration(
              color: AppColors.accentBg,
              borderRadius: BorderRadius.circular(AppRadii.lg),
              border: Border.all(color: const Color(0xFF253A63)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(m.text, style: const TextStyle(fontSize: 13.5, height: 1.4)),
                const SizedBox(height: 4),
                Text('You · $time', style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
              ],
            ),
          ),
        ),
      );
    }
    final role = roleOrCustom(m.from, widget.roles);
    final to = m.to == null ? null : roleOrCustom(m.to!, widget.roles).name;
    final lines = m.text.split('\n');
    final long = m.kind == MessageKind.handoff && lines.length > 5;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AgentAvatar(role: role, size: 28),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${role.name} · $time${to == null ? '' : '  →  $to'}',
                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
                const SizedBox(height: 4),
                if (m.kind == MessageKind.handoff)
                  Container(
                    width: double.infinity,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: AppColors.card,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      border: Border.all(color: AppColors.borderStrong),
                    ),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        border: Border(left: BorderSide(color: Color(role.color), width: 3)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(switch (m.handoff) {
                                HandoffKind.spec => 'Spec',
                                HandoffKind.plan => 'Plan',
                                HandoffKind.design => 'Design',
                                HandoffKind.report => 'Report',
                                HandoffKind.review => 'Review',
                                null => 'Handoff',
                              }, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                              const Spacer(),
                              if (long)
                                TextButton(
                                  onPressed: () => setState(() => _open = !_open),
                                  child: Text(_open ? 'Less' : 'Open'),
                                ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          SelectableText(
                            long && !_open ? '${lines.take(5).join('\n')}\n…' : m.text,
                            style: const TextStyle(fontSize: 13, height: 1.45, color: AppColors.textBody),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  SelectableText(m.text, style: const TextStyle(fontSize: 13.5, height: 1.45)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ThreadInfo extends ConsumerWidget {
  const _ThreadInfo({required this.thread});
  final AgentThread thread;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final roles = ref.watch(agentRolesProvider);
    final runs = ref.watch(agentRunsProvider).value ?? const <AgentRun>[];
    final run = runs.where((r) => r.id == thread.runId).firstOrNull;
    Widget heading(String t) => Padding(
      padding: const EdgeInsets.only(bottom: 8, top: 4),
      child: Text(
        t,
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textMuted),
      ),
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      children: [
        heading('In this chat'),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              InitialsAvatar('YO', size: 24),
              SizedBox(width: 10),
              Text('You', style: TextStyle(fontSize: 13)),
            ],
          ),
        ),
        for (final id in thread.participants)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                AgentAvatar(
                  role: roleOrCustom(id, roles),
                  size: 24,
                  state: run != null && activeRoleOf(run) == id ? agentStateOf(run) : AgentState.idle,
                ),
                const SizedBox(width: 10),
                Expanded(child: Text(roleOrCustom(id, roles).name, style: const TextStyle(fontSize: 13))),
              ],
            ),
          ),
        if (run != null) ...[
          const SizedBox(height: 16),
          heading('Linked task'),
          Text(
            '${run.issueNumber == null ? '' : '#${run.issueNumber} '}${run.title}',
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
          ),
          const SizedBox(height: 4),
          Text(stepLabel(run.step), style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
          const SizedBox(height: 8),
          OutlinedButton(
            key: const Key('chats.openTask'),
            onPressed: () => showRunDrawer(context, run.id),
            child: const Text('Open task'),
          ),
          const SizedBox(height: 16),
          heading('Tokens'),
          Text('${formatTokens(run.usage.weighted)} used', style: const TextStyle(fontSize: 13)),
        ],
        const SizedBox(height: 16),
        const Text(
          'Agents talk through short handoff notes, not whole transcripts, which keeps token use low.',
          style: TextStyle(fontSize: 12, color: AppColors.textFaint, height: 1.4),
        ),
      ],
    );
  }
}
