import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/link_opener.dart';
import '../../../core/note_images.dart';
import '../../../core/project_colors.dart';
import '../../../core/providers.dart';
import '../../../core/layout/phone_scope.dart';
import '../../../core/router/routes.dart';
import '../../../core/shell/phone_shell.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../../core/widgets/markdown_view.dart';
import '../../board/presentation/board_controller.dart';
import '../../pulls/presentation/project_filter.dart';
import 'list_format.dart';
import 'notes_controller.dart';
import 'sticky_dialog.dart';
import 'sticky_view_dialog.dart';
import 'todo_dialog.dart';
import 'todos_view.dart';

/// The whole note as Markdown, for the clipboard: the title as a heading,
/// then the body (without repeating a body that already starts with it).
String noteMarkdown(String title, String body) {
  final t = title.trim();
  final b = body.trimRight();
  if (t.isEmpty || b.trimLeft().startsWith('# $t')) return b;
  return b.isEmpty ? '# $t\n' : '# $t\n\n$b\n';
}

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

/// The Notes screen's tabs; the URL's `?view=` picks one.
enum NotesTab {
  notes('Notes'),
  todos('Todos'),
  sticky('Sticky board');

  const NotesTab(this.label);
  final String label;
}

/// Notes (Markdown, autosaved), todos and the sticky board.
class NotesPage extends ConsumerStatefulWidget {
  const NotesPage({super.key});

  @override
  ConsumerState<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends ConsumerState<NotesPage> {
  var _tab = NotesTab.notes;
  Set<String> _projects = {};
  String? _selected;
  StickyColor _newColor = StickyColor.yellow;

  /// Phone: a note is open full screen (the list otherwise).
  bool _open = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final view = GoRouterState.of(context).uri.queryParameters['view'];
    _tab = NotesTab.values.asNameMap()[view] ?? NotesTab.notes;
  }

  void _show(NotesTab tab) => context.go('${AppRoute.notes.path}?view=${tab.name}');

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
    setState(() {
      _selected = note.id;
      _open = true;
    });
  }

  /// The filtered project, else the selected one.
  Future<void> _newTodo() {
    final selected = ref.read(selectedProjectProvider);
    final project = _projects.length == 1 ? _projects.first : (selected.isEmpty ? null : selected);
    return showDialog<void>(
      context: context,
      builder: (_) => TodoDialog(projectId: project == 'general' ? null : project),
    );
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
    final todos = ref.watch(todosProvider).value ?? const <Todo>[];
    final filterProjects = [...projects, const Project(id: 'general', name: 'General')];
    final counts = {
      for (final p in filterProjects)
        p.id: switch (_tab) {
          NotesTab.notes => notes.where((n) => (n.projectId ?? 'general') == p.id).length,
          NotesTab.todos => todos.where((t) => !t.done && (t.projectId ?? 'general') == p.id).length,
          NotesTab.sticky => stickies.where((s) => (s.projectId ?? 'general') == p.id).length,
        },
    };

    final phone = isPhone(context);
    final filter = ProjectFilterButton(
      projects: filterProjects,
      selected: _projects,
      counts: counts,
      onToggle: (id) => setState(() {
        _projects = {..._projects};
        if (!_projects.remove(id)) _projects.add(id);
      }),
      onAll: () => setState(() => _projects = {}),
    );
    final VoidCallback onNew = switch (_tab) {
      NotesTab.notes => _newNote,
      NotesTab.todos => _newTodo,
      NotesTab.sticky => () => _newSticky(stickies.length),
    };
    final newLabel = switch (_tab) {
      NotesTab.notes => 'New note',
      NotesTab.todos => 'New task',
      NotesTab.sticky => 'New sticky',
    };
    final phoneEditing = phone && _tab == NotesTab.notes && _open;

    return PhoneBackHandler(
      active: phoneEditing,
      onBack: _closeNote,
      child: Scaffold(
        backgroundColor: AppColors.background,
        floatingActionButton: phone && !phoneEditing
            ? FloatingActionButton.extended(
                key: const Key('notes.new'),
                backgroundColor: AppColors.accent,
                foregroundColor: AppColors.onAccent,
                onPressed: onNew,
                icon: const Icon(Icons.add),
                label: Text(newLabel),
              )
            : null,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (phone && !phoneEditing)
              // Sync status across the full width (it can be long), the
              // project filter under it.
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [const _SyncStatusLine(), const SizedBox(height: 8), filter],
                ),
              )
            else if (!phone)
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
                        Segmented<NotesTab>(
                          semanticLabel: 'Notes view',
                          options: {for (final t in NotesTab.values) t: t.label},
                          value: _tab,
                          onChanged: _show,
                        ),
                        filter,
                        FilledButton(onPressed: onNew, child: Text('+ $newLabel')),
                      ],
                    ),
                  ],
                ),
              ),
            Expanded(
              child: switch (_tab) {
                NotesTab.sticky => _StickyBoard(
                  stickies: stickies.where((s) => _inFilter(s.projectId)).toList()
                    ..sort((a, b) => a.position.compareTo(b.position)),
                  allIds: (stickies.toList()..sort((a, b) => a.position.compareTo(b.position)))
                      .map((s) => s.id)
                      .toList(),
                  newColor: _newColor,
                  onNewColor: (c) => setState(() => _newColor = c),
                  onNew: () => _newSticky(stickies.length),
                  onOpenNote: (id) {
                    setState(() {
                      _selected = id;
                      _open = true;
                    });
                    _show(NotesTab.notes);
                  },
                ),
                NotesTab.todos => TodosView(
                  todos: todos.where((t) => _inFilter(t.projectId)).toList(),
                  onNew: _newTodo,
                ),
                NotesTab.notes => _NotesView(
                  notes: sortNotes(notes.where((n) => _inFilter(n.projectId))),
                  selectedId: _selected,
                  phone: phone,
                  open: _open,
                  onClose: _closeNote,
                  onSelect: (id) async {
                    await ref.read(noteAutosaveProvider).flush();
                    setState(() {
                      _selected = id;
                      _open = true;
                    });
                  },
                ),
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _closeNote() async {
    await ref.read(noteAutosaveProvider).flush();
    if (mounted) setState(() => _open = false);
  }
}

class _NotesView extends ConsumerStatefulWidget {
  const _NotesView({
    required this.notes,
    required this.selectedId,
    required this.onSelect,
    this.phone = false,
    this.open = false,
    this.onClose,
  });
  final List<Note> notes;
  final String? selectedId;
  final ValueChanged<String> onSelect;

  /// Phone: the list full width, or the [open] note full screen.
  final bool phone;
  final bool open;
  final VoidCallback? onClose;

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
                          } else if (v == 'copy') {
                            await ref.read(linkOpenerProvider).copy(noteMarkdown(n.title, n.body));
                            if (context.mounted) {
                              ScaffoldMessenger.of(context)
                                  .showSnackBar(const SnackBar(content: Text('Copied the note')));
                            }
                          } else if (context.mounted) {
                            await deleteNoteWithConfirm(context, ref, n);
                          }
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(value: 'pin', child: Text(n.pinned ? 'Unpin' : 'Pin to top')),
                          const PopupMenuItem(value: 'copy', child: Text('Copy note')),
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

    final listView = ListView(
      key: const Key('notes.list'),
      padding: EdgeInsets.fromLTRB(12, 12, 12, widget.phone ? 96 : 12),
      children: [
        SearchField(hint: 'Search notes', width: double.infinity, onChanged: (v) => setState(() => _q = v)),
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
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              widget.notes.isEmpty ? 'No notes yet.' : 'No notes match.',
              style: const TextStyle(fontSize: 13, color: AppColors.textFaint),
            ),
          ),
      ],
    );
    if (widget.phone) {
      if (!widget.open || selected == null) return listView;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 8, 0),
            child: Row(
              children: [
                TextButton.icon(
                  key: const Key('notes.backToList'),
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.arrow_back, size: 18),
                  label: const Text('All notes'),
                ),
              ],
            ),
          ),
          Expanded(
            child: _NoteEditor(key: ValueKey(selected.id), note: selected),
          ),
        ],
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
          child: listView,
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

  Future<void> _copyNote() async {
    await ref.read(linkOpenerProvider).copy(noteMarkdown(_title.text, _body.text));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied the note')));
    }
  }

  /// Ctrl+V with an image on the clipboard: saves it and inserts
  /// `![pasted image](note-images/…)` on its own line. False when the
  /// clipboard holds no image (the normal text paste runs instead).
  Future<bool> _pasteImage() async {
    final png = await ref.read(clipboardImageProvider).readPng();
    if (png == null || !mounted) return false;
    final root = await ref.read(noteImagesRootProvider.future);
    final src = await saveNoteImage(root, png);
    if (!mounted) return true;
    final v = _body.value;
    final sel = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: v.text.length);
    final before = sel.textBefore(v.text);
    final after = sel.textAfter(v.text);
    final insert =
        '${before.isEmpty || before.endsWith('\n') ? '' : '\n'}![pasted image]($src)'
        '${after.startsWith('\n') ? '' : '\n'}';
    _body.value = TextEditingValue(
      text: before + insert + after,
      selection: TextSelection.collapsed(offset: before.length + insert.length),
    );
    _changed();
    return true;
  }

  /// A pasted image (or a web image) in Preview and under the editor.
  Widget _image(String src, String alt, {double maxHeight = 420}) {
    final root = ref.watch(noteImagesRootProvider).value;
    final file = root == null ? null : resolveNoteImage(root, src);
    Widget missing(BuildContext _, Object _, StackTrace? _) => Text(
      '[image not on this device: ${alt.isEmpty ? src : alt}]',
      style: const TextStyle(fontSize: 12, color: AppColors.textFaint),
    );
    final Widget image;
    if (file != null) {
      image = Image.file(file, errorBuilder: missing);
    } else if (src.startsWith('https://') || src.startsWith('http://')) {
      image = Image.network(src, errorBuilder: missing);
    } else {
      return Text('[${alt.isEmpty ? src : alt}]', style: const TextStyle(color: AppColors.textMuted));
    }
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: 720, maxHeight: maxHeight),
      child: ClipRRect(borderRadius: BorderRadius.circular(AppRadii.md), child: image),
    );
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
                      tool('Paste image (Ctrl+V)', Icons.image_outlined, () async {
                        if (!await _pasteImage() && context.mounted) {
                          ScaffoldMessenger.of(context)
                              .showSnackBar(const SnackBar(content: Text('No image on the clipboard')));
                        }
                      }),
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
                key: const Key('note.copy'),
                tooltip: 'Copy note',
                iconSize: 18,
                color: AppColors.textSecondary,
                onPressed: _copyNote,
                icon: const Icon(Icons.content_copy),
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
                  _ProjectPicker(
                    projects: projects,
                    value: _project,
                    onChanged: (v) {
                      setState(() => _project = v);
                      _changed();
                    },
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
                  imageBuilder: _image,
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
              else ...[
                Actions(
                  actions: {PasteTextIntent: _PasteImageAction(_pasteImage)},
                  child: Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    onKeyEvent: (_, e) {
                      if (e is KeyUpEvent ||
                          (e.logicalKey != LogicalKeyboardKey.enter &&
                              e.logicalKey != LogicalKeyboardKey.numpadEnter) ||
                          HardwareKeyboard.instance.isShiftPressed ||
                          HardwareKeyboard.instance.isControlPressed ||
                          HardwareKeyboard.instance.isAltPressed) {
                        return KeyEventResult.ignored;
                      }
                      final next = continueListOnEnter(_body.value);
                      if (next == null) return KeyEventResult.ignored;
                      _body.value = next;
                      _changed();
                      return KeyEventResult.handled;
                    },
                    child: TextField(
                      key: const Key('note.body'),
                      controller: _body,
                      onChanged: (_) => _changed(),
                      maxLines: null,
                      minLines: 16,
                      style: AppText.mono.copyWith(fontSize: 13.5, height: 1.6, color: AppColors.text),
                      decoration: InputDecoration(
                        hintText: isPhone(context)
                            ? 'Write in Markdown. #58 links a task.'
                            : 'Write in Markdown. #58 links a task. Ctrl+V pastes images.',
                      ),
                    ),
                  ),
                ),
                if (noteImageRef.allMatches(_body.text).toList() case final refs when refs.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (final m in refs)
                        Tooltip(
                          message: m[2]!,
                          child: SizedBox(
                            key: Key('note.image.${m[2]}'),
                            height: 96,
                            child: _image(m[2]!, m[1]!, maxHeight: 96),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Ctrl+V in the note body: pastes the clipboard's image when it holds
/// one, else does the normal text paste.
class _PasteImageAction extends ContextAction<PasteTextIntent> {
  _PasteImageAction(this.pasteImage);

  final Future<bool> Function() pasteImage;

  @override
  Object? invoke(PasteTextIntent intent, [BuildContext? context]) {
    final textPaste = callingAction;
    unawaited(
      pasteImage().then((pasted) {
        if (!pasted) textPaste?.invoke(intent);
      }),
    );
    return null;
  }
}

/// The note's project as a compact pill with its colour; opens a menu of
/// General and every project.
class _ProjectPicker extends ConsumerWidget {
  const _ProjectPicker({required this.projects, required this.value, required this.onChanged});

  final List<Project> projects;
  final String? value;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final options = <(String, String)>[('', 'General'), for (final p in projects) (p.id, p.label)];
    final current = value ?? '';
    final label = options.where((o) => o.$1 == current).firstOrNull?.$2 ?? current;
    Widget dot(String id) => id.isEmpty
        ? const Icon(Icons.public, size: 12, color: AppColors.textMuted)
        : Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: ref.watch(projectColorProvider(id)), shape: BoxShape.circle),
          );
    return PopupMenuButton<String>(
      key: const Key('note.project'),
      tooltip: 'Project',
      onSelected: (v) => onChanged(v.isEmpty ? null : v),
      itemBuilder: (_) => [
        for (final (id, name) in options)
          PopupMenuItem(
            key: Key('note.project.${id.isEmpty ? 'general' : id}'),
            value: id,
            height: 34,
            child: Row(
              children: [
                SizedBox(width: 14, child: Center(child: dot(id))),
                const SizedBox(width: 10),
                Expanded(child: Text(name, overflow: TextOverflow.ellipsis)),
                if (id == current) const Icon(Icons.check, size: 15, color: AppColors.accentSoft),
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 4, 6, 4),
        decoration: BoxDecoration(
          color: AppColors.input,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: AppColors.borderInput),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            dot(current),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.expand_more, size: 16, color: AppColors.textMuted),
          ],
        ),
      ),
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

  /// A colour choice for new stickies: a [size] dot in a [target] tap area.
  Widget _colorDot(StickyColor c, {required double size, required double target}) => Semantics(
    label: 'New stickies ${c.name}',
    selected: c == newColor,
    button: true,
    child: InkWell(
      key: Key('sticky.newColor.${c.name}'),
      customBorder: const CircleBorder(),
      onTap: () => onNewColor(c),
      child: SizedBox(
        width: target,
        height: target,
        child: Center(
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: stickyColor(c),
              shape: BoxShape.circle,
              border: Border.all(color: c == newColor ? Colors.white : Colors.transparent, width: 2),
            ),
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Future<void> moveBefore(String dragged, String target) async {
      final ids = [...allIds]..remove(dragged);
      ids.insert(ids.indexOf(target), dragged);
      await ref.read(notesRepoProvider).reorderStickies(ids);
    }

    final phone = isPhone(context);
    // Phone: two stickies a row, filling the width.
    // (The 2 px drop-target border goes around each card.)
    final width = phone ? (MediaQuery.sizeOf(context).width - 32 - 12) / 2 - 4 : 220.0;
    // Taller with a larger system font, so the text isn't cut off.
    final scale = (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(1.0, 1.8);
    final height = phone ? 150.0 * scale : 160.0;

    Widget card(Sticky s, {bool dragging = false}) => Container(
      width: width,
      height: height,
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
                    // On a phone the 40 dp target reaches into the card's
                    // padding instead of taking width from the text.
                    SizedBox(
                      width: 20,
                      height: 20,
                      child: OverflowBox(
                        maxWidth: phone ? 40 : 20,
                        maxHeight: phone ? 40 : 20,
                        child: Tooltip(
                          message: 'Delete sticky',
                          child: InkWell(
                            key: Key('sticky.delete.${s.id}'),
                            customBorder: const CircleBorder(),
                            onTap: () => unawaited(deleteStickyWithUndo(context, ref, s)),
                            child: SizedBox.square(
                              dimension: phone ? 40 : 20,
                              child: const Icon(Icons.close, size: 16, color: Color(0x991A1D23)),
                            ),
                          ),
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
              maxLines: phone ? 2 : 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: Color(0xAA1A1D23)),
            ),
          ],
        ),
      ),
    );

    return ListView(
      padding: phone ? const EdgeInsets.fromLTRB(16, 4, 16, 96) : const EdgeInsets.all(24),
      children: [
        if (phone)
          // The hint on its own line; the colour dots below it, finger-sized.
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Hold to reorder, tap to open.',
                style: TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  const Text('Colour', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                  const SizedBox(width: 4),
                  for (final c in StickyColor.values) _colorDot(c, size: 24, target: 40),
                ],
              ),
            ],
          )
        else
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Drag to reorder. Click to open.',
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
              ),
              const Text(
                'Colour for new stickies',
                style: TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
              const SizedBox(width: 8),
              for (final c in StickyColor.values) _colorDot(c, size: 20, target: 26),
            ],
          ),
        const SizedBox(height: 16),
        Wrap(
          spacing: phone ? 12 : 16,
          runSpacing: phone ? 12 : 16,
          children: [
            for (final s in stickies)
              DragTarget<String>(
                onWillAcceptWithDetails: (d) => d.data != s.id,
                onAcceptWithDetails: (d) => moveBefore(d.data, s.id),
                builder: (context, cands, _) {
                  final tile = InkWell(
                    key: Key('sticky.${s.id}'),
                    borderRadius: BorderRadius.circular(AppRadii.lg + 2),
                    onTap: () => showStickyView(context, ids: [for (final x in stickies) x.id], id: s.id),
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
                  );
                  final feedback = Material(type: MaterialType.transparency, child: card(s, dragging: true));
                  final ghost = Opacity(opacity: .3, child: card(s));
                  // A phone drags on a long press so that a swipe still scrolls.
                  return phone
                      ? LongPressDraggable<String>(
                          data: s.id,
                          feedback: feedback,
                          childWhenDragging: ghost,
                          child: tile,
                        )
                      : Draggable<String>(
                          data: s.id,
                          feedback: feedback,
                          childWhenDragging: ghost,
                          child: tile,
                        );
                },
              ),
            if (!phone)
              InkWell(
                onTap: onNew,
                borderRadius: BorderRadius.circular(AppRadii.lg),
                child: Container(
                  width: width,
                  height: height,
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
        Flexible(
          child: Text(
            text,
            key: const Key('notes.syncStatus'),
            maxLines: isPhone(context) ? 4 : 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: color),
          ),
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
