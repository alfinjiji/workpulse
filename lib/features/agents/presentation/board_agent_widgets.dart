import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/agent_avatar.dart';
import 'agents_controller.dart';
import 'requirement_controller.dart';
import 'run_drawer.dart';

// The board's agent parts (#93), shown only with Agents (beta) on.

/// Under a card: the agent working on it, what it is doing and its tokens.
/// Tapping opens the run drawer.
class CardAgentStrip extends ConsumerWidget {
  const CardAgentStrip({super.key, required this.projectId, required this.item});
  final String projectId;
  final BoardItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final number = item.number;
    final run = number == null ? null : ref.watch(agentRunByIssueProvider((projectId, number)));
    if (run == null) return const SizedBox.shrink();
    final role = roleOrCustom(activeRoleOf(run), ref.watch(agentRolesProvider));
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Semantics(
        button: true,
        label: 'Agent run for #$number',
        child: InkWell(
          key: Key('card.agent.${item.id}'),
          borderRadius: BorderRadius.circular(AppRadii.sm),
          onTap: () => showRunDrawer(context, run.id),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                AgentAvatar(role: role, size: 18, state: agentStateOf(run)),
                const SizedBox(width: 6),
                Flexible(child: RunStatusPill(run)),
                const SizedBox(width: 6),
                Text(
                  formatTokens(run.usage.weighted),
                  style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The card's "Assign agent" menu: adds the `agent:<role>` label. With
/// [child] that is the menu's button (the run drawer), else a small icon.
class AssignAgentButton extends ConsumerWidget {
  const AssignAgentButton({super.key, required this.projectId, required this.item, this.child});
  final String projectId;
  final BoardItem item;
  final Widget? child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final roles = ref.watch(agentRolesProvider);
    final current = roleFromLabels(item.labels);
    return PopupMenuButton<String>(
      key: child == null ? Key('card.assign.${item.id}') : const Key('runDrawer.assign'),
      tooltip: 'Assign agent',
      color: AppColors.surface,
      padding: EdgeInsets.zero,
      iconSize: 15,
      borderRadius: BorderRadius.circular(AppRadii.md),
      constraints: const BoxConstraints(minWidth: 220),
      icon: child == null ? const Icon(Icons.smart_toy_outlined, color: AppColors.textMuted) : null,
      onSelected: (roleId) async {
        // Held now: the drawer's button is gone once the run is queued.
        final messenger = ScaffoldMessenger.of(context);
        final name = roleOrCustom(roleId, roles).name;
        final failure = await ref.read(agentActionsProvider).assign(projectId, item, roleId);
        messenger.showSnackBar(SnackBar(content: Text(failure?.message ?? 'Assigned to the $name')));
      },
      itemBuilder: (_) => [
        const PopupMenuItem<String>(
          enabled: false,
          height: 30,
          child: Text('Assign agent', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
        ),
        for (final r in roles)
          if (codingRoleIds.contains(r.id) || r.id == qaEngineer.id || r.isCustom)
            PopupMenuItem<String>(
              key: Key('assign.${r.id}'),
              value: r.id,
              height: 36,
              child: Row(
                children: [
                  AgentAvatar(role: r, size: 20),
                  const SizedBox(width: 10),
                  Expanded(child: Text(r.name, style: const TextStyle(fontSize: 13))),
                  if (r.id == current) const Icon(Icons.check, size: 14, color: AppColors.accentSoft),
                ],
              ),
            ),
      ],
      child: child,
    );
  }
}

/// Above Backlog's cards: the project's auto-pick switch.
class BacklogAgentBar extends ConsumerWidget {
  const BacklogAgentBar({super.key, required this.projectId});
  final String projectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(autoPickProvider(projectId));
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.borderStrong)),
      ),
      child: Row(
        children: [
          AgentAvatar(role: principalEngineer, size: 18, state: on ? AgentState.working : AgentState.idle),
          const SizedBox(width: 8),
          Expanded(
            child: Tooltip(
              message: on
                  ? 'The principal engineer picks up spec:approved and agent-ok issues'
                  : 'Assign an agent on each card yourself',
              child: Text(
                on ? 'Auto-pick on' : 'Auto-pick off',
                style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
            ),
          ),
          Transform.scale(
            scale: .75,
            child: Switch(
              key: const Key('board.autoPick'),
              value: on,
              activeTrackColor: AppColors.accent,
              inactiveTrackColor: AppColors.navActive,
              onChanged: (v) => ref.read(agentActionsProvider).setAutoPick(projectId, v),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Add requirement" under Backlog's cards and "Ask requirement engineer" in
/// the board header: both open a new requirement chat.
class AskRequirementButton extends ConsumerWidget {
  const AskRequirementButton({super.key, this.compact = false});
  final bool compact;

  void _open(BuildContext context, WidgetRef ref) {
    ref.read(requirementThreadProvider.notifier).select(null);
    context.go(AppRoute.requirement.path);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => compact
      ? TextButton.icon(
          key: const Key('board.addRequirement'),
          onPressed: () => _open(context, ref),
          icon: const Icon(Icons.add, size: 14),
          label: const Text('Add requirement'),
        )
      : OutlinedButton.icon(
          key: const Key('board.askRequirement'),
          onPressed: () => _open(context, ref),
          icon: const AgentAvatar(role: requirementEngineer, size: 18),
          label: const Text('Ask requirement engineer'),
        );
}
