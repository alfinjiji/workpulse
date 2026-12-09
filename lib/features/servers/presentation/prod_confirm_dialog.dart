import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/theme/app_theme.dart';

/// Red confirmation before a production shell opens (or anything else runs
/// on a prod server: pass [title] and [confirmLabel]). Pops `true` to go on.
class ProdConfirmDialog extends StatelessWidget {
  const ProdConfirmDialog({
    super.key,
    required this.server,
    required this.projectName,
    this.logPath,
    this.readOnlyReminder = true,
    this.title,
    this.confirmLabel = 'Connect to prod',
    this.showSessionLog = true,
  });

  /// Defaults to "Open a shell on `project` `server`?".
  final String? title;
  final String confirmLabel;
  final bool showSessionLog;

  final ServerProfile server;
  final String projectName;

  /// Where this session is logged; null when logging is off.
  final String? logPath;
  final bool readOnlyReminder;

  @override
  Widget build(BuildContext context) {
    Widget row(String k, String v, {Color? color}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          SizedBox(
            width: 120,
            child: Text(k, style: const TextStyle(fontSize: 13, color: AppColors.textMuted)),
          ),
          Expanded(
            child: Text(v, style: AppText.mono.copyWith(fontSize: 13, color: color ?? AppColors.text)),
          ),
        ],
      ),
    );
    final pinned = server.hostKeyFingerprint != null;

    return Dialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.xxl),
        side: const BorderSide(color: AppColors.danger, width: 2),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Semantics(
          scopesRoute: true,
          explicitChildNodes: true,
          namesRoute: true,
          label: 'Production connection',
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                decoration: const BoxDecoration(
                  color: AppColors.prodBg,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadii.xxl)),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.warning_amber_rounded, size: 18, color: AppColors.prodText),
                    SizedBox(width: 10),
                    Text(
                      'PRODUCTION',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1,
                        color: AppColors.prodText,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 18, 24, 8),
                child: Text(
                  title ?? 'Open a shell on $projectName ${server.name}?',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  children: [
                    row('Host', '${server.user}@${server.host}:${server.port}'),
                    row(
                      'Sign in with',
                      server.authKind == SshAuthKind.key ? 'SSH key from vault' : 'Password from vault',
                    ),
                    row(
                      'Host key',
                      pinned ? 'pinned · must match to connect' : 'not pinned: connection will be refused',
                      color: pinned ? AppColors.successText : AppColors.dangerText,
                    ),
                    if (showSessionLog) row('Session log', logPath ?? 'off'),
                    if (readOnlyReminder)
                      row(
                        'Reminder',
                        'Read-only by default: no deploys or writes from here',
                        color: AppColors.prodText,
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(24),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    OutlinedButton(
                      autofocus: true,
                      onPressed: () => Navigator.of(context).pop(false),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 10),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.danger,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => Navigator.of(context).pop(true),
                      child: Text(confirmLabel),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
