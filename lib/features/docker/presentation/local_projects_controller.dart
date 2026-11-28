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
  if (current is SwitchActive && current.project != project) {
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
