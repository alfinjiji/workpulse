import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/link_opener.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import 'notes_controller.dart';
import 'sticky_dialog.dart';

/// Deletes [sticky]; the snackbar offers Undo.
Future<void> deleteStickyWithUndo(BuildContext context, WidgetRef ref, Sticky sticky) async {
  final repo = ref.read(notesRepoProvider);
  final messenger = ScaffoldMessenger.of(context);
  await repo.deleteSticky(sticky.id);
  messenger.showSnackBar(
    SnackBar(
      content: const Text('Sticky deleted'),
      // With an action a SnackBar stays until dismissed; Undo times out.
      persist: false,
      duration: const Duration(seconds: 6),
      action: SnackBarAction(label: 'Undo', onPressed: () => repo.upsertSticky(sticky)),
    ),
  );
}

/// The whole sticky [id] in a dialog, stepping through [ids] with the arrows.
Future<void> showStickyView(BuildContext context, {required List<String> ids, required String id}) =>
    showDialog<void>(
      context: context,
      builder: (_) => StickyViewDialog(ids: ids, id: id),
    );

class StickyViewDialog extends ConsumerStatefulWidget {
  const StickyViewDialog({super.key, required this.ids, required this.id});

  /// The list it was opened from, in order.
  final List<String> ids;
  final String id;

  @override
  ConsumerState<StickyViewDialog> createState() => _StickyViewDialogState();
}

class _StickyViewDialogState extends ConsumerState<StickyViewDialog> {
  late var _index = widget.ids.indexOf(widget.id).clamp(0, widget.ids.length - 1);

  void _step(int by) => setState(() => _index = (_index + by) % widget.ids.length);

  @override
  Widget build(BuildContext context) {
    final stickies = ref.watch(stickiesProvider).value ?? const <Sticky>[];
    final sticky = stickies.where((s) => s.id == widget.ids[_index]).firstOrNull;
    // Deleted elsewhere (another device, the edit dialog).
    if (sticky == null) return const SizedBox.shrink();
    final due = sticky.due;
    final many = widget.ids.length > 1;
    return CallbackShortcuts(
      bindings: {
        if (many) const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _step(-1),
        if (many) const SingleActivator(LogicalKeyboardKey.arrowRight): () => _step(1),
      },
      child: Dialog(
        key: const Key('sticky.view'),
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 56),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: stickyColor(sticky.color),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        [
                          sticky.projectId ?? 'General',
                          if (due != null) 'Due ${due.day}/${due.month}',
                        ].join(' · '),
                        style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      autofocus: true,
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close, size: 16),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Flexible(
                  child: SingleChildScrollView(
                    child: SelectableText(
                      sticky.text,
                      key: const Key('sticky.view.text'),
                      style: const TextStyle(fontSize: 15, height: 1.5, color: AppColors.text),
                    ),
                  ),
                ),
                const SizedBox(height: 22),
                Row(
                  children: [
                    if (many) ...[
                      IconButton(
                        key: const Key('sticky.view.previous'),
                        tooltip: 'Previous sticky',
                        onPressed: () => _step(-1),
                        icon: const Icon(Icons.chevron_left, size: 18),
                      ),
                      Text(
                        '${_index + 1} of ${widget.ids.length}',
                        style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                      ),
                      IconButton(
                        key: const Key('sticky.view.next'),
                        tooltip: 'Next sticky',
                        onPressed: () => _step(1),
                        icon: const Icon(Icons.chevron_right, size: 18),
                      ),
                    ],
                    const Spacer(),
                    TextButton(
                      key: const Key('sticky.view.copy'),
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.of(context);
                        await ref.read(linkOpenerProvider).copy(sticky.text);
                        messenger.showSnackBar(const SnackBar(content: Text('Copied the sticky')));
                      },
                      child: const Text('Copy'),
                    ),
                    const SizedBox(width: 12),
                    TextButton(
                      key: const Key('sticky.view.delete'),
                      onPressed: () {
                        unawaited(deleteStickyWithUndo(context, ref, sticky));
                        Navigator.of(context).pop();
                      },
                      child: const Text('Delete', style: TextStyle(color: AppColors.dangerText)),
                    ),
                    const SizedBox(width: 12),
                    FilledButton(
                      key: const Key('sticky.view.edit'),
                      style: FilledButton.styleFrom(minimumSize: const Size(0, 34)),
                      onPressed: () => showDialog<bool>(
                        context: context,
                        builder: (_) =>
                            StickyDialog(sticky: sticky, color: sticky.color, position: sticky.position),
                      ),
                      child: const Text('Edit'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
