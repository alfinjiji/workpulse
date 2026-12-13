import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/app_settings.dart';
import '../../../core/providers.dart';
import '../../terminal/presentation/terminal_controller.dart';
import 'prod_confirm_dialog.dart';

/// Opens an SSH tab for [server], asking first when it is production.
Future<void> connectServer(BuildContext context, WidgetRef ref, ServerProfile server) async {
  if (server.isProd && ref.read(confirmProdProvider)) {
    final projects = ref.read(projectsProvider).value ?? const <Project>[];
    final settings = ref.read(appSettingsProvider);
    final name = projects.where((p) => p.id == server.projectId).firstOrNull?.name ?? server.projectId;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => ProdConfirmDialog(
        server: server,
        projectName: name,
        logPath: settings.sshSessionLog && ref.read(capabilitiesProvider).hasPty ? '${sshLogDir()}/' : null,
        readOnlyReminder: settings.prodReadOnlyReminder,
      ),
    );
    if (ok != true) return;
  }
  await ref.read(terminalTabsProvider.notifier).openSsh(server);
}
