import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/theme/app_theme.dart';

/// Colour dot per project, stable across screens.
Color projectColor(String id) {
  const palette = [
    AppColors.accent,
    AppColors.success,
    AppColors.purple,
    AppColors.warning,
    Color(0xFFF27FB8),
  ];
  return palette[id.codeUnits.fold<int>(0, (a, b) => a + b) % palette.length];
}

/// Searchable multi-select Project dropdown with counts (shared by Pull
/// requests and, later, Notes).
class ProjectFilterButton extends ConsumerStatefulWidget {
  const ProjectFilterButton({
    super.key,
    required this.projects,
    required this.selected,
    required this.counts,
    required this.onToggle,
    required this.onAll,
  });

  final List<Project> projects;
  final Set<String> selected;
  final Map<String, int> counts;
  final ValueChanged<String> onToggle;
  final VoidCallback onAll;

  @override
  ConsumerState<ProjectFilterButton> createState() => _ProjectFilterButtonState();
}

class _ProjectFilterButtonState extends ConsumerState<ProjectFilterButton> {
  final _link = LayerLink();
  final _overlay = OverlayPortalController();
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  String get _label => switch (widget.selected.length) {
    0 => 'All projects',
    1 => widget.selected.first,
    final n => '$n projects',
  };

  int get _count => widget.selected.isEmpty
      ? widget.counts.values.fold(0, (a, b) => a + b)
      : widget.selected.fold(0, (a, id) => a + (widget.counts[id] ?? 0));

  @override
  Widget build(BuildContext context) {
    return CompositedTransformTarget(
      link: _link,
      child: OverlayPortal(
        controller: _overlay,
        overlayChildBuilder: (_) => Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: _overlay.hide),
            ),
            CompositedTransformFollower(
              link: _link,
              targetAnchor: Alignment.bottomLeft,
              offset: const Offset(0, 6),
              child: Align(alignment: Alignment.topLeft, child: _panel()),
            ),
          ],
        ),
        child: Semantics(
          button: true,
          expanded: _overlay.isShowing,
          label: 'Project filter: $_label',
          child: OutlinedButton(
            key: const Key('projectFilter.button'),
            onPressed: () => setState(_overlay.toggle),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_label),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: AppColors.navActive,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$_count',
                    style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                  ),
                ),
                const SizedBox(width: 6),
                const Icon(Icons.expand_more, size: 15),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _panel() {
    return StatefulBuilder(
      builder: (context, setPanel) {
        final q = _query.text.trim().toLowerCase();
        final matches = widget.projects.where((p) => p.name.toLowerCase().contains(q)).toList();
        Widget option({
          required Key key,
          required bool on,
          required String name,
          required int count,
          required VoidCallback onTap,
          Color? dot,
        }) => Semantics(
          selected: on,
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(AppRadii.md),
            onTap: () {
              onTap();
              setPanel(() {});
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  Icon(
                    on ? Icons.check_box : Icons.check_box_outline_blank,
                    size: 16,
                    color: on ? AppColors.accent : AppColors.textFaint,
                  ),
                  const SizedBox(width: 10),
                  if (dot != null) ...[
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(child: Text(name, style: const TextStyle(fontSize: 13))),
                  Text('$count', style: const TextStyle(fontSize: 12, color: AppColors.textFaint)),
                ],
              ),
            ),
          ),
        );

        return Material(
          color: AppColors.surface,
          elevation: 12,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.xl),
            side: const BorderSide(color: AppColors.borderInput),
          ),
          child: SizedBox(
            width: 280,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: TextField(
                    key: const Key('projectFilter.search'),
                    controller: _query,
                    autofocus: true,
                    onChanged: (_) => setPanel(() {}),
                    style: const TextStyle(fontSize: 13),
                    decoration: const InputDecoration(
                      hintText: 'Search projects',
                      prefixIcon: Icon(Icons.search, size: 16),
                      prefixIconConstraints: BoxConstraints(minWidth: 34),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: option(
                    key: const Key('projectFilter.all'),
                    on: widget.selected.isEmpty,
                    name: 'All projects',
                    count: widget.counts.values.fold(0, (a, b) => a + b),
                    onTap: widget.onAll,
                  ),
                ),
                const Divider(),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 260),
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    children: [
                      for (final p in matches)
                        option(
                          key: Key('projectFilter.${p.id}'),
                          on: widget.selected.contains(p.id),
                          name: p.name,
                          count: widget.counts[p.id] ?? 0,
                          dot: projectColor(p.id),
                          onTap: () => widget.onToggle(p.id),
                        ),
                      if (matches.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(12),
                          child: Text(
                            'No projects match.',
                            style: TextStyle(fontSize: 13, color: AppColors.textFaint),
                          ),
                        ),
                    ],
                  ),
                ),
                const Divider(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                  child: Row(
                    children: [
                      TextButton(
                        onPressed: () {
                          widget.onAll();
                          setPanel(() {});
                        },
                        child: const Text('Clear'),
                      ),
                      const Spacer(),
                      FilledButton(onPressed: () => setState(_overlay.hide), child: const Text('Done')),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
