import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/project_colors.dart';
import '../../../core/providers.dart';
import '../../../core/router/routes.dart';
import '../../../core/shell/top_panel.dart';
import '../../../core/theme/app_theme.dart';
import 'notes_controller.dart';
import 'panel_scope.dart';
import 'todos_view.dart';

/// Open tasks from any screen (title bar, Ctrl+Shift+D): quick add and
/// complete.
Future<void> showTodoPanel(BuildContext context) =>
    showTopPanel<void>(context, key: const Key('todoPanel'), child: const _TodoPanel());

class _TodoPanel extends ConsumerStatefulWidget {
  const _TodoPanel();

  @override
  ConsumerState<_TodoPanel> createState() => _TodoPanelState();
}

class _TodoPanelState extends ConsumerState<_TodoPanel> {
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
    final now = DateTime.now();
    await ref
        .read(notesRepoProvider)
        .upsertTodo(
          Todo(
            id: 'todo-${now.microsecondsSinceEpoch}',
            title: text,
            projectId: panelProjectId(ref),
            createdAt: now,
            updatedAt: now,
          ),
        );
  }

  @override
  Widget build(BuildContext context) {
    final scope = ref.watch(panelScopeProvider);
    final mine = panelProjects(ref);
    final projects = ref.watch(projectsProvider).value ?? const <Project>[];
    final now = DateTime.now();
    final sections = sortTodos([
      for (final t in ref.watch(todosProvider).value ?? const <Todo>[])
        if (scope == PanelScope.all || mine.contains(t.projectId)) t,
    ], now);
    final list = [...sections.overdue, ...sections.open];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PanelHeader(title: 'Todos'),
        const SizedBox(height: 14),
        TextField(
          key: const Key('todoPanel.add'),
          controller: _add,
          focusNode: _focus,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'New task… ⏎', isDense: true),
          onSubmitted: _save,
        ),
        const SizedBox(height: 8),
        if (list.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Text(
              'Nothing to do',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: AppColors.textMuted),
            ),
          )
        else ...[
          const Text(
            'Click the circle to complete',
            style: TextStyle(fontSize: 11.5, color: AppColors.textFaint),
          ),
          const SizedBox(height: 4),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final t in list)
                  Padding(
                    key: Key('todoPanel.${t.id}'),
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        TodoCheck(t),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                t.firstLine,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13),
                              ),
                              const SizedBox(height: 2),
                              Row(
                                children: [
                                  if (t.projectId != null) ...[
                                    ProjectSwatch(t.projectId!),
                                    const SizedBox(width: 6),
                                  ],
                                  Flexible(
                                    child: Text(
                                      t.projectId == null
                                          ? 'General'
                                          : projects.where((p) => p.id == t.projectId).firstOrNull?.label ??
                                                t.projectId!,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          todoDate(t),
                          style: TextStyle(
                            fontSize: 11.5,
                            color: t.isOverdue(now) ? AppColors.dangerText : AppColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            key: const Key('todoPanel.all'),
            onPressed: () {
              final router = GoRouter.of(context);
              Navigator.of(context).pop();
              router.go('${AppRoute.notes.path}?view=todos');
            },
            child: const Text('Open todos →'),
          ),
        ),
      ],
    );
  }
}
