import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../../core/widgets/markdown_view.dart';
import 'board_controller.dart';

/// Create an issue in the repo (added to the board) or a draft on the board.
/// Pops with the created [BoardItem].
class NewTaskDialog extends ConsumerStatefulWidget {
  const NewTaskDialog({
    super.key,
    required this.projectId,
    required this.repo,
    required this.columns,
    required this.initialColumn,
    this.me,
    this.repos = const [],
    this.labelColors = const {},
  });

  final String projectId;
  final RepoRef repo;

  /// Every repo of a combined project (the issue can go to any of them).
  final List<RepoRef> repos;
  final List<BoardColumn> columns;
  final String initialColumn;
  final String? me;

  /// GitHub label colours (`rrggbb`) of the board's labels.
  final Map<String, String> labelColors;

  @override
  ConsumerState<NewTaskDialog> createState() => _NewTaskDialogState();
}

class _NewTaskDialogState extends ConsumerState<NewTaskDialog> {
  final _title = TextEditingController();
  final _body = TextEditingController();
  late String _column = widget.initialColumn;
  late final List<String> _assignees = [?widget.me];
  final List<String> _labels = [];
  late RepoRef _repo = widget.repo;
  bool _draft = false;
  bool _preview = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _title.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  String get _columnName => widget.columns.firstWhere((c) => c.id == _column).name;

  Future<void> _create() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await ref
        .read(boardActionsProvider)
        .create(
          widget.projectId,
          NewTask(
            title: _title.text,
            body: _body.text,
            statusOptionId: _column,
            asDraft: _draft,
            labels: List.of(_labels),
            assignees: List.of(_assignees),
            repo: _repo == widget.repo ? null : _repo,
          ),
        );
    if (!mounted) return;
    switch (result) {
      case Ok(:final value):
        Navigator.of(context).pop(value);
      case Err(:final error):
        setState(() {
          _busy = false;
          _error = error.message;
        });
    }
  }

  Future<void> _addTo(List<String> list, String what) async {
    final v = await askValue(context, what);
    if (v != null && !list.contains(v)) setState(() => list.add(v));
  }

  @override
  Widget build(BuildContext context) {
    final canCreate = _title.text.trim().isNotEmpty && !_busy;
    return AppDialog(
      title: 'New task',
      subtitle: Text(_repo.fullName, style: AppText.mono.copyWith(color: AppColors.textMuted)),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Segmented<bool>(
              semanticLabel: 'Task type',
              options: const {false: 'Issue in repo', true: 'Draft on board'},
              value: _draft,
              onChanged: (v) => setState(() => _draft = v),
            ),
          ),
          if (widget.repos.length > 1 && !_draft) ...[
            const SizedBox(height: 16),
            const FieldLabel('Repository'),
            Align(
              alignment: Alignment.centerLeft,
              child: Segmented<RepoRef>(
                key: const Key('newTask.repo'),
                semanticLabel: 'Repository',
                options: {for (final r in widget.repos) r: r.name},
                value: _repo,
                onChanged: (v) => setState(() => _repo = v),
              ),
            ),
          ],
          const SizedBox(height: 16),
          const FieldLabel('Title'),
          TextField(
            key: const Key('newTask.title'),
            controller: _title,
            autofocus: true,
            style: const TextStyle(fontSize: 14),
            onSubmitted: (_) => canCreate ? _create() : null,
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              const Expanded(child: FieldLabel('Description · Markdown')),
              Segmented<bool>(
                options: const {false: 'Write', true: 'Preview'},
                value: _preview,
                onChanged: (v) => setState(() => _preview = v),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (_preview)
            Container(
              constraints: const BoxConstraints(minHeight: 120),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.input,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(color: AppColors.borderInput),
              ),
              child: _body.text.trim().isEmpty
                  ? const Text(
                      'Nothing to preview',
                      style: TextStyle(fontSize: 13, color: AppColors.textFaint),
                    )
                  : MarkdownView(_body.text),
            )
          else
            TextField(
              key: const Key('newTask.body'),
              controller: _body,
              minLines: 5,
              maxLines: 10,
              style: AppText.mono.copyWith(fontSize: 13, color: AppColors.text),
            ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 16,
            runSpacing: 16,
            children: [
              SizedBox(
                width: 260,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const FieldLabel('Column (Status)'),
                    DropdownButtonFormField<String>(
                      key: const Key('newTask.column'),
                      initialValue: _column,
                      dropdownColor: AppColors.surface,
                      style: const TextStyle(fontSize: 14, color: AppColors.text),
                      items: [
                        for (final c in widget.columns) DropdownMenuItem(value: c.id, child: Text(c.name)),
                      ],
                      onChanged: (v) => setState(() => _column = v ?? _column),
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: 260,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const FieldLabel('Assignees'),
                    TaskChipList(
                      values: _assignees,
                      onRemove: (v) => setState(() => _assignees.remove(v)),
                      addLabel: '+ Add',
                      onAdd: () => _addTo(_assignees, 'assignee'),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const FieldLabel('Labels'),
          TaskChipList(
            values: _labels,
            onRemove: (v) => setState(() => _labels.remove(v)),
            addLabel: '+ Add label',
            onAdd: () => _addTo(_labels, 'label'),
            colors: widget.labelColors,
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: const TextStyle(fontSize: 13, color: AppColors.dangerText)),
          ],
        ],
      ),
      footer: Row(
        children: [
          Expanded(
            child: Text(
              _draft
                  ? "Adds a draft to the board's $_columnName column. You can convert it to an issue later."
                  : "Creates an issue in the repo and adds it to the board's $_columnName column.",
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ),
          const SizedBox(width: 12),
          OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          const SizedBox(width: 10),
          FilledButton(
            key: const Key('newTask.create'),
            onPressed: canCreate ? _create : null,
            child: Text(_busy ? 'Creating…' : 'Create task'),
          ),
        ],
      ),
    );
  }
}

/// Asks for one label / assignee; null if cancelled or empty.
Future<String?> askValue(BuildContext context, String what) async {
  final v = (await showDialog<String>(
    context: context,
    builder: (_) => AddValueDialog(what: what),
  ))?.trim();
  return v == null || v.isEmpty ? null : v;
}

/// Removable chips plus an "add" button (labels, assignees).
class TaskChipList extends StatelessWidget {
  const TaskChipList({
    super.key,
    required this.values,
    required this.onRemove,
    required this.addLabel,
    required this.onAdd,
    this.colors = const {},
  });

  final List<String> values;
  final ValueChanged<String> onRemove;
  final String addLabel;
  final VoidCallback onAdd;

  /// GitHub label colours (`rrggbb`) by value, for label chips.
  final Map<String, String> colors;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 6,
    runSpacing: 6,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      for (final v in values)
        if (LabelChip.colorOf(colors[v]) case final c?)
          InputChip(
            label: Text(
              v,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: LabelChip.textOn(c)),
            ),
            backgroundColor: c.withValues(alpha: .18),
            side: BorderSide(color: c.withValues(alpha: .5)),
            shape: const StadiumBorder(),
            deleteIconColor: LabelChip.textOn(c),
            onDeleted: () => onRemove(v),
            deleteButtonTooltipMessage: 'Remove $v',
            visualDensity: VisualDensity.compact,
          )
        else
          InputChip(
            label: Text(v, style: const TextStyle(fontSize: 12)),
            backgroundColor: AppColors.input,
            side: const BorderSide(color: AppColors.borderInput),
            shape: const StadiumBorder(),
            deleteIconColor: AppColors.textMuted,
            onDeleted: () => onRemove(v),
            deleteButtonTooltipMessage: 'Remove $v',
            visualDensity: VisualDensity.compact,
          ),
      TextButton(
        onPressed: onAdd,
        // Flush with the field label when there are no chips yet.
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 32),
          padding: values.isEmpty
              ? const EdgeInsets.only(right: 8)
              : const EdgeInsets.symmetric(horizontal: 8),
        ),
        child: Text(addLabel, style: const TextStyle(fontSize: 12)),
      ),
    ],
  );
}

/// One-field prompt used by [askValue].
class AddValueDialog extends StatefulWidget {
  const AddValueDialog({super.key, required this.what});
  final String what;

  @override
  State<AddValueDialog> createState() => _AddValueDialogState();
}

class _AddValueDialogState extends State<AddValueDialog> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Add ${widget.what}', style: AppText.dialogTitle),
    content: SizedBox(
      width: 320,
      child: TextField(
        key: const Key('addValue.field'),
        controller: _c,
        autofocus: true,
        onSubmitted: (v) => Navigator.of(context).pop(v),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
      FilledButton(onPressed: () => Navigator.of(context).pop(_c.text), child: const Text('Add')),
    ],
  );
}
