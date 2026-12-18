import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/layout/phone_scope.dart';

import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/project_colors.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import 'todo_dialog.dart';

/// The round check that completes a task, or reopens a done one.
class TodoCheck extends ConsumerWidget {
  const TodoCheck(this.todo, {super.key});
  final Todo todo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final label = '${todo.done ? 'Reopen' : 'Complete'} ${todo.firstLine}';
    return Semantics(
      button: true,
      checked: todo.done,
      label: label,
      excludeSemantics: true,
      child: InkWell(
        key: Key('todo.check.${todo.id}'),
        customBorder: const CircleBorder(),
        onTap: () =>
            unawaited(ref.read(notesRepoProvider).upsertTodo(todo.completed(!todo.done, DateTime.now()))),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Icon(
            todo.done ? Icons.check_circle : Icons.circle_outlined,
            size: 18,
            color: todo.done ? AppColors.success : AppColors.textMuted,
          ),
        ),
      ),
    );
  }
}

/// `dd/mm` of the due date, or of when a done task was completed.
String todoDate(Todo t) {
  final d = t.done ? t.doneAt ?? t.due : t.due;
  return d == null ? '' : '${d.day}/${d.month}';
}

/// The Notes screen's Todos tab: Overdue, Open and Completed.
class TodosView extends ConsumerStatefulWidget {
  const TodosView({super.key, required this.todos, required this.onNew});

  /// Already narrowed by the project filter.
  final List<Todo> todos;
  final VoidCallback onNew;

  @override
  ConsumerState<TodosView> createState() => _TodosViewState();
}

class _TodosViewState extends ConsumerState<TodosView> {
  var _showCompleted = true;

  @override
  Widget build(BuildContext context) {
    final projects = ref.watch(projectsProvider).value ?? const <Project>[];
    final now = DateTime.now();
    final sections = sortTodos(widget.todos, now);

    if (widget.todos.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Nothing to do', style: TextStyle(fontSize: 15, color: AppColors.textMuted)),
            const SizedBox(height: 14),
            OutlinedButton(
              key: const Key('todos.emptyNew'),
              onPressed: widget.onNew,
              child: const Text('+ New task'),
            ),
          ],
        ),
      );
    }

    String projectName(String? id) =>
        id == null ? 'General' : projects.where((p) => p.id == id).firstOrNull?.label ?? id;

    final phone = isPhone(context);

    // Phone: title over "project · date"; tap to edit, bin to delete.
    Widget phoneRow(Todo t) => InkWell(
      key: Key('todo.${t.id}'),
      onTap: () => showDialog<void>(
        context: context,
        builder: (_) => TodoDialog(todo: t),
      ),
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(vertical: 6),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: AppColors.border)),
        ),
        child: Row(
          children: [
            TodoCheck(t),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t.firstLine,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      color: t.done ? AppColors.textFaint : AppColors.text,
                      decoration: t.done ? TextDecoration.lineThrough : null,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      if (t.projectId != null) ...[ProjectSwatch(t.projectId!), const SizedBox(width: 6)],
                      Flexible(
                        child: Text(
                          projectName(t.projectId),
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                        ),
                      ),
                      if (todoDate(t).isNotEmpty)
                        Text(
                          ' · ${todoDate(t)}',
                          style: TextStyle(
                            fontSize: 12,
                            color: t.isOverdue(now) ? AppColors.dangerText : AppColors.textMuted,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            IconButton(
              key: Key('todo.delete.${t.id}'),
              tooltip: 'Delete task',
              icon: const Icon(Icons.delete_outline, size: 20, color: AppColors.textFaint),
              onPressed: () => unawaited(deleteTodoWithConfirm(context, ref, t)),
            ),
          ],
        ),
      ),
    );

    Widget row(Todo t) => phone
        ? phoneRow(t)
        : Container(
            key: Key('todo.${t.id}'),
            padding: const EdgeInsets.symmetric(vertical: 7),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: AppColors.border)),
            ),
            child: Row(
              children: [
                TodoCheck(t),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    t.firstLine,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: t.done ? AppColors.textFaint : AppColors.text,
                      decoration: t.done ? TextDecoration.lineThrough : null,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 140,
                  child: Row(
                    children: [
                      if (t.projectId != null) ...[ProjectSwatch(t.projectId!), const SizedBox(width: 7)],
                      Expanded(
                        child: Text(
                          projectName(t.projectId),
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  width: 48,
                  child: Text(
                    todoDate(t),
                    style: TextStyle(
                      fontSize: 12,
                      color: t.isOverdue(now) ? AppColors.dangerText : AppColors.textMuted,
                    ),
                  ),
                ),
                _RowAction(
                  key: Key('todo.edit.${t.id}'),
                  tooltip: 'Edit task',
                  icon: Icons.edit_outlined,
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => TodoDialog(todo: t),
                  ),
                ),
                const SizedBox(width: 4),
                _RowAction(
                  key: Key('todo.delete.${t.id}'),
                  tooltip: 'Delete task',
                  icon: Icons.delete_outline,
                  onPressed: () => unawaited(deleteTodoWithConfirm(context, ref, t)),
                ),
              ],
            ),
          );

    Widget heading(String text, int count, {Color color = AppColors.textMuted}) => Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 4),
      child: Text('$text ($count)', style: AppText.overline.copyWith(color: color)),
    );

    return ListView(
      padding: phone ? const EdgeInsets.fromLTRB(16, 0, 8, 96) : const EdgeInsets.fromLTRB(24, 16, 24, 24),
      children: [
        if (!phone)
          const Text(
            'Click the circle to complete or reopen a task',
            style: TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
        if (sections.overdue.isNotEmpty) ...[
          heading('OVERDUE', sections.overdue.length, color: AppColors.dangerText),
          for (final t in sections.overdue) row(t),
        ],
        if (sections.open.isNotEmpty) ...[
          heading('OPEN', sections.open.length),
          for (final t in sections.open) row(t),
        ],
        if (sections.completed.isNotEmpty) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: InkWell(
              key: const Key('todos.completed'),
              onTap: () => setState(() => _showCompleted = !_showCompleted),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Icon(
                      _showCompleted ? Icons.expand_more : Icons.chevron_right,
                      size: 16,
                      color: AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(width: 4),
                  heading('COMPLETED', sections.completed.length),
                ],
              ),
            ),
          ),
          if (_showCompleted)
            for (final t in sections.completed) row(t),
        ],
      ],
    );
  }
}

/// A small borderless icon button in a row.
class _RowAction extends StatelessWidget {
  const _RowAction({super.key, required this.tooltip, required this.icon, required this.onPressed});
  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    onPressed: onPressed,
    style: IconButton.styleFrom(
      minimumSize: const Size(26, 26),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    icon: Icon(icon, size: 16, color: AppColors.textMuted),
  );
}
