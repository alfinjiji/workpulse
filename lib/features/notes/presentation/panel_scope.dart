import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/widgets/atoms.dart';

/// What the title bar panels (stickies, todos) list.
enum PanelScope {
  project('This project'),
  all('All');

  const PanelScope(this.label);
  final String label;
}

class PanelScopeController extends Notifier<PanelScope> {
  @override
  PanelScope build() => PanelScope.all;

  void set(PanelScope scope) => state = scope;
}

final panelScopeProvider = NotifierProvider<PanelScopeController, PanelScope>(PanelScopeController.new);

/// The ids "This project" covers: the selected one and the repos combined
/// with it.
Set<String> panelProjects(WidgetRef ref) {
  final selected = ref.watch(selectedProjectProvider);
  final projects = ref.watch(projectsProvider).value ?? const <Project>[];
  return {selected, ...?ProjectGroup.find(projects, selected)?.members.map((p) => p.id)};
}

/// The project a quick-added item is filed under; null (General) without one.
String? panelProjectId(WidgetRef ref) {
  final selected = ref.read(selectedProjectProvider);
  return selected.isEmpty ? null : selected;
}

/// A panel's title with the This project / All switch.
class PanelHeader extends ConsumerWidget {
  const PanelHeader({super.key, required this.title});
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Row(
    children: [
      Expanded(
        child: Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
      ),
      Segmented<PanelScope>(
        semanticLabel: '$title to show',
        options: {for (final s in PanelScope.values) s: s.label},
        value: ref.watch(panelScopeProvider),
        onChanged: ref.read(panelScopeProvider.notifier).set,
      ),
    ],
  );
}
