import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import 'switch_warning_dialog.dart';

/// Starts [project], asking first when another project is running.
/// Returns the failure, if any; null when started or cancelled.
Future<AppFailure?> startProject(BuildContext context, WidgetRef ref, Project project) async {
  final switcher = ref.read(projectSwitcherProvider);
  final current = switcher.current;
  // Another repo of the same combined project joins it rather than replacing
  // it. Read the running one's group now: it may have been combined since.
  final projects = ref.read(projectsProvider).value ?? const <Project>[];
  final runningGroup = current is SwitchActive
      ? (projects.where((p) => p.id == current.project.id).firstOrNull ?? current.project).groupId
      : null;
  // Nothing to warn about when only hosted apps are up: they keep running.
  final stops =
      current is SwitchActive &&
      current.stack.any((p) => p.composeProjects.any((n) => !hostedComposeProjects.contains(n)));
  if (current is SwitchActive && stops && runningGroup != project.groupId) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => SwitchWarningDialog(from: current.project, to: project),
    );
    if (ok != true) return null;
  }
  return (await switcher.activate(project)).errorOrNull;
}

/// Restarts every container of the project.
Future<AppFailure?> restartAll(WidgetRef ref, List<ContainerInfo> containers) async {
  final engine = ref.read(dockerEngineProvider);
  for (final c in containers) {
    final r = await engine.restart(c.id);
    if (r case Err(:final error)) return error;
  }
  return null;
}

/// `docker compose stop`: containers stop but are kept.
Future<AppFailure?> stopAll(WidgetRef ref, List<ContainerInfo> containers) async {
  final engine = ref.read(dockerEngineProvider);
  for (final c in containers.where((c) => c.isRunning)) {
    final r = await engine.stop(c.id);
    if (r case Err(:final error)) return error;
  }
  return null;
}

/// `docker rm` on each container, in order. Stops at the first failure and
/// returns it with how many were removed before it.
Future<({int removed, AppFailure? failure})> removeContainers(
  WidgetRef ref,
  List<ContainerInfo> containers,
) async {
  final engine = ref.read(dockerEngineProvider);
  var removed = 0;
  for (final c in containers) {
    final r = await engine.remove(c.id);
    if (r case Err(:final error)) return (removed: removed, failure: error);
    removed++;
  }
  return (removed: removed, failure: null);
}
