import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';

Color stickyColor(StickyColor c) => switch (c) {
  StickyColor.yellow => const Color(0xFFF2D06B),
  StickyColor.pink => const Color(0xFFF5A3C0),
  StickyColor.blue => const Color(0xFF9DB8FF),
  StickyColor.green => const Color(0xFF8FE3BC),
  StickyColor.purple => const Color(0xFFC4B5FD),
};

/// Create or edit a sticky. Pops `true` when something changed.
class StickyDialog extends ConsumerStatefulWidget {
  const StickyDialog({super.key, this.sticky, required this.color, required this.position});
  final Sticky? sticky;
  final StickyColor color;
  final int position;

  @override
  ConsumerState<StickyDialog> createState() => _StickyDialogState();
}

class _StickyDialogState extends ConsumerState<StickyDialog> {
  late final _text = TextEditingController(text: widget.sticky?.text ?? '');
  late StickyColor _color = widget.sticky?.color ?? widget.color;
  late String? _project = widget.sticky?.projectId;
  late DateTime? _due = widget.sticky?.due;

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

  Future<void> _save() async {
    final s = widget.sticky;
    final repo = ref.read(notesRepoProvider);
    await repo.upsertSticky(
      Sticky(
        id: s?.id ?? 'sticky-${DateTime.now().microsecondsSinceEpoch}',
        text: _text.text.trim(),
        color: _color,
        projectId: _project,
        due: _due,
        position: s?.position ?? widget.position,
        noteId: s?.noteId,
        updatedAt: DateTime.now(),
      ),
    );
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final projects = ref.watch(projectsProvider).value ?? const <Project>[];
    final editing = widget.sticky != null;
    return AppDialog(
      title: editing ? 'Edit sticky' : 'New sticky',
      width: 460,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const Key('sticky.text'),
            controller: _text,
            autofocus: true,
            minLines: 3,
            maxLines: 6,
          ),
          const SizedBox(height: 14),
          const FieldLabel('Colour'),
          Row(
            children: [
              for (final c in StickyColor.values)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Semantics(
                    label: '${c.name} sticky',
                    selected: c == _color,
                    button: true,
                    child: InkWell(
                      onTap: () => setState(() => _color = c),
                      customBorder: const CircleBorder(),
                      child: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: stickyColor(c),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: c == _color ? Colors.white : Colors.transparent,
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String?>(
                  initialValue: _project,
                  dropdownColor: AppColors.surface,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Project'),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('General')),
                    for (final p in projects) DropdownMenuItem(value: p.id, child: Text(p.label)),
                  ],
                  onChanged: (v) => setState(() => _project = v),
                ),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                onPressed: () async {
                  final now = DateTime.now();
                  final d = await showDatePicker(
                    context: context,
                    firstDate: now.subtract(const Duration(days: 365)),
                    lastDate: now.add(const Duration(days: 365 * 3)),
                    initialDate: _due ?? now,
                  );
                  if (d != null) setState(() => _due = d);
                },
                icon: const Icon(Icons.event, size: 16),
                label: Text(_due == null ? 'Due date' : 'Due ${_due!.day}/${_due!.month}'),
              ),
              if (_due != null)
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
        children: [
          if (editing)
            TextButton(
              onPressed: () async {
                await ref.read(notesRepoProvider).deleteSticky(widget.sticky!.id);
                if (context.mounted) Navigator.of(context).pop(true);
              },
              child: const Text('Delete', style: TextStyle(color: AppColors.dangerText)),
            ),
          const Spacer(),
          OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          const SizedBox(width: 10),
          FilledButton(
            key: const Key('sticky.save'),
            onPressed: _text.text.trim().isEmpty ? null : _save,
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }
}
