import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../../core/widgets/markdown_view.dart';
import 'board_controller.dart';
import 'new_task_dialog.dart';

/// Edit a card's title, description, labels and assignees. Saving queues the
/// change (it shows at once) and pops with true.
class EditTaskDialog extends ConsumerStatefulWidget {
  const EditTaskDialog({super.key, required this.projectId, required this.repo, required this.item});

  final String projectId;
  final RepoRef repo;
  final BoardItem item;

  @override
  ConsumerState<EditTaskDialog> createState() => _EditTaskDialogState();
}

class _EditTaskDialogState extends ConsumerState<EditTaskDialog> {
  late final _title = TextEditingController(text: widget.item.title);
  late final _body = TextEditingController(text: widget.item.body);
  late final List<String> _labels = [...widget.item.labels];
  late final List<String> _assignees = [...widget.item.assignees];
  bool _preview = false;
  bool _busy = false;
  String? _error;

  BoardItem get item => widget.item;

  @override
  void initState() {
    super.initState();
    _title.addListener(() => setState(() {}));
    _body.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  static bool _sameList(List<String> a, List<String> b) => a.length == b.length && a.toSet().containsAll(b);

  /// Only what changed, so an edit never overwrites fields it didn't touch.
  TaskPatch get _patch => TaskPatch(
    title: _title.text.trim() == item.title ? null : _title.text.trim(),
    body: _body.text == item.body ? null : _body.text,
    labels: item.isDraft || _sameList(_labels, item.labels) ? null : List.of(_labels),
    assignees: _sameList(_assignees, item.assignees) ? null : List.of(_assignees),
  );

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final failure = await ref.read(boardActionsProvider).edit(widget.projectId, item, _patch);
    if (!mounted) return;
    if (failure == null) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _busy = false;
        _error = failure.message;
      });
    }
  }

  Future<void> _addTo(List<String> list, String what) async {
    final v = await askValue(context, what);
    if (v != null && !list.contains(v)) setState(() => list.add(v));
  }

  @override
  Widget build(BuildContext context) {
    final canSave = _title.text.trim().isNotEmpty && !_patch.isEmpty && !_busy;
    final ref = item.isDraft
        ? 'Draft'
        : item.number == null
        ? 'New issue'
        : '#${item.number}';
    return AppDialog(
      title: 'Edit task',
      subtitle: Text(
        '${(widget.item.repo ?? widget.repo).fullName} · $ref',
        style: AppText.mono.copyWith(color: AppColors.textMuted),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const FieldLabel('Title'),
          TextField(
            key: const Key('editTask.title'),
            controller: _title,
            autofocus: true,
            style: const TextStyle(fontSize: 14),
            onSubmitted: (_) => canSave ? _save() : null,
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
              key: const Key('editTask.body'),
              controller: _body,
              minLines: 5,
              maxLines: 10,
              style: AppText.mono.copyWith(fontSize: 13, color: AppColors.text),
            ),
          const SizedBox(height: 16),
          const FieldLabel('Assignees'),
          TaskChipList(
            values: _assignees,
            onRemove: (v) => setState(() => _assignees.remove(v)),
            addLabel: '+ Add',
            onAdd: () => _addTo(_assignees, 'assignee'),
          ),
          if (!item.isDraft) ...[
            const SizedBox(height: 16),
            const FieldLabel('Labels'),
            TaskChipList(
              values: _labels,
              onRemove: (v) => setState(() => _labels.remove(v)),
              addLabel: '+ Add label',
              onAdd: () => _addTo(_labels, 'label'),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: const TextStyle(fontSize: 13, color: AppColors.dangerText)),
          ],
        ],
      ),
      footer: Row(
        children: [
          const Expanded(
            child: Text(
              'Saved to GitHub in the background; queued while offline.',
              style: TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ),
          const SizedBox(width: 12),
          OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          const SizedBox(width: 10),
          FilledButton(
            key: const Key('editTask.save'),
            onPressed: canSave ? _save : null,
            child: Text(_busy ? 'Saving…' : 'Save'),
          ),
        ],
      ),
    );
  }
}
