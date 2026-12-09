import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../vault/presentation/vault_controller.dart';
import '../../vault/presentation/vault_page.dart' show VaultUnlockCard;
import 'add_host_dialog.dart' show confirmProdHost;

/// A host card's actions (#51), all over SSH: Install / Update agent, Drain,
/// Disable, Remove, and in the menu Apply config, Runner PAT and Reinstall.
/// While one runs, its progress replaces the buttons.
class HostActions extends ConsumerWidget {
  const HostActions({super.key, required this.host});

  final RunnerHost host;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = host.id;
    if (host.activity case final activity?) {
      return Row(
        key: Key('host.$id.activity'),
        children: [
          const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              activity,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
          ),
        ],
      );
    }
    final installed = host.status != null;
    final draining = host.draining || (host.status?.draining ?? false);
    Widget button(String key, String label, IconData icon, VoidCallback onPressed, {Color? color}) =>
        OutlinedButton.icon(
          key: Key('host.$id.$key'),
          style: OutlinedButton.styleFrom(
            foregroundColor: color,
            visualDensity: VisualDensity.compact,
            textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
          ),
          onPressed: onPressed,
          icon: Icon(icon, size: 15),
          label: Text(label),
        );
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (!installed)
          FilledButton.icon(
            key: Key('host.$id.install'),
            onPressed: () => _install(context, ref),
            icon: const Icon(Icons.download_outlined, size: 15),
            label: const Text('Install agent'),
          )
        else if (host.agentOutdated)
          FilledButton.icon(
            key: Key('host.$id.update'),
            onPressed: () => _run(context, ref, 'Update wp-agent', (r) => r.update(id), done: (msg) => msg),
            icon: const Icon(Icons.system_update_alt, size: 15),
            label: const Text('Update agent to $kAgentVersion'),
          ),
        if (host.enabled && installed)
          draining
              ? button(
                  'resume',
                  'Resume',
                  Icons.play_arrow_outlined,
                  () => _run(
                    context,
                    ref,
                    'Resume',
                    (r) => r.setDraining(id, false),
                    done: (_) => 'Resumed ${host.name}',
                  ),
                )
              : button(
                  'drain',
                  'Drain',
                  Icons.hourglass_bottom,
                  () => _confirmThen(
                    context,
                    ref,
                    title: 'Drain ${host.name}?',
                    text:
                        'Running jobs finish; no new runner registers and idle ones are removed. Queued jobs wait for '
                        'other hosts (or overflow). Resume any time.',
                    confirm: 'Drain',
                    action: (r) => r.setDraining(id, true),
                    done: 'Draining ${host.name}',
                  ),
                ),
        if (host.enabled)
          button(
            'disable',
            'Disable',
            Icons.block,
            () => _confirmThen(
              context,
              ref,
              title: 'Disable ${host.name}?',
              text:
                  'The host is drained (running jobs finish, none start) and WorkPulse stops reading its status '
                  'until you enable it again. wp-agent keeps running there.',
              confirm: 'Disable',
              action: (r) => r.setEnabled(id, false),
              done: 'Disabled ${host.name}',
            ),
          )
        else
          button(
            'enable',
            'Enable',
            Icons.check_circle_outline,
            () => _run(
              context,
              ref,
              'Enable',
              (r) => r.setEnabled(id, true),
              done: (_) => 'Enabled ${host.name}',
            ),
          ),
        button(
          'remove',
          'Remove',
          Icons.delete_outline,
          () => removeHost(context, ref, host),
          color: AppColors.dangerText,
        ),
        PopupMenuButton<String>(
          key: Key('host.$id.more'),
          tooltip: 'More actions',
          icon: const Icon(Icons.more_horiz, size: 18, color: AppColors.textMuted),
          onSelected: (v) => switch (v) {
            'config' => _run(
              context,
              ref,
              'Apply config',
              (r) => r.pushConfig(id),
              done: (v) => 'Wrote config v$v to ${host.name}; the agent applies it within seconds',
            ),
            'pat' => _pat(context, ref),
            _ => _install(context, ref),
          },
          itemBuilder: (_) => [
            if (installed)
              PopupMenuItem(key: Key('host.$id.config'), value: 'config', child: const Text('Apply config')),
            PopupMenuItem(
              key: Key('host.$id.pat'),
              value: 'pat',
              child: Text(host.hasRunnerPat ? 'Rotate runner PAT…' : 'Set runner PAT…'),
            ),
            if (installed)
              PopupMenuItem(
                key: Key('host.$id.reinstall'),
                value: 'install',
                child: const Text('Reinstall agent…'),
              ),
          ],
        ),
      ],
    );
  }

  ServerProfile? _server(WidgetRef ref) => (ref.read(serversProvider).value ?? const <ServerProfile>[])
      .where((s) => s.id == host.serverId)
      .firstOrNull;

  Future<void> _run<T>(
    BuildContext context,
    WidgetRef ref,
    String action,
    Future<AppResult<T>> Function(RunnerHostRepo repo) call, {
    required String Function(T value) done,
  }) async {
    final server = _server(ref);
    if (server != null && !await confirmProdHost(context, ref, server, action)) return;
    if (!context.mounted) return;
    final repo = ref.read(runnerHostRepoProvider);
    final messenger = ScaffoldMessenger.of(context);
    final r = await call(repo);
    messenger.showSnackBar(
      SnackBar(
        content: Text(switch (r) {
          Ok(:final value) => done(value),
          Err(:final error) => error.message,
        }),
      ),
    );
  }

  Future<void> _confirmThen(
    BuildContext context,
    WidgetRef ref, {
    required String title,
    required String text,
    required String confirm,
    required Future<AppResult<void>> Function(RunnerHostRepo repo) action,
    required String done,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        title: title,
        width: 480,
        body: Text(text, style: const TextStyle(fontSize: 14, color: AppColors.textSecondary, height: 1.4)),
        footer: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            const SizedBox(width: 8),
            FilledButton(
              key: const Key('host.action.confirm'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(confirm),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !context.mounted) return;
    await _run(context, ref, confirm, action, done: (_) => done);
  }

  Future<void> _install(BuildContext context, WidgetRef ref) async {
    final pat = await showDialog<String>(
      context: context,
      builder: (_) => RunnerPatDialog(host: host, install: true),
    );
    if (pat == null || !context.mounted) return;
    await _run(
      context,
      ref,
      'Install wp-agent',
      (r) => r.install(host.id, runnerPat: pat.isEmpty ? null : pat),
      done: (msg) => msg,
    );
  }

  Future<void> _pat(BuildContext context, WidgetRef ref) async {
    final pat = await showDialog<String>(
      context: context,
      builder: (_) => RunnerPatDialog(host: host, install: false),
    );
    if (pat == null || pat.isEmpty || !context.mounted) return;
    await _run(
      context,
      ref,
      'Set the runner PAT',
      (r) => r.setRunnerPat(host.id, pat),
      done: (_) => 'Runner PAT stored in the vault and written to ${host.name}; the agent uses it right away',
    );
  }
}

/// Asks to remove [host]: by default wp-agent is stopped there first
/// (runners deregistered), or WorkPulse only forgets it.
Future<void> removeHost(BuildContext context, WidgetRef ref, RunnerHost host) async {
  final stop = await showDialog<bool>(
    context: context,
    builder: (_) => _RemoveHostDialog(host: host),
  );
  if (stop == null || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  final r = await ref.read(runnerHostRepoProvider).remove(host.id, stopAgent: stop);
  messenger.showSnackBar(
    SnackBar(
      content: Text(switch (r) {
        Ok() =>
          stop ? 'Stopped wp-agent on ${host.name} and removed it' : 'Removed ${host.name} from WorkPulse',
        Err(:final error) => error.message,
      }),
    ),
  );
}

class _RemoveHostDialog extends StatefulWidget {
  const _RemoveHostDialog({required this.host});
  final RunnerHost host;

  @override
  State<_RemoveHostDialog> createState() => _RemoveHostDialogState();
}

class _RemoveHostDialogState extends State<_RemoveHostDialog> {
  late bool _stop = !widget.host.isLocal;

  @override
  Widget build(BuildContext context) => AppDialog(
    title: 'Remove ${widget.host.name}?',
    width: 500,
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _stop
              ? 'WorkPulse stops wp-agent on the machine (docker compose down): it deregisters its runners from '
                    'GitHub; running jobs are cancelled. The runner PAT file goes too. Then the host and its project '
                    'pins are forgotten.'
              : 'WorkPulse stops reading its status and forgets which projects were pinned to it. Nothing changes '
                    'on the machine: wp-agent and its runners keep running.',
          style: const TextStyle(fontSize: 14, color: AppColors.textSecondary, height: 1.4),
        ),
        if (!widget.host.isLocal) ...[
          const SizedBox(height: 12),
          CheckboxListTile(
            key: const Key('host.remove.stop'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _stop,
            onChanged: (v) => setState(() => _stop = v ?? false),
            title: const Text(
              'Stop wp-agent on the host and deregister its runners',
              style: TextStyle(fontSize: 13),
            ),
          ),
        ],
      ],
    ),
    footer: Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        const SizedBox(width: 8),
        FilledButton(
          key: const Key('host.remove.confirm'),
          style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
          onPressed: () => Navigator.pop(context, _stop),
          child: const Text('Remove host'),
        ),
      ],
    ),
  );
}

/// Asks for the runner PAT: on install (optional when the host already has
/// one) or to set / rotate it. Pops with the PAT ('' = keep the host's), or
/// null when cancelled. The PAT goes to the vault and the host only.
class RunnerPatDialog extends ConsumerStatefulWidget {
  const RunnerPatDialog({super.key, required this.host, required this.install});

  final RunnerHost host;
  final bool install;

  @override
  ConsumerState<RunnerPatDialog> createState() => _RunnerPatDialogState();
}

class _RunnerPatDialogState extends ConsumerState<RunnerPatDialog> {
  final _pat = TextEditingController();

  @override
  void initState() {
    super.initState();
    _pat.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _pat.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final unlocked = ref.watch(vaultSessionProvider).unlocked;
    final pat = _pat.text.trim();
    final host = widget.host;
    final canGo = unlocked && (widget.install || pat.isNotEmpty);
    return AppDialog(
      title: widget.install ? 'Install wp-agent on ${host.name}' : 'Runner PAT for ${host.name}',
      width: 560,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.install) ...[
            const Text(
              'WorkPulse uploads the runner stack (compose file, Dockerfiles with pinned base images and the agent '
              'sources, shipped with this version), writes config.json for the projects that run on this host and '
              'runs make up there. The images build on the host: the first time downloads a few hundred MB. A stack '
              'set up by hand is taken over, not duplicated.',
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary, height: 1.4),
            ),
            const SizedBox(height: 10),
            const Text(
              'Needs Docker with the compose plugin, make and tar on the host, and the SSH user in the docker group.',
              style: TextStyle(fontSize: 12, color: AppColors.textMuted, height: 1.4),
            ),
            const SizedBox(height: 16),
          ],
          FieldLabel(widget.install ? 'Runner PAT (optional when the host has one)' : 'New runner PAT'),
          TextField(
            key: const Key('host.pat'),
            controller: _pat,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            decoration: const InputDecoration(hintText: 'github_pat_…'),
          ),
          const SizedBox(height: 8),
          const Text(
            'Fine-grained PAT for the private repos only: Administration read & write, Actions read, Variables '
            'read & write (overflow). Kept in the vault and in ~/.config/workpulse-agent/github.token (0600) on the '
            'host; the agent picks up a new one without a restart.',
            style: TextStyle(fontSize: 12, color: AppColors.textMuted, height: 1.4),
          ),
          if (!unlocked) ...[
            const SizedBox(height: 16),
            const Text(
              "The server's SSH key and the PAT live in the vault: unlock it first.",
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 10),
            const VaultUnlockCard(compact: true),
          ],
        ],
      ),
      footer: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          const SizedBox(width: 8),
          FilledButton(
            key: const Key('host.pat.confirm'),
            onPressed: canGo ? () => Navigator.pop(context, pat) : null,
            child: Text(widget.install ? 'Install' : 'Save PAT'),
          ),
        ],
      ),
    );
  }
}
