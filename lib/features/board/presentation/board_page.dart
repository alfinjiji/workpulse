import 'dart:async';

import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/layout/phone_scope.dart';
import '../../../core/link_opener.dart';
import '../../../core/project_colors.dart';
import '../../../core/providers.dart';
import '../../../core/router/routes.dart';
import '../../../core/shell/title_bar.dart' show formatUptime;
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../../core/widgets/phone_widgets.dart';
import '../../../core/widgets/status_dot.dart';
import '../../agents/presentation/board_agent_widgets.dart';
import '../../projects/presentation/link_repo_dialog.dart';
import 'board_card.dart';
import 'board_controller.dart';
import 'edit_task_dialog.dart';
import 'new_task_dialog.dart';

Color columnColor(ColumnColor c) => switch (c) {
  ColumnColor.gray => AppColors.textFaint,
  ColumnColor.blue => AppColors.accent,
  ColumnColor.green => AppColors.success,
  ColumnColor.yellow => AppColors.warning,
  ColumnColor.orange => const Color(0xFFF28C3D),
  ColumnColor.red => AppColors.danger,
  ColumnColor.pink => const Color(0xFFF27FB8),
  ColumnColor.purple => AppColors.purple,
};

/// The selected project's Projects (v2) board as a Kanban view.
class BoardPage extends ConsumerWidget {
  const BoardPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(selectedProjectProvider);
    final projects = ref.watch(projectsProvider).value ?? const <Project>[];
    // A combined project shows one board: its first repo with a board.
    final group = ProjectGroup.find(projects, selected);
    final projectId = group?.primary.id ?? selected;
    final project = group?.primary;
    final canLink = ref.watch(githubRegistryProvider) != null;
    if (ref.watch(projectsProvider).hasValue && projects.isEmpty) {
      return _Empty(
        icon: Icons.view_week_outlined,
        title: 'Link your first repository',
        text: 'Pick a repo and its Projects (v2) board. Its Status field becomes the columns.',
        action: canLink ? 'Link a repository' : null,
      );
    }
    final board = ref.watch(boardProvider(projectId));
    // GitHub won a conflict: say what changed there.
    ref.listen(syncConflictsProvider, (_, next) {
      if (next case AsyncData(:final value)) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value.message)));
      }
    });

    return switch (board) {
      AsyncData(:final value) => _BoardView(board: value, project: project, group: group),
      AsyncError(:final error) => _Empty(
        icon: Icons.cloud_off_outlined,
        title: "Couldn't load the board",
        text: error is AppFailure ? error.message : '$error',
        action: canLink && error is NotFoundFailure ? 'Link a board' : null,
        retry: () => ref.read(boardActionsProvider).refresh(projectId),
      ),
      _ => const Center(child: CircularProgressIndicator()),
    };
  }
}

class _BoardView extends ConsumerStatefulWidget {
  const _BoardView({required this.board, required this.project, this.group});

  final Board board;
  final Project? project;
  final ProjectGroup? group;

  @override
  ConsumerState<_BoardView> createState() => _BoardViewState();
}

class _BoardViewState extends ConsumerState<_BoardView> {
  bool _showAllDone = false;
  String? _hoverColumn;
  final _hScroll = ScrollController();

  /// Phone: the column shown, one at a time; swipe or tap a chip to change.
  final _pages = PageController();
  int _page = 0;

  /// Mirrors the filter's query, so a filter set elsewhere (a note's task
  /// chip) shows in the field and can be cleared.
  late final _query = TextEditingController(text: ref.read(boardFilterProvider).query);

  @override
  void dispose() {
    _pages.dispose();
    _hScroll.dispose();
    _query.dispose();
    super.dispose();
  }

  Board get board => widget.board;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _openPending());
  }

  @override
  void didUpdateWidget(_BoardView old) {
    super.didUpdateWidget(old);
    if (old.board != widget.board) WidgetsBinding.instance.addPostFrameCallback((_) => _openPending());
  }

  /// Opens the card a note's `#58` chip asked for, once it is on the board.
  void _openPending() {
    if (!mounted) return;
    final n = ref.read(pendingOpenTaskProvider);
    if (n == null) return;
    final item = board.items.where((i) => i.number == n).firstOrNull;
    if (item == null) return;
    ref.read(pendingOpenTaskProvider.notifier).clear();
    unawaited(_edit(item));
  }

  String _initials(String login) {
    final me = ref.read(accountProvider).value;
    return initialsForLogin(login, knownLogin: me?.login, knownInitials: me?.initials);
  }

  Future<void> _report(AppFailure? f) async {
    if (f == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(f.message)));
  }

  Future<void> _newTask([String? column]) async {
    final created = await showDialog<BoardItem>(
      context: context,
      builder: (_) => NewTaskDialog(
        projectId: board.projectId,
        repo: board.repo,
        repos: [
          for (final m in widget.group?.members ?? const <Project>[])
            if (m.repo != null) m.repo!,
        ],
        columns: board.columns,
        initialColumn: column ?? board.columns.first.id,
        me: ref.read(accountProvider).value?.login,
        labelColors: board.labelColors,
      ),
    );
    if (created == null || !mounted) return;
    final col = board.columns.where((c) => c.id == created.statusOptionId).firstOrNull?.name ?? 'the board';
    final text = created.isLocal
        ? 'Saved in $col. It will sync to GitHub when it can be reached.'
        : created.isDraft
        ? 'Draft added to $col'
        : 'Created #${created.number} in $col';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _edit(BoardItem item) => showDialog<bool>(
    context: context,
    builder: (_) => EditTaskDialog(
      projectId: board.projectId,
      repo: board.repo,
      item: item,
      issueUrl: board.issueUrl(item),
      projectItemUrl: board.itemUrl(item),
      labelColors: board.labelColors,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final filter = ref.watch(boardFilterProvider);
    ref.listen(boardFilterProvider, (_, f) {
      if (_query.text != f.query) _query.text = f.query;
    });
    final me = ref.watch(accountProvider).value?.login;
    final actions = ref.read(boardActionsProvider);
    final visible = board.items.where((i) => filter.matches(i, me: me)).toList();
    final allLabels = {for (final i in board.items) ...i.labels}.toList()..sort();

    if (isPhone(context)) return _phoneBoard(filter, visible, allLabels, actions);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(context, filter, allLabels),
        if (ref.watch(capabilitiesProvider).hasDocker) _LocalStackBanner(projectId: board.projectId),
        Expanded(
          child: LayoutBuilder(
            builder: (context, c) {
              const gap = 14.0;
              const pad = 24.0;
              final n = board.columns.length;
              final colWidth = math.max(272.0, (c.maxWidth - pad * 2 - gap * (n - 1)) / n);
              // Lanes fill the height; each lane scrolls its own cards.
              final laneHeight = math.max(320.0, c.maxHeight - 20 - 34);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Scrollbar(
                      controller: _hScroll,
                      thumbVisibility: colWidth * n + gap * (n - 1) + pad * 2 > c.maxWidth,
                      child: SingleChildScrollView(
                        controller: _hScroll,
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.fromLTRB(pad, 20, pad, 0),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final (i, col) in board.columns.indexed) ...[
                              if (i > 0) const SizedBox(width: gap),
                              SizedBox(
                                width: colWidth,
                                height: laneHeight,
                                child: _column(
                                  col,
                                  visible.where((x) => x.statusOptionId == col.id).toList(),
                                  actions,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(pad, 10, pad, 10),
                    child: Text(
                      'Drag a card to another column, or onto another card to reorder; changes sync to GitHub.',
                      style: TextStyle(fontSize: 12, color: AppColors.textFaint),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  /// Phone: filters, a chip per column, and one column at a time.
  Widget _phoneBoard(
    BoardFilter filter,
    List<BoardItem> visible,
    List<String> allLabels,
    BoardActions actions,
  ) {
    final columns = board.columns;
    final page = columns.isEmpty ? 0 : _page.clamp(0, columns.length - 1).toInt();
    void show(int i) {
      setState(() => _page = i);
      unawaited(_pages.animateToPage(i, duration: const Duration(milliseconds: 250), curve: Curves.easeOut));
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      floatingActionButton: FloatingActionButton(
        key: const Key('board.new'),
        tooltip: 'New task',
        backgroundColor: AppColors.accent,
        foregroundColor: AppColors.onAccent,
        onPressed: () => _newTask(columns.isEmpty ? null : columns[page].id),
        child: const Icon(Icons.add),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: SearchField(
              key: const Key('board.filter'),
              hint: 'Filter tasks, #number, label',
              width: double.infinity,
              controller: _query,
              onChanged: ref.read(boardFilterProvider.notifier).setQuery,
            ),
          ),
          PhoneChipBar(
            key: const Key('board.filters'),
            children: [
              PhoneChip(
                key: const Key('board.mine'),
                label: 'Assigned to me',
                selected: filter.mineOnly,
                onTap: ref.read(boardFilterProvider.notifier).toggleMine,
              ),
              PhoneChip(
                key: const Key('board.labels'),
                label: filter.labels.isEmpty ? 'Labels' : 'Labels · ${filter.labels.length}',
                selected: filter.labels.isNotEmpty,
                onTap: () => unawaited(_pickLabels(allLabels)),
              ),
              if (filter.isActive)
                PhoneChip(
                  key: const Key('board.clearFilters'),
                  label: 'Clear',
                  selected: false,
                  onTap: ref.read(boardFilterProvider.notifier).clear,
                ),
            ],
          ),
          const Divider(height: 1),
          PhoneChipBar(
            key: const Key('board.columns'),
            children: [
              for (final (i, col) in columns.indexed)
                PhoneChip(
                  key: Key('board.columnChip.${col.id}'),
                  label: col.name,
                  dot: columnColor(col.color),
                  count: visible.where((x) => x.statusOptionId == col.id).length,
                  selected: i == page,
                  onTap: () => show(i),
                ),
            ],
          ),
          Expanded(
            child: PageView(
              key: const Key('board.pages'),
              controller: _pages,
              onPageChanged: (i) => setState(() => _page = i),
              children: [
                for (final col in columns)
                  _phoneColumn(col, visible.where((x) => x.statusOptionId == col.id).toList(), actions),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _phoneColumn(BoardColumn col, List<BoardItem> items, BoardActions actions) {
    final isDone = col.id == board.columns.last.id;
    if (items.isEmpty) {
      return ListView(
        key: Key('column.${col.id}'),
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 80),
            child: Text(
              'No cards in ${col.name}',
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textFaint),
            ),
          ),
        ],
      );
    }
    final agents = ref.watch(agentsEnabledProvider);
    return ListView.separated(
      key: Key('column.${col.id}'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, i) {
        final item = items[i];
        return GestureDetector(
          key: Key('card.${item.id}'),
          onLongPress: () => unawaited(_moveSheet(item, actions)),
          child: BoardCard(
            agentStrip: agents ? CardAgentStrip(projectId: board.projectId, item: item) : null,
            item: item,
            dimmed: isDone,
            showRepo: widget.group?.isCombined ?? false,
            labelColors: board.labelColors,
            initialsFor: _initials,
            onRetry: () => actions.retry(board.projectId, item),
            onOpen: () => _edit(item),
            onConvert: () async => _report((await actions.convert(board.projectId, item)).errorOrNull),
          ),
        );
      },
    );
  }

  /// Long-press on a card: move it to another column, or open it.
  Future<void> _moveSheet(BoardItem item, BoardActions actions) async {
    final target = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.surface,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                item.number == null ? 'Move "${item.title}"' : 'Move #${item.number}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.dialogTitle,
              ),
            ),
            for (final col in board.columns)
              ListTile(
                key: Key('board.moveTo.${col.id}'),
                minTileHeight: 52,
                enabled: col.id != item.statusOptionId,
                leading: StatusDot(columnColor(col.color)),
                title: Text(col.name),
                trailing: col.id == item.statusOptionId
                    ? const Text('Current', style: TextStyle(fontSize: 12, color: AppColors.textMuted))
                    : null,
                onTap: () => Navigator.pop(context, col.id),
              ),
            const Divider(height: 1),
            ListTile(
              key: const Key('board.moveSheet.open'),
              minTileHeight: 52,
              leading: const Icon(Icons.open_in_full),
              title: const Text('Open task'),
              onTap: () => Navigator.pop(context, ''),
            ),
          ],
        ),
      ),
    );
    if (target == null || !mounted) return;
    if (target.isEmpty) {
      await _edit(item);
      return;
    }
    // A failed move is shown on the card itself (with Retry).
    await actions.move(board.projectId, item, target);
    final i = board.columns.indexWhere((c) => c.id == target);
    if (mounted && i >= 0) {
      final name = board.columns[i].name;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Moved to $name'),
          action: SnackBarAction(
            label: 'Show',
            onPressed: () {
              setState(() => _page = i);
              _pages.jumpToPage(i);
            },
          ),
        ),
      );
    }
  }

  Future<void> _pickLabels(List<String> allLabels) => showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    showDragHandle: true,
    builder: (context) => Consumer(
      builder: (context, ref, _) {
        final filter = ref.watch(boardFilterProvider);
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text('Labels', style: AppText.dialogTitle),
              ),
              if (allLabels.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Text(
                    "No labels on this board's cards",
                    style: TextStyle(color: AppColors.textMuted),
                  ),
                ),
              for (final l in allLabels)
                CheckboxListTile(
                  key: Key('board.label.$l'),
                  value: filter.labels.contains(l),
                  onChanged: (_) => ref.read(boardFilterProvider.notifier).toggleLabel(l),
                  title: Row(
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: LabelChip.colorOf(board.labelColors[l]),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Flexible(child: Text(l)),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );

  Widget _header(BuildContext context, BoardFilter filter, List<String> allLabels) {
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 14),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Title on the left (the title bar switches projects), actions on the right.
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    ProjectSwatch(board.projectId, size: 12),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Tooltip(
                        message: 'GitHub board: ${board.title}',
                        waitDuration: const Duration(milliseconds: 500),
                        child: Text(
                          widget.group?.name ?? widget.project?.name ?? board.repo.name,
                          style: AppText.pageTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              if (ref.watch(agentsEnabledProvider)) ...[
                const AskRequirementButton(),
                const SizedBox(width: 10),
              ],
              FilledButton.icon(
                onPressed: _newTask,
                icon: const Icon(Icons.add, size: 16),
                label: const Text('New task'),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            (widget.group?.isCombined ?? false)
                ? [for (final m in widget.group!.members) 'github.com/${m.repo?.fullName ?? m.id}']
                      .join('  ·  ')
                : 'github.com/${board.repo.fullName}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.mono.copyWith(color: AppColors.textMuted),
          ),
          const SizedBox(height: 12),
          // Filters on their own row so they never collide with the title.
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SearchField(
                key: const Key('board.filter'),
                hint: 'Filter tasks, #number, label',
                width: 280,
                controller: _query,
                onChanged: ref.read(boardFilterProvider.notifier).setQuery,
              ),
              _FilterButton(
                label: 'Assignee: me',
                active: filter.mineOnly,
                onPressed: ref.read(boardFilterProvider.notifier).toggleMine,
              ),
              PopupMenuButton<String>(
                key: const Key('board.labels'),
                tooltip: 'Filter by label',
                color: AppColors.surface,
                onSelected: ref.read(boardFilterProvider.notifier).toggleLabel,
                itemBuilder: (_) => [
                  // An empty menu doesn't open at all, which looks broken.
                  if (allLabels.isEmpty)
                    const PopupMenuItem(
                      enabled: false,
                      child: Text("No labels on this board's cards", style: TextStyle(fontSize: 13)),
                    ),
                  for (final l in allLabels)
                    PopupMenuItem(
                      key: Key('board.label.$l'),
                      value: l,
                      height: 36,
                      child: _LabelOption(
                        label: l,
                        color: LabelChip.colorOf(board.labelColors[l]),
                        checked: filter.labels.contains(l),
                      ),
                    ),
                ],
                child: IgnorePointer(
                  child: _FilterButton(
                    label: filter.labels.isEmpty ? 'Labels' : 'Labels · ${filter.labels.length}',
                    active: filter.labels.isNotEmpty,
                    onPressed: () {},
                  ),
                ),
              ),
              if (filter.isActive)
                TextButton.icon(
                  key: const Key('board.clearFilters'),
                  onPressed: ref.read(boardFilterProvider.notifier).clear,
                  icon: const Icon(Icons.close, size: 16),
                  label: const Text('Clear filters'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _column(BoardColumn col, List<BoardItem> items, BoardActions actions) {
    final isDone = col.id == board.columns.last.id;
    // Agents (beta) treat the first column as Backlog.
    final isBacklog = ref.watch(agentsEnabledProvider) && col.id == board.columns.first.id;
    final collapsed = isDone && !_showAllDone && items.length > 2;
    final shown = collapsed ? items.take(2).toList() : items;
    final hovering = _hoverColumn == col.id;

    return DragTarget<BoardItem>(
      onWillAcceptWithDetails: (d) {
        setState(() => _hoverColumn = col.id);
        // Within its own column, the empty space below the cards = the end.
        return d.data.statusOptionId != col.id || items.lastOrNull?.id != d.data.id;
      },
      onLeave: (_) => setState(() => _hoverColumn = null),
      onAcceptWithDetails: (d) async {
        setState(() => _hoverColumn = null);
        final last = items.where((i) => i.id != d.data.id).lastOrNull;
        // A failed move is shown on the card itself (with Retry), not as a toast.
        await actions.move(
          board.projectId,
          d.data,
          col.id,
          position: d.data.statusOptionId == col.id && last != null ? CardPosition.after(last.id) : null,
        );
      },
      builder: (context, candidates, _) {
        final accent = columnColor(col.color);
        final dropping = hovering && candidates.isNotEmpty;
        return Semantics(
          label: '${col.name} column, ${items.length} cards',
          container: true,
          child: Container(
            key: Key('column.${col.id}'),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: dropping ? AppColors.accentBg : AppColors.lane,
              borderRadius: BorderRadius.circular(AppRadii.xl),
              border: Border.all(color: dropping ? AppColors.accent : AppColors.borderInput),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Coloured strip marks each lane, like a Kanban column header.
                Container(height: 3, color: accent),
                Container(
                  padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                  decoration: const BoxDecoration(
                    border: Border(bottom: BorderSide(color: AppColors.borderStrong)),
                  ),
                  child: Row(
                    children: [
                      StatusDot(accent),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          col.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppColors.borderStrong),
                        ),
                        child: Text(
                          '${items.length}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ),
                      const Spacer(),
                      if (!isDone)
                        Tooltip(
                          message: 'Add task to ${col.name}',
                          child: _IconBox(
                            size: 26,
                            onPressed: () => _newTask(col.id),
                            child: const Icon(Icons.add, size: 14),
                          ),
                        )
                      else
                        const SizedBox(height: 26),
                    ],
                  ),
                ),
                if (isBacklog) BacklogAgentBar(projectId: board.projectId),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final item in shown) ...[
                          const SizedBox(height: 10),
                          _dropBefore(item, col, actions, child: _draggable(item, actions, dimmed: isDone)),
                        ],
                        if (collapsed) ...[
                          const SizedBox(height: 10),
                          OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              backgroundColor: Colors.transparent,
                              minimumSize: const Size.fromHeight(34),
                              foregroundColor: AppColors.textMuted,
                              textStyle: const TextStyle(fontSize: 12),
                            ),
                            onPressed: () => setState(() => _showAllDone = true),
                            child: Text('Show ${items.length - 2} more'),
                          ),
                        ],
                        if (items.isEmpty)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 24),
                            child: Text(
                              'No cards',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 12, color: AppColors.textFaint),
                            ),
                          ),
                        if (isBacklog) ...[
                          const SizedBox(height: 6),
                          const AskRequirementButton(compact: true),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Dropping a card on [item] puts it right before [item] (drag to
  /// reorder). GitHub keeps one order for the whole board, so the card goes
  /// after whatever card precedes [item] there (or to the top).
  Widget _dropBefore(BoardItem item, BoardColumn col, BoardActions actions, {required Widget child}) {
    CardPosition? before(BoardItem dragged) {
      final others = board.items.where((i) => i.id != dragged.id).toList();
      final at = others.indexWhere((i) => i.id == item.id);
      if (at < 0) return null;
      return at == 0 ? const CardPosition.top() : CardPosition.after(others[at - 1].id);
    }

    return DragTarget<BoardItem>(
      key: Key('dropBefore.${item.id}'),
      onWillAcceptWithDetails: (d) {
        if (d.data.id == item.id) return false;
        // Already right before this card in this column: nothing to do.
        final all = board.items;
        final i = all.indexWhere((x) => x.id == d.data.id);
        final j = all.indexWhere((x) => x.id == item.id);
        return !(d.data.statusOptionId == col.id &&
            i >= 0 &&
            i < j &&
            all.sublist(i + 1, j).every((x) => x.statusOptionId != col.id));
      },
      onAcceptWithDetails: (d) async {
        setState(() => _hoverColumn = null);
        await actions.move(board.projectId, d.data, col.id, position: before(d.data));
      },
      builder: (context, candidates, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (candidates.isNotEmpty)
            Container(
              key: const Key('board.dropLine'),
              height: 3,
              margin: const EdgeInsets.only(bottom: 6),
              decoration: BoxDecoration(color: AppColors.accent, borderRadius: BorderRadius.circular(2)),
            ),
          child,
        ],
      ),
    );
  }

  Widget _draggable(BoardItem item, BoardActions actions, {required bool dimmed}) {
    final agents = ref.watch(agentsEnabledProvider);
    BoardCard card({bool dragging = false}) => BoardCard(
      agentAction: agents && !dragging && !item.isDraft && item.number != null
          ? AssignAgentButton(projectId: board.projectId, item: item)
          : null,
      agentStrip: agents ? CardAgentStrip(projectId: board.projectId, item: item) : null,
      key: dragging ? null : Key('card.${item.id}'),
      item: item,
      dragging: dragging,
      dimmed: dimmed && !dragging,
      showRepo: widget.group?.isCombined ?? false,
      labelColors: board.labelColors,
      initialsFor: _initials,
      onRetry: () => actions.retry(board.projectId, item),
      onOpen: dragging ? null : () => _edit(item),
      onConvert: () async => _report((await actions.convert(board.projectId, item)).errorOrNull),
    );

    return LayoutBuilder(
      builder: (context, c) => Draggable<BoardItem>(
        data: item,
        feedback: Material(
          type: MaterialType.transparency,
          child: SizedBox(width: c.maxWidth, child: card(dragging: true)),
        ),
        childWhenDragging: Opacity(opacity: .35, child: card()),
        child: MouseRegion(cursor: SystemMouseCursors.grab, child: card()),
      ),
    );
  }
}

class _LocalStackBanner extends ConsumerWidget {
  const _LocalStackBanner({required this.projectId});

  final String projectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(switchStateProvider).value;
    if (state is! SwitchActive || !state.stack.any((p) => p.id == projectId)) return const SizedBox.shrink();
    // Every running repo of the (combined) project.
    final containers = [
      for (final n in state.stack.expand((p) => p.composeProjects))
        ...?ref.watch(containersProvider(n)).value,
    ];
    final healthy = containers.where((c) => c.isRunning && c.health != ContainerHealth.unhealthy).length;
    final appUrl = state.project.appUrl ?? _urlFromPorts(containers);

    Widget link(String text, VoidCallback onTap) => InkWell(
      onTap: onTap,
      child: Text(
        text,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: AppColors.successText),
      ),
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
      decoration: const BoxDecoration(
        color: AppColors.successBg,
        border: Border(bottom: BorderSide(color: Color(0xFF1B2E27))),
      ),
      child: Wrap(
        spacing: 14,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              StatusDot(AppColors.success, glow: true),
              SizedBox(width: 8),
              Text(
                'Local stack running',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.successText),
              ),
            ],
          ),
          Text(
            '$healthy/${containers.length} containers healthy · up ${formatUptime(DateTime.now().difference(state.since))}',
            style: const TextStyle(fontSize: 13, color: Color(0xFFA9C7BA)),
          ),
          if (appUrl != null)
            link('Open app · ${appUrl.authority} ↗', () => ref.read(linkOpenerProvider).open(appUrl)),
          link('Shell', () => context.go(AppRoute.terminal.path)),
          link('Docker details', () => context.go(AppRoute.local.path)),
        ],
      ),
    );
  }

  static Uri? _urlFromPorts(List<ContainerInfo> containers) {
    for (final c in containers) {
      for (final p in c.ports) {
        final host = p.split('→').first;
        if (host == '80' || host.startsWith('80') || host == '3000' || host == '8000') {
          return Uri.parse('http://localhost:$host');
        }
      }
    }
    return null;
  }
}

/// A row of the Labels filter: check box, GitHub colour dot, name.
class _LabelOption extends StatelessWidget {
  const _LabelOption({required this.label, required this.color, required this.checked});

  final String label;
  final Color? color;
  final bool checked;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: checked,
    child: Row(
      children: [
        Icon(
          checked ? Icons.check_box : Icons.check_box_outline_blank,
          size: 16,
          color: checked ? AppColors.accent : AppColors.textFaint,
        ),
        const SizedBox(width: 10),
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color ?? AppColors.textFaint, shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
      ],
    ),
  );
}

class _FilterButton extends StatelessWidget {
  const _FilterButton({required this.label, required this.active, required this.onPressed});

  final String label;
  final bool active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => OutlinedButton(
    style: OutlinedButton.styleFrom(
      // Same 36 px box as the filter field beside it (no tap-target padding).
      minimumSize: const Size(0, 36),
      maximumSize: const Size(double.infinity, 36),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.standard,
      backgroundColor: active ? AppColors.accentBg : AppColors.surface,
      side: BorderSide(color: active ? AppColors.accent : AppColors.borderStrong),
      foregroundColor: active ? AppColors.textStrong : AppColors.textBody,
    ),
    onPressed: onPressed,
    child: Text(label),
  );
}

class _IconBox extends StatelessWidget {
  const _IconBox({required this.onPressed, required this.child, this.size = 32});

  final VoidCallback? onPressed;
  final Widget child;
  final double size;

  @override
  Widget build(BuildContext context) => Material(
    color: AppColors.surface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadii.md),
      side: const BorderSide(color: AppColors.borderStrong),
    ),
    child: InkWell(
      borderRadius: BorderRadius.circular(AppRadii.md),
      onTap: onPressed,
      child: SizedBox.square(
        dimension: size,
        child: IconTheme(
          data: const IconThemeData(color: AppColors.textSecondary),
          child: Center(child: child),
        ),
      ),
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty({required this.icon, required this.title, required this.text, this.action, this.retry});

  final IconData icon;
  final String title;
  final String text;
  final String? action;
  final VoidCallback? retry;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 40, color: AppColors.textFaint),
          const SizedBox(height: 12),
          Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            children: [
              if (retry != null) OutlinedButton(onPressed: retry, child: const Text('Retry')),
              if (action != null)
                FilledButton(
                  onPressed: () => showDialog<bool>(context: context, builder: (_) => const LinkRepoDialog()),
                  child: Text(action!),
                ),
            ],
          ),
        ],
      ),
    ),
  );
}
