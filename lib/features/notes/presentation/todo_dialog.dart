import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/layout/phone_scope.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';

/// Create or edit a task. Ctrl+Enter saves.
class TodoDialog extends ConsumerStatefulWidget {
  const TodoDialog({super.key, this.todo, this.projectId});

  final Todo? todo;

  /// The project a new task starts on.
  final String? projectId;

  @override
  ConsumerState<TodoDialog> createState() => _TodoDialogState();
}

class _TodoDialogState extends ConsumerState<TodoDialog> {
  late final _text = TextEditingController(text: widget.todo?.title ?? '');
  late String? _project = widget.todo == null ? widget.projectId : widget.todo!.projectId;
  late DateTime? _due = widget.todo?.due;
  var _saving = false;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  bool get _canSave => _text.text.trim().isNotEmpty && !_saving;

  Future<void> _save() async {
    if (!_canSave) return;
    _saving = true;
    final old = widget.todo;
    final now = DateTime.now();
    await ref
        .read(notesRepoProvider)
        .upsertTodo(
          old?.edited(title: _text.text, projectId: _project, due: _due) ??
              Todo(
                id: 'todo-${now.microsecondsSinceEpoch}',
                title: _text.text,
                projectId: _project,
                due: _due,
                createdAt: now,
                updatedAt: now,
              ),
        );
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _pickDue() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 3, 12, 31),
      initialDate: _due ?? now,
    );
    if (d != null) setState(() => _due = d);
  }

  @override
  Widget build(BuildContext context) {
    final projects = ref.watch(projectsProvider).value ?? const <Project>[];
    final editing = widget.todo != null;
    final due = _due;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _save,
        const SingleActivator(LogicalKeyboardKey.numpadEnter, control: true): _save,
      },
      child: AppDialog(
        title: editing ? 'Edit task' : 'New task',
        width: 480,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const FieldLabel('Task'),
            TextField(
              key: const Key('todo.text'),
              controller: _text,
              autofocus: true,
              minLines: 3,
              maxLines: 8,
              keyboardType: TextInputType.multiline,
              decoration: const InputDecoration(hintText: 'What needs doing?'),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String?>(
                    key: const Key('todo.project'),
                    initialValue: _project,
                    dropdownColor: AppColors.surface,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Project'),
                    items: [
                      const DropdownMenuItem(value: null, child: Text('General')),
                      for (final p in projects) DropdownMenuItem(value: p.id, child: Text(p.label)),
                      // A project that is no longer linked stays selectable.
                      if (_project != null && !projects.any((p) => p.id == _project))
                        DropdownMenuItem(value: _project, child: Text(_project!)),
                    ],
                    onChanged: (v) => setState(() => _project = v),
                  ),
                ),
                const SizedBox(width: 12),
                OutlinedButton.icon(
                  key: const Key('todo.due'),
                  onPressed: _pickDue,
                  icon: const Icon(Icons.event, size: 16),
                  label: Text(due == null ? 'Due date' : 'Due ${due.day}/${due.month}'),
                ),
                if (due != null)
                  IconButton(
                    tooltip: 'Clear due date',
                    onPressed: () => setState(() => _due = null),
                    icon: const Icon(Icons.close, size: 16),
                  ),
              ],
            ),
          ],
        ),
        footer: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            // No hardware keyboard to speak of on a phone.
            if (isPhone(context))
              const Spacer()
            else
              const Expanded(
                child: Text('Ctrl+Enter saves', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
              ),
            OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
            const SizedBox(width: 12),
            FilledButton(
              key: const Key('todo.save'),
              onPressed: _canSave ? _save : null,
              child: Text(editing ? 'Save' : 'Add task'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Asks, then deletes [todo].
Future<void> deleteTodoWithConfirm(BuildContext context, WidgetRef ref, Todo todo) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialog) => AppDialog(
      title: 'Delete this task?',
      width: 420,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            todo.firstLine,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.text),
          ),
          const SizedBox(height: 8),
          const Text("This can't be undone.", style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
        ],
      ),
      footer: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          OutlinedButton(onPressed: () => Navigator.of(dialog).pop(false), child: const Text('Cancel')),
          const SizedBox(width: 12),
          FilledButton(
            key: const Key('todo.confirmDelete'),
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.of(dialog).pop(true),
            child: const Text('Delete task'),
          ),
        ],
      ),
    ),
  );
  if (ok == true) await ref.read(notesRepoProvider).deleteTodo(todo.id);
}
