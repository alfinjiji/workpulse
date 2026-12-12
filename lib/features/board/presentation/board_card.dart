import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';

Color linkedPrColor(LinkedPrStatus s) => switch (s) {
  LinkedPrStatus.checksRunning => AppColors.warning,
  LinkedPrStatus.checksFailed || LinkedPrStatus.changesRequested => AppColors.danger,
  LinkedPrStatus.approved || LinkedPrStatus.open => AppColors.success,
  LinkedPrStatus.merged => AppColors.purple,
};

/// One card on the board: number, assignee, title, labels, PR chip,
/// Draft badge, and its sync state.
class BoardCard extends StatelessWidget {
  const BoardCard({
    super.key,
    required this.item,
    required this.initialsFor,
    required this.onRetry,
    required this.onConvert,
    this.onOpen,
    this.dragging = false,
    this.dimmed = false,
    this.showRepo = false,
    this.labelColors = const {},
    this.agentAction,
    this.agentStrip,
  });

  final BoardItem item;
  final String Function(String login) initialsFor;
  final VoidCallback onRetry;
  final VoidCallback onConvert;

  /// Opens the Edit task dialog.
  final VoidCallback? onOpen;
  final bool dragging;
  final bool dimmed;

  /// Prefix the number with the repo (`be#12`) on a combined project's board.
  final bool showRepo;

  /// GitHub's colour (`rrggbb`) of each label.
  final Map<String, String> labelColors;

  /// Agents (beta): the Assign agent button (top row) and the agent's run
  /// (bottom). Null when Agents is off.
  final Widget? agentAction;
  final Widget? agentStrip;

  @override
  Widget build(BuildContext context) {
    final failed = item.syncState == SyncState.failed;
    final isBug = item.labels.contains('bug');
    final borderColor = dragging
        ? const Color(0xFF3B5BA8)
        : failed || isBug
        ? AppColors.dangerBorder
        : AppColors.borderStrong;

    final card = Opacity(
      opacity: dimmed ? .7 : 1,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: item.isDraft ? AppColors.surface : AppColors.card,
          borderRadius: BorderRadius.circular(AppRadii.lg),
          border: Border.all(color: borderColor),
          boxShadow: dragging
              ? const [BoxShadow(color: Color(0x59000000), blurRadius: 24, offset: Offset(0, 8))]
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (item.isDraft)
                  const Row(
                    children: [
                      Icon(Icons.description_outlined, size: 12, color: AppColors.textSecondary),
                      SizedBox(width: 6),
                      Text(
                        'Draft',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  )
                else if (item.number == null)
                  Text('New issue', style: AppText.mono.copyWith(color: AppColors.textMuted))
                else
                  Text(
                    '${showRepo && item.repo != null ? item.repo!.name : ''}#${item.number}',
                    style: AppText.mono.copyWith(color: AppColors.textMuted),
                  ),
                const Spacer(),
                if (agentAction != null) SizedBox(width: 26, height: 22, child: agentAction),
                if (item.assignees.isNotEmpty)
                  Tooltip(
                    message: item.assignees.join(', '),
                    child: InitialsAvatar(initialsFor(item.assignees.first)),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(item.title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500, height: 1.35)),
            if (item.labels.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [for (final l in item.labels) LabelChip(l, hex: labelColors[l])],
              ),
            ],
            if (item.linkedPr case final pr?) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF10151C),
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  border: Border.all(color: AppColors.borderStrong),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(color: linkedPrColor(pr.status), shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        'PR #${pr.number}${pr.summary == null ? '' : ' · ${pr.summary}'}',
                        overflow: TextOverflow.ellipsis,
                        style: AppText.mono.copyWith(color: AppColors.textBody),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            ?agentStrip,
            if (item.isDraft) ...[
              const SizedBox(height: 6),
              InkWell(
                onTap: onConvert,
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    'Convert to issue',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.accentSoft),
                  ),
                ),
              ),
            ],
            if (item.syncState == SyncState.syncing) ...[
              const SizedBox(height: 8),
              const Row(
                children: [
                  Icon(Icons.sync, size: 13, color: AppColors.textMuted),
                  SizedBox(width: 8),
                  Text('Syncing to GitHub…', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                ],
              ),
            ],
            if (failed) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  const Icon(Icons.error_outline, size: 13, color: AppColors.dangerText),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      item.syncError ?? "Move didn't sync to GitHub",
                      style: const TextStyle(fontSize: 12, color: AppColors.dangerText),
                    ),
                  ),
                  InkWell(
                    onTap: onRetry,
                    child: const Text(
                      'Retry',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.dangerText,
                        decoration: TextDecoration.underline,
                        decorationColor: AppColors.dangerText,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
    if (onOpen == null) return card;
    return Semantics(
      button: true,
      label: 'Edit ${item.number == null ? item.title : '#${item.number}'}',
      child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onOpen, child: card),
    );
  }
}
