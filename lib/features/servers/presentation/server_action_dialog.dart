import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/theme/app_theme.dart';

/// Asks before a maintenance [action] runs on [server]. On a prod server
/// (with [typedForProd]) the server's name must be typed. Pops `true` to run.
class ServerActionDialog extends StatefulWidget {
  const ServerActionDialog({
    super.key,
    required this.server,
    required this.action,
    required this.typedForProd,
    this.estimate,
    this.sudoMissing = false,
  });

  final ServerProfile server;
  final MaintenanceAction action;
  final bool typedForProd;

  /// What it is expected to free, e.g. `about 3.1 GB`.
  final String? estimate;

  /// The probe found no passwordless sudo: the action will likely be refused.
  final bool sudoMissing;

  @override
  State<ServerActionDialog> createState() => _ServerActionDialogState();
}

class _ServerActionDialogState extends State<ServerActionDialog> {
  final _typed = TextEditingController();

  bool get _prod => widget.server.isProd;
  bool get _needsTyping => _prod && widget.typedForProd;
  bool get _ok => !_needsTyping || _typed.text.trim() == widget.server.name;

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  String get _title {
    final k = widget.action.kind;
    return k == MaintenanceKind.restartContainer
        ? 'Restart ${widget.action.container} on ${widget.server.name}?'
        : '${k.label} on ${widget.server.name}?';
  }

  @override
  Widget build(BuildContext context) {
    final k = widget.action.kind;
    return AlertDialog(
      key: const Key('serverOps.confirm'),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.xxl),
        side: _prod ? const BorderSide(color: AppColors.danger, width: 1.5) : BorderSide.none,
      ),
      title: Row(
        children: [
          Expanded(child: Text(_title, style: AppText.dialogTitle)),
          if (_prod)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.prodBg,
                borderRadius: BorderRadius.circular(AppRadii.sm),
              ),
              child: const Text(
                'PROD',
                style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: AppColors.prodText),
              ),
            ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              k.description,
              style: const TextStyle(fontSize: 13, color: AppColors.textBody, height: 1.45),
            ),
            if (widget.estimate case final e?) ...[
              const SizedBox(height: 8),
              Text('Expected to free $e.', style: const TextStyle(fontSize: 13, color: AppColors.textMuted)),
            ],
            const SizedBox(height: 10),
            Text(
              '${widget.server.user}@${widget.server.host}:${widget.server.port}',
              style: AppText.mono.copyWith(fontSize: 12, color: AppColors.textMuted),
            ),
            if (k.needsSudo) ...[
              const SizedBox(height: 10),
              _Note(
                key: const Key('serverOps.confirm.sudo'),
                warn: widget.sudoMissing,
                text: widget.sudoMissing
                    ? 'This login has no passwordless sudo, so the server will probably refuse. WorkPulse runs '
                          "'sudo -n' and never asks for or stores a sudo password."
                    : "Runs with 'sudo -n' (passwordless sudo). WorkPulse never stores a sudo password.",
              ),
            ],
            if (k == MaintenanceKind.restartContainer && _prod) ...[
              const SizedBox(height: 10),
              const _Note(
                warn: true,
                text: 'The container is down for a few seconds while it restarts; requests to it fail meanwhile.',
              ),
            ],
            if (_needsTyping) ...[
              const SizedBox(height: 14),
              Text.rich(
                TextSpan(
                  children: [
                    const TextSpan(text: 'Type '),
                    TextSpan(
                      text: widget.server.name,
                      style: AppText.mono.copyWith(color: AppColors.prodText),
                    ),
                    const TextSpan(text: ' to confirm.'),
                  ],
                ),
                style: const TextStyle(fontSize: 13, color: AppColors.prodText),
              ),
              const SizedBox(height: 6),
              TextField(
                key: const Key('serverOps.confirm.typed'),
                controller: _typed,
                autofocus: true,
                autocorrect: false,
                style: AppText.mono.copyWith(fontSize: 13),
                decoration: InputDecoration(hintText: widget.server.name, isDense: true),
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) {
                  if (_ok) Navigator.of(context).pop(true);
                },
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
        FilledButton(
          key: const Key('serverOps.confirm.run'),
          style: _prod
              ? FilledButton.styleFrom(backgroundColor: AppColors.danger, foregroundColor: Colors.white)
              : null,
          onPressed: _ok ? () => Navigator.of(context).pop(true) : null,
          child: Text(k == MaintenanceKind.restartContainer ? 'Restart' : 'Run'),
        ),
      ],
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({super.key, required this.text, this.warn = false});

  final String text;
  final bool warn;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: warn ? const Color(0xFF2A2212) : AppColors.column,
      borderRadius: BorderRadius.circular(AppRadii.md),
      border: Border.all(color: warn ? const Color(0xFF574516) : AppColors.border),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          warn ? Icons.warning_amber_rounded : Icons.shield_outlined,
          size: 15,
          color: warn ? AppColors.warning : AppColors.textMuted,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 12,
              height: 1.4,
              color: warn ? const Color(0xFFF2C86B) : AppColors.textMuted,
            ),
          ),
        ),
      ],
    ),
  );
}
