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
    if (ok != true || !context.mounted) return;
    // Phone: production also needs the owner's fingerprint, face or screen lock.
    final auth = ref.read(deviceAuthProvider);
    if (auth != null) {
      final r = await auth.confirm('Open a production shell on ${server.host}');
      if (!context.mounted) return;
      if (r != DeviceAuthResult.ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              r == DeviceAuthResult.unavailable
                  ? 'Set up a fingerprint, face or screen lock on this phone to open production shells.'
                  : 'Not connected: the check was cancelled.',
            ),
          ),
        );
        return;
      }
    }
  }
  await ref.read(terminalTabsProvider.notifier).openSsh(server);
}
