import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/router/routes.dart';
import '../../../core/shell/top_panel.dart';
import '../../../core/theme/app_theme.dart';
import 'notes_controller.dart';
import 'panel_scope.dart';
import 'sticky_dialog.dart';
import 'sticky_view_dialog.dart';

/// Stickies from any screen (title bar, Ctrl+Shift+S): quick add, open one,
/// or go to the board.
Future<void> showStickyPanel(BuildContext context) async {
  final picked = await showTopPanel<({List<String> ids, String id})>(
    context,
    key: const Key('stickyPanel'),
    child: const _StickyPanel(),
  );
  if (picked == null || !context.mounted) return;
  await showStickyView(context, ids: picked.ids, id: picked.id);
}

class _StickyPanel extends ConsumerStatefulWidget {
  const _StickyPanel();

  @override
  ConsumerState<_StickyPanel> createState() => _StickyPanelState();
}

class _StickyPanelState extends ConsumerState<_StickyPanel> {
  final _add = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _add.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _save(String text) async {
    if (text.trim().isEmpty) return;
    _add.clear();
    _focus.requestFocus();
    final all = ref.read(stickiesProvider).value ?? const <Sticky>[];
    await ref
        .read(notesRepoProvider)
        .upsertSticky(
          Sticky(
            id: 'sticky-${DateTime.now().microsecondsSinceEpoch}',
            text: text.trim(),
            projectId: panelProjectId(ref),
            position: all.fold(0, (n, s) => s.position >= n ? s.position + 1 : n),
            updatedAt: DateTime.now(),
          ),
        );
  }

  @override
  Widget build(BuildContext context) {
    final scope = ref.watch(panelScopeProvider);
    final mine = panelProjects(ref);
    final list = [
      for (final s in ref.watch(stickiesProvider).value ?? const <Sticky>[])
        if (scope == PanelScope.all || mine.contains(s.projectId)) s,
    ]..sort((a, b) => a.position.compareTo(b.position));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PanelHeader(title: 'Sticky notes'),
        const SizedBox(height: 14),
        TextField(
          key: const Key('stickyPanel.add'),
          controller: _add,
          focusNode: _focus,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'New sticky… ⏎', isDense: true),
          onSubmitted: _save,
        ),
        const SizedBox(height: 8),
        if (list.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Text(
              'No stickies yet',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: AppColors.textMuted),
            ),
          )
        else
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final s in list)
                  InkWell(
                    key: Key('stickyPanel.${s.id}'),
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                    onTap: () => Navigator.of(context).pop((ids: [for (final x in list) x.id], id: s.id)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                      child: Row(
                        children: [
                          Container(width: 3, height: 18, color: stickyColor(s.color)),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              s.text.split('\n').first,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                          if (s.due case final due?) ...[
                            const SizedBox(width: 8),
                            Text(
                              '${due.day}/${due.month}',
                              style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            key: const Key('stickyPanel.board'),
            onPressed: () {
              final router = GoRouter.of(context);
              Navigator.of(context).pop();
              router.go('${AppRoute.notes.path}?view=sticky');
            },
            child: const Text('Open sticky board →'),
          ),
        ),
      ],
    );
  }
}
