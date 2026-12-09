import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/app_settings.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../servers/presentation/prod_confirm_dialog.dart';
import '../../vault/presentation/vault_controller.dart';
import '../../vault/presentation/vault_page.dart' show VaultUnlockCard;
import 'deployments_providers.dart';

/// Asks before running anything on a prod server (when Settings → Servers
/// says to). True to go on.
Future<bool> confirmProdHost(BuildContext context, WidgetRef ref, ServerProfile server, String action) async {
  if (!server.isProd || !ref.read(confirmProdProvider)) return true;
  final projects = ref.read(projectsProvider).value ?? const <Project>[];
  final name = projects.where((p) => p.id == server.projectId).firstOrNull?.name ?? server.projectId;
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => ProdConfirmDialog(
      server: server,
      projectName: name,
      title: '$action on $name ${server.name}?',
      confirmLabel: '$action prod server',
      showSessionLog: false,
      readOnlyReminder: ref.read(appSettingsProvider).prodReadOnlyReminder,
    ),
  );
  return ok == true;
}

/// Settings → Pipelines → Hosts → Add host: pick a server profile, probe it
/// over SSH (read-only) for cores, RAM, disk and suggested slots, then add
/// it. Pops with the added [RunnerHost].
class AddHostDialog extends ConsumerStatefulWidget {
  const AddHostDialog({super.key});

  @override
  ConsumerState<AddHostDialog> createState() => _AddHostDialogState();
}

class _AddHostDialogState extends ConsumerState<AddHostDialog> {
  final _name = TextEditingController();
  String? _serverId;
  RunnerHostProbe? _probe;
  String? _probeError;
  bool _probing = false;
  bool _adding = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _pick(ServerProfile s) => setState(() {
    _serverId = s.id;
    if (_name.text.trim().isEmpty || _servers.any((o) => o.name == _name.text.trim())) _name.text = s.name;
    _probe = null;
    _probeError = null;
    _error = null;
  });

  List<ServerProfile> get _servers => ref.read(serversProvider).value ?? const [];

  Future<void> _runProbe(ServerProfile server) async {
    if (!await confirmProdHost(context, ref, server, 'Probe')) return;
    setState(() => (_probing = true, _probe = null, _probeError = null));
    final r = await ref.read(runnerHostRepoProvider).probe(server.id);
    if (!mounted) return;
    setState(() {
      _probing = false;
      switch (r) {
        case Ok(:final value):
          _probe = value;
        case Err(:final error):
          _probeError = error.message;
      }
    });
  }

  Future<void> _add(ServerProfile server) async {
    setState(() => (_adding = true, _error = null));
    final r = await ref
        .read(runnerHostRepoProvider)
        .add(serverId: server.id, name: _name.text, probe: _probe);
    if (!mounted) return;
    switch (r) {
      case Ok(:final value):
        Navigator.of(context).pop(value);
      case Err(:final error):
        setState(() => (_adding = false, _error = error.message));
    }
  }

  @override
  Widget build(BuildContext context) {
    final taken = {for (final h in ref.watch(runnerHostsProvider).value ?? const <RunnerHost>[]) ?h.serverId};
    final servers = [
      for (final s in ref.watch(serversProvider).value ?? const <ServerProfile>[])
        if (!taken.contains(s.id)) s,
    ];
    final server = servers.where((s) => s.id == _serverId).firstOrNull;
    final unlocked = ref.watch(vaultSessionProvider).unlocked;
    final probe = _probe;

    return AppDialog(
      title: 'Add runner host',
      width: 560,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'WorkPulse reaches the host over SSH with one of your server profiles (its vault key and pinned '
            'host key). Probing only reads; nothing is installed or changed on the host.',
            style: TextStyle(fontSize: 13, color: AppColors.textSecondary, height: 1.4),
          ),
          const SizedBox(height: 16),
          if (servers.isEmpty)
            const Text(
              'No server profiles left to add. Add the machine in Settings → Servers first.',
              key: Key('host.noServers'),
              style: TextStyle(fontSize: 13, color: AppColors.warning),
            )
          else ...[
            const FieldLabel('Server profile'),
            DropdownButtonFormField<String>(
              key: const Key('host.server'),
              initialValue: server?.id,
              isExpanded: true,
              hint: const Text('Pick a server'),
              dropdownColor: AppColors.surface,
              style: const TextStyle(fontSize: 14, color: AppColors.text),
              items: [
                for (final s in servers)
                  DropdownMenuItem(
                    value: s.id,
                    child: Text(
                      '${s.projectId} · ${s.name} · ${s.address}${s.isProd ? '  PROD' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (id) {
                final s = servers.where((s) => s.id == id).firstOrNull;
                if (s != null) _pick(s);
              },
            ),
            const SizedBox(height: 16),
            const FieldLabel('Host name'),
            TextField(
              key: const Key('host.name'),
              controller: _name,
              decoration: const InputDecoration(hintText: 'Home server'),
            ),
            if (!unlocked) ...[
              const SizedBox(height: 16),
              const Text(
                "The server's SSH key is in the vault: unlock it to probe.",
                style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 10),
              const VaultUnlockCard(compact: true),
            ],
            const SizedBox(height: 16),
            _ProbePanel(
              probe: probe,
              error: _probeError,
              probing: _probing,
              onProbe: server == null || _probing ? null : () => _runProbe(server),
            ),
          ],
          if (_error case final e?)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                e,
                key: const Key('host.error'),
                style: const TextStyle(fontSize: 13, color: AppColors.dangerText),
              ),
            ),
        ],
      ),
      footer: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          const SizedBox(width: 8),
          FilledButton(
            key: const Key('host.add'),
            onPressed: server != null && probe != null && _name.text.trim().isNotEmpty && !_adding
                ? () => _add(server)
                : null,
            child: Text(_adding ? 'Adding…' : 'Add host'),
          ),
        ],
      ),
    );
  }
}

/// The Probe button and what it found (or why it failed).
class _ProbePanel extends StatelessWidget {
  const _ProbePanel({required this.probe, required this.error, required this.probing, required this.onProbe});

  final RunnerHostProbe? probe;
  final String? error;
  final bool probing;
  final VoidCallback? onProbe;

  @override
  Widget build(BuildContext context) {
    final p = probe;
    final ok = p != null;
    final failed = error != null;
    return Container(
      key: const Key('host.probe.panel'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: ok ? AppColors.successBg : AppColors.input,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(
          color: ok
              ? AppColors.successBorder
              : failed
              ? AppColors.dangerBorder
              : AppColors.borderInput,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              ok ? Icons.check_circle_outline : (failed ? Icons.error_outline : Icons.memory),
              size: 18,
              color: ok ? AppColors.success : (failed ? AppColors.dangerText : AppColors.textMuted),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: p != null
                ? _ProbeResult(p)
                : Text(
                    error ??
                        (probing
                            ? 'Probing over SSH…'
                            : 'Probe the server: reads its cores, RAM and free disk and suggests how many jobs '
                                  'it can run at once.'),
                    key: Key(failed ? 'host.probe.error' : 'host.probe.hint'),
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.4,
                      color: failed ? AppColors.dangerText : AppColors.textSecondary,
                    ),
                  ),
          ),
          const SizedBox(width: 10),
          OutlinedButton(
            key: const Key('host.probe'),
            onPressed: onProbe,
            child: Text(probing ? 'Probing…' : (ok || failed ? 'Probe again' : 'Probe')),
          ),
        ],
      ),
    );
  }
}

class _ProbeResult extends StatelessWidget {
  const _ProbeResult(this.p);
  final RunnerHostProbe p;

  @override
  Widget build(BuildContext context) {
    Widget row(String k, String v, {Key? key}) => Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(k, style: const TextStyle(fontSize: 13, color: AppColors.textMuted)),
          ),
          Expanded(
            child: Text(
              v,
              key: key,
              style: const TextStyle(fontSize: 13, color: AppColors.text),
            ),
          ),
        ],
      ),
    );
    return Column(
      key: const Key('host.probe.result'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        row(
          'CPU',
          [
            '${p.cpus} cores',
            if (p.arch.isNotEmpty) p.arch,
            if (p.load1 case final l?) 'load ${l.toStringAsFixed(2)}',
          ].join(' · '),
          key: const Key('host.probe.cpu'),
        ),
        row('RAM', '${_gb(p.memoryGb)} GB', key: const Key('host.probe.ram')),
        row('Disk', switch ((p.diskFreeGb, p.diskTotalGb)) {
          (final free?, final total?) =>
            '${_gb(free)} GB free of ${_gb(total)} GB${p.diskPath == null ? '' : ' (${p.diskPath})'}',
          _ => 'not measured',
        }, key: const Key('host.probe.disk')),
        row(
          'Suggested slots',
          '${p.suggestedSlots} job${p.suggestedSlots == 1 ? '' : 's'} at once'
              '${p.slotLimit != null && p.slotLimit != p.suggestedSlots ? ' (agent config: ${p.slotLimit})' : ''}',
          key: const Key('host.probe.slots'),
        ),
        const SizedBox(height: 4),
        Text(
          p.agentInstalled
              ? 'wp-agent is installed: numbers from wp-agent --probe.'
              : 'wp-agent is not installed yet: numbers from nproc, /proc/meminfo and df. '
                    'Slots follow the default capacity rules.',
          key: const Key('host.probe.source'),
          style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
        ),
        if (p.note case final n?) Text(n, style: const TextStyle(fontSize: 12, color: AppColors.warning)),
      ],
    );
  }
}

String _gb(double v) => v >= 100 || v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(1);
