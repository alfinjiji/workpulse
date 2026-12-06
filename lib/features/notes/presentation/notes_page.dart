import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../../core/widgets/markdown_view.dart';
import '../../board/presentation/board_controller.dart';
import '../../pulls/presentation/project_filter.dart';
import 'list_format.dart';
import 'notes_controller.dart';
import 'sticky_dialog.dart';

/// Asks, then deletes [note]; the snackbar offers Undo.
Future<void> deleteNoteWithConfirm(BuildContext context, WidgetRef ref, Note note) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Delete note?'),
      content: Text(
        '"${note.title.trim().isEmpty ? 'Untitled note' : note.title}" will be removed from all your devices.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(
          key: const Key('note.confirmDelete'),
          style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  if (ok != true) return;
  final repo = ref.read(notesRepoProvider);
  ref.read(noteAutosaveProvider).discard(note.id);
  await repo.deleteNote(note.id);
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: const Text('Note deleted'),
      // With an action a SnackBar stays until dismissed; Undo times out.
      persist: false,
      duration: const Duration(seconds: 6),
      action: SnackBarAction(label: 'Undo', onPressed: () => repo.upsertNote(note)),
    ),
  );
}

/// Notes (Markdown, autosaved) and the sticky board.
class NotesPage extends ConsumerStatefulWidget {
  const NotesPage({super.key});

  @override
  ConsumerState<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends ConsumerState<NotesPage> {
  bool _sticky = false;
  Set<String> _projects = {};
  String? _selected;
  StickyColor _newColor = StickyColor.yellow;

  bool _inFilter(String? projectId) => _projects.isEmpty || _projects.contains(projectId ?? 'general');

  Future<void> _newNote() async {
    final note = await ref
        .read(notesRepoProvider)
        .upsertNote(
          Note(
            id: 'note-${DateTime.now().microsecondsSinceEpoch}',
            title: 'Untitled note',
            body: '',
            projectId: _projects.length == 1 && _projects.first != 'general' ? _projects.first : null,
            updatedAt: DateTime.now(),
          ),
        );
    setState(() => _selected = note.id);
  }

  Future<void> _newSticky(int position) => showDialog<bool>(
    context: context,
    builder: (_) => StickyDialog(color: _newColor, position: position),
  );

  @override
  Widget build(BuildContext context) {
    final projects = ref.watch(projectsProvider).value ?? const <Project>[];
    final notes = ref.watch(notesProvider).value ?? const <Note>[];
    final stickies = ref.watch(stickiesProvider).value ?? const <Sticky>[];
    final filterProjects = [...projects, const Project(id: 'general', name: 'General')];
    final counts = {
      for (final p in filterProjects)
        p.id: _sticky
            ? stickies.where((s) => (s.projectId ?? 'general') == p.id).length
            : notes.where((n) => (n.projectId ?? 'general') == p.id).length,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: AppColors.border)),
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 12,
            children: [
              const Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Notes', style: AppText.pageTitle),
                  SizedBox(height: 4),
                  _SyncStatusLine(),
                ],
              ),
              Wrap(
                spacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Segmented<bool>(
                    semanticLabel: 'Notes view',
                    options: const {false: 'Notes', true: 'Sticky board'},
                    value: _sticky,
                    onChanged: (v) => setState(() => _sticky = v),
                  ),
                  ProjectFilterButton(
                    projects: filterProjects,
                    selected: _projects,
                    counts: counts,
                    onToggle: (id) => setState(() {
                      _projects = {..._projects};
                      if (!_projects.remove(id)) _projects.add(id);
                    }),
                    onAll: () => setState(() => _projects = {}),
                  ),
                  FilledButton(
                    onPressed: _sticky ? () => _newSticky(stickies.length) : _newNote,
                    child: Text(_sticky ? '+ New sticky' : '+ New note'),
                  ),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: _sticky
              ? _StickyBoard(
                  stickies: stickies.where((s) => _inFilter(s.projectId)).toList()
                    ..sort((a, b) => a.position.compareTo(b.position)),
                  allIds: (stickies.toList()..sort((a, b) => a.position.compareTo(b.position)))
                      .map((s) => s.id)
                      .toList(),
                  newColor: _newColor,
                  onNewColor: (c) => setState(() => _newColor = c),
                  onNew: () => _newSticky(stickies.length),
                  onOpenNote: (id) => setState(() {
                    _sticky = false;
                    _selected = id;
                  }),
                )
              : _NotesView(
                  notes: sortNotes(notes.where((n) => _inFilter(n.projectId))),
                  selectedId: _selected,
                  onSelect: (id) async {
                    await ref.read(noteAutosaveProvider).flush();
                    setState(() => _selected = id);
                  },
                ),
        ),
      ],
    );
  }
}

class _NotesView extends ConsumerStatefulWidget {
  const _NotesView({required this.notes, required this.selectedId, required this.onSelect});
  final List<Note> notes;
  final String? selectedId;
  final ValueChanged<String> onSelect;

  @override
  ConsumerState<_NotesView> createState() => _NotesViewState();
}

class _NotesViewState extends ConsumerState<_NotesView> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    final list = widget.notes
        .where((n) => q.isEmpty || n.title.toLowerCase().contains(q) || n.body.toLowerCase().contains(q))
        .toList();
    final selected =
        widget.notes.where((n) => n.id == widget.selectedId).firstOrNull ?? widget.notes.firstOrNull;
    final pinned = list.where((n) => n.pinned).toList();
    final recent = list.where((n) => !n.pinned).toList();

    Widget item(Note n) {
      final firstLine = n.body
          .split('\n')
          .map((l) => l.replaceAll(RegExp(r'^[#>\-\s\[\]x*`]+'), ''))
          .firstWhere((l) => l.trim().isNotEmpty && l.trim() != n.title.trim(), orElse: () => '');
      return Material(
        color: n.id == selected?.id ? AppColors.navActive : Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadii.md),
        child: InkWell(
          key: Key('note.${n.id}'),
          borderRadius: BorderRadius.circular(AppRadii.md),
          onTap: () => widget.onSelect(n.id),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 4, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        n.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                      ),
                    ),
                    SizedBox(
                      width: 24,
                      height: 20,
                      child: PopupMenuButton<String>(
                        key: Key('note.menu.${n.id}'),
                        tooltip: 'Note actions',
                        padding: EdgeInsets.zero,
                        iconSize: 16,
                        color: AppColors.surface,
                        icon: const Icon(Icons.more_horiz, color: AppColors.textFaint),
                        onSelected: (v) async {
                          final repo = ref.read(notesRepoProvider);
                          if (v == 'pin') {
                            await ref.read(noteAutosaveProvider).flush();
                            await repo.upsertNote(n.copyWith(pinned: !n.pinned));
                          } else if (context.mounted) {
                            await deleteNoteWithConfirm(context, ref, n);
                          }
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(value: 'pin', child: Text(n.pinned ? 'Unpin' : 'Pin to top')),
                          const PopupMenuItem(
                            value: 'delete',
                            child: Text('Delete note', style: TextStyle(color: AppColors.dangerText)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  firstLine,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
                const SizedBox(height: 4),
                Text(
                  '${n.projectId ?? 'General'} · ${formatRelative(n.updatedAt)}',
                  style: const TextStyle(fontSize: 11, color: AppColors.textFaint),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          width: 300,
          decoration: const BoxDecoration(
            border: Border(right: BorderSide(color: AppColors.border)),
          ),
          child: ListView(
            padding: const EdgeInsets.all(12),
            children: [
              SearchField(
                hint: 'Search notes',
                width: double.infinity,
                onChanged: (v) => setState(() => _q = v),
              ),
              if (pinned.isNotEmpty) ...[
                const Padding(
                  padding: EdgeInsets.fromLTRB(4, 14, 4, 6),
                  child: Text('PINNED', style: AppText.overline),
                ),
                for (final n in pinned) item(n),
              ],
              if (recent.isNotEmpty) ...[
                const Padding(
                  padding: EdgeInsets.fromLTRB(4, 14, 4, 6),
                  child: Text('RECENT', style: AppText.overline),
                ),
                for (final n in recent) item(n),
              ],
              if (list.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('No notes match.', style: TextStyle(fontSize: 13, color: AppColors.textFaint)),
                ),
            ],
          ),
        ),
        Expanded(
          child: selected == null
              ? const Center(
                  child: Text('No notes yet', style: TextStyle(color: AppColors.textMuted)),
                )
              : _NoteEditor(key: ValueKey(selected.id), note: selected),
        ),
      ],
    );
  }
}

class _NoteEditor extends ConsumerStatefulWidget {
  const _NoteEditor({super.key, required this.note});
  final Note note;

  @override
  ConsumerState<_NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends ConsumerState<_NoteEditor> {
  late final _title = TextEditingController(text: widget.note.title);
  late final _body = TextEditingController(text: widget.note.body);
  late String? _project = widget.note.projectId;
  late bool _pinned = widget.note.pinned;
  bool _preview = false;
  bool _saving = false;

  late final NoteAutosave _autosave;

  @override
  void initState() {
    super.initState();
    _autosave = ref.read(noteAutosaveProvider);
  }

  @override
  void dispose() {
    _autosave.flush(); // `ref` is not usable here

    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  void _changed() {
    setState(() => _saving = true);
    _autosave.schedule(
      // Built directly so the project can be set back to General (null).
      Note(
        id: widget.note.id,
        title: _title.text,
        body: _body.text,
        projectId: _project,
        pinned: _pinned,
        updatedAt: DateTime.now(),
      ),
      () {
        if (mounted) setState(() => _saving = false);
      },
    );
  }

  /// Wraps the selection (or inserts at the cursor) with Markdown syntax.
  void _wrap(String before, [String after = '']) {
    final v = _body.value;
    final sel = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: v.text.length);
    final picked = sel.textInside(v.text);
    final text = sel.textBefore(v.text) + before + picked + after + sel.textAfter(v.text);
    _body.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: sel.start + before.length + picked.length + after.length),
    );
    _changed();
  }

  /// Prefixes the current line (headings, checklists).
  void _linePrefix(String prefix) {
    final v = _body.value;
    final at = v.selection.isValid ? v.selection.start : v.text.length;
    final lineStart = v.text.lastIndexOf('\n', at == 0 ? 0 : at - 1) + 1;
    _body.value = TextEditingValue(
      text: v.text.substring(0, lineStart) + prefix + v.text.substring(lineStart),
      selection: TextSelection.collapsed(offset: at + prefix.length),
    );
    _changed();
  }

  /// Bullets or numbers the selected lines (or removes the list).
  void _list(ListKind kind) {
    _body.value = toggleList(_body.value, kind);
    _changed();
  }

  void _openTask(int n) {
    final String pid = _project ?? ref.read(selectedProjectProvider);
    ref.read(selectedProjectProvider.notifier).select(pid);
    ref.read(boardFilterProvider.notifier).setQuery('#$n');
    ref.read(pendingOpenTaskProvider.notifier).open(n);
    context.go(AppRoute.board.path);
  }

  @override
  Widget build(BuildContext context) {
    final projects = ref.watch(projectsProvider).value ?? const <Project>[];
    Widget tool(String tip, IconData icon, VoidCallback onTap) => IconButton(
      tooltip: tip,
      iconSize: 18,
      color: AppColors.textSecondary,
      onPressed: _preview ? null : onTap,
      icon: Icon(icon),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: AppColors.border)),
          ),
          child: Row(
            children: [
              // Formatting scrolls when the window is narrow; actions stay put.
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      tool('Bold', Icons.format_bold, () => _wrap('**', '**')),
                      tool('Italic', Icons.format_italic, () => _wrap('_', '_')),
                      tool('Heading', Icons.title, () => _linePrefix('## ')),
                      tool('Bulleted list', Icons.format_list_bulleted, () => _list(ListKind.bullet)),
                      tool('Numbered list', Icons.format_list_numbered, () => _list(ListKind.numbered)),
                      tool('Checklist', Icons.checklist, () => _linePrefix('- [ ] ')),
                      tool('Code', Icons.code, () => _wrap('`', '`')),
                      tool('Link a task', Icons.tag, () => _wrap('#')),
                      const SizedBox(width: 8),
                      Segmented<bool>(
                        options: const {false: 'Write', true: 'Preview'},
                        value: _preview,
                        onChanged: (v) => setState(() => _preview = v),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                _saving ? 'Saving…' : 'Saved',
                key: const Key('note.saveState'),
                style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
              IconButton(
                tooltip: _pinned ? 'Unpin note' : 'Pin note',
                iconSize: 18,
                color: _pinned ? AppColors.accentSoft : AppColors.textSecondary,
                onPressed: () {
                  setState(() => _pinned = !_pinned);
                  _changed();
                },
                icon: Icon(_pinned ? Icons.push_pin : Icons.push_pin_outlined),
              ),
              IconButton(
                tooltip: 'Pin to sticky board',
                iconSize: 18,
                color: AppColors.textSecondary,
                onPressed: () async {
                  final count = (ref.read(stickiesProvider).value ?? const []).length;
                  await ref
                      .read(notesRepoProvider)
                      .upsertSticky(
                        Sticky(
                          id: 'sticky-${DateTime.now().microsecondsSinceEpoch}',
                          text: _title.text,
                          projectId: _project,
                          noteId: widget.note.id,
                          position: count,
                          updatedAt: DateTime.now(),
                        ),
                      );
                  if (context.mounted) {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(const SnackBar(content: Text('Pinned to the sticky board')));
                  }
                },
                icon: const Icon(Icons.sticky_note_2_outlined),
              ),
              IconButton(
                key: const Key('note.delete'),
                tooltip: 'Delete note',
                iconSize: 18,
                color: AppColors.dangerText,
                onPressed: () => deleteNoteWithConfirm(
                  context,
                  ref,
                  widget.note.copyWith(
                    title: _title.text,
                    body: _body.text,
                    pinned: _pinned,
                    updatedAt: DateTime.now(),
                  ),
                ),
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(28, 20, 28, 28),
            children: [
              TextField(
                key: const Key('note.title'),
                controller: _title,
                onChanged: (_) => _changed(),
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                decoration: const InputDecoration(
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  DropdownButtonHideUnderline(
                    child: DropdownButton<String?>(
                      value: _project,
                      dropdownColor: AppColors.surface,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                        fontFamily: AppFonts.sans,
                      ),
                      items: [
                        const DropdownMenuItem(value: null, child: Text('General')),
                        for (final p in projects) DropdownMenuItem(value: p.id, child: Text(p.label)),
                      ],
                      onChanged: (v) {
                        setState(() => _project = v);
                        _changed();
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  for (final n in Note(id: '', title: '', body: _body.text, updatedAt: DateTime(0)).taskRefs)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ActionChip(
                        label: Text('#$n', style: AppText.mono),
                        backgroundColor: AppColors.accentBg,
                        side: const BorderSide(color: Color(0xFF2B3D66)),
                        onPressed: () => _openTask(n),
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                  const Spacer(),
                  Text(
                    'Edited ${formatRelative(widget.note.updatedAt)}',
                    style: const TextStyle(fontSize: 12, color: AppColors.textFaint),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (_preview)
                MarkdownView(
                  _body.text,
                  taskRefBuilder: (n) => WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: InkWell(
                      onTap: () => _openTask(n),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: AppColors.accentBg,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text('#$n', style: AppText.mono.copyWith(color: AppColors.accentSoft)),
                      ),
                    ),
                  ),
                )
              else
                TextField(
                  key: const Key('note.body'),
                  controller: _body,
                  onChanged: (_) => _changed(),
                  maxLines: null,
                  minLines: 16,
                  style: AppText.mono.copyWith(fontSize: 13.5, height: 1.6, color: AppColors.text),
                  decoration: const InputDecoration(hintText: 'Write in Markdown. #58 links a task.'),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StickyBoard extends ConsumerWidget {
  const _StickyBoard({
    required this.stickies,
    required this.allIds,
    required this.newColor,
    required this.onNewColor,
    required this.onNew,
    required this.onOpenNote,
  });

  final List<Sticky> stickies;
  final List<String> allIds;
  final StickyColor newColor;
  final ValueChanged<StickyColor> onNewColor;
  final VoidCallback onNew;
  final ValueChanged<String> onOpenNote;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Future<void> moveBefore(String dragged, String target) async {
      final ids = [...allIds]..remove(dragged);
      ids.insert(ids.indexOf(target), dragged);
      await ref.read(notesRepoProvider).reorderStickies(ids);
    }

    Widget card(Sticky s, {bool dragging = false}) => Container(
      width: 220,
      height: 160,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: stickyColor(s.color),
        borderRadius: BorderRadius.circular(AppRadii.lg),
        boxShadow: dragging
            ? const [BoxShadow(color: Color(0x66000000), blurRadius: 20, offset: Offset(0, 8))]
            : null,
      ),
      child: DefaultTextStyle(
        style: const TextStyle(color: Color(0xFF1A1D23), fontFamily: AppFonts.sans),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      s.text,
                      overflow: TextOverflow.fade,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, height: 1.35),
                    ),
                  ),
                  if (!dragging)
                    Tooltip(
                      message: 'Delete sticky',
                      child: InkWell(
                        key: Key('sticky.delete.${s.id}'),
                        customBorder: const CircleBorder(),
                        onTap: () async {
                          final repo = ref.read(notesRepoProvider);
                          final messenger = ScaffoldMessenger.of(context);
                          await repo.deleteSticky(s.id);
                          messenger.showSnackBar(
                            SnackBar(
                              content: const Text('Sticky deleted'),
                              persist: false,
                              duration: const Duration(seconds: 6),
                              action: SnackBarAction(label: 'Undo', onPressed: () => repo.upsertSticky(s)),
                            ),
                          );
                        },
                        child: const Padding(
                          padding: EdgeInsets.all(2),
                          child: Icon(Icons.close, size: 16, color: Color(0x991A1D23)),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (s.noteId != null)
              InkWell(
                onTap: () => onOpenNote(s.noteId!),
                child: const Text(
                  '→ open note',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    decoration: TextDecoration.underline,
                  ),
                ),
              ),
            const SizedBox(height: 6),
            Text(
              [
                s.projectId ?? 'General',
                if (s.due != null) 'Due ${s.due!.day}/${s.due!.month}' else formatRelative(s.updatedAt),
              ].join(' · '),
              style: const TextStyle(fontSize: 11, color: Color(0xAA1A1D23)),
            ),
          ],
        ),
      ),
    );

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Drag to reorder. Double-click to edit.',
                style: TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
            ),
            const Text('Colour for new stickies', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
            const SizedBox(width: 8),
            for (final c in StickyColor.values)
              Semantics(
                label: 'New stickies ${c.name}',
                selected: c == newColor,
                button: true,
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => onNewColor(c),
                  child: Container(
                    width: 20,
                    height: 20,
                    margin: const EdgeInsets.only(left: 6),
                    decoration: BoxDecoration(
                      color: stickyColor(c),
                      shape: BoxShape.circle,
                      border: Border.all(color: c == newColor ? Colors.white : Colors.transparent, width: 2),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 16,
          runSpacing: 16,
          children: [
            for (final s in stickies)
              DragTarget<String>(
                onWillAcceptWithDetails: (d) => d.data != s.id,
                onAcceptWithDetails: (d) => moveBefore(d.data, s.id),
                builder: (context, cands, _) => Draggable<String>(
                  data: s.id,
                  feedback: Material(type: MaterialType.transparency, child: card(s, dragging: true)),
                  childWhenDragging: Opacity(opacity: .3, child: card(s)),
                  child: GestureDetector(
                    key: Key('sticky.${s.id}'),
                    onDoubleTap: () => showDialog<bool>(
                      context: context,
                      builder: (_) => StickyDialog(sticky: s, color: s.color, position: s.position),
                    ),
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(AppRadii.lg + 2),
                        border: Border.all(
                          color: cands.isNotEmpty ? AppColors.accent : Colors.transparent,
                          width: 2,
                        ),
                      ),
                      child: card(s),
                    ),
                  ),
                ),
              ),
            InkWell(
              onTap: onNew,
              borderRadius: BorderRadius.circular(AppRadii.lg),
              child: Container(
                width: 220,
                height: 160,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadii.lg),
                  border: Border.all(color: AppColors.borderInput),
                ),
                child: const Text('+ New sticky', style: TextStyle(color: AppColors.textMuted)),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// "Synced 2 min ago · Sync now", or why sync is off / failing.
class _SyncStatusLine extends ConsumerWidget {
  const _SyncStatusLine();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(notesSyncStatusProvider).value ?? const NotesSyncing();
    final scheduler = ref.watch(notesSyncSchedulerProvider).value;
    final (text, color) = switch (status) {
      NotesSyncOff(:final reason) => ('Saved on this device · $reason', AppColors.textMuted),
      NotesSyncing() => ('Syncing with Google Drive…', AppColors.textMuted),
      NotesSynced(:final at, :final conflicts) => (
        'Synced ${formatRelative(at)}'
            '${conflicts == 0 ? '' : ' · $conflicts conflicting edit${conflicts == 1 ? '' : 's'} kept as a copy'}',
        conflicts == 0 ? AppColors.textMuted : AppColors.warning,
      ),
      NotesSyncError(:final message) => ('Not synced: $message', AppColors.dangerText),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          text,
          key: const Key('notes.syncStatus'),
          style: TextStyle(fontSize: 12, color: color),
        ),
        if (scheduler != null && status is! NotesSyncing) ...[
          const SizedBox(width: 8),
          InkWell(
            key: const Key('notes.syncNow'),
            onTap: scheduler.syncNow,
            child: const Text('Sync now', style: TextStyle(fontSize: 12, color: AppColors.accentSoft)),
          ),
        ],
      ],
    );
  }
}
