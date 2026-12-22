import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../servers/presentation/add_server_dialog.dart';

/// What "Bind a server profile" chose: the server and, per variable, the
/// field that supplies it.
typedef ServerBindingChoice = ({String serverId, Map<String, ServerSecretField> fields});

/// Picks a server profile (Servers) and which of its fields fills each of
/// [names]. Fields are guessed from the names (`DEPLOY_HOST` → host,
/// `DEPLOY_SSH_KEY` → SSH key); names with no field are left as they are.
Future<ServerBindingChoice?> showBindServerDialog(
  BuildContext context, {
  required String projectId,
  required VaultEnv environment,
  required List<String> names,
}) => showDialog<ServerBindingChoice>(
  context: context,
  builder: (_) => BindServerDialog(projectId: projectId, environment: environment, names: names),
);

class BindServerDialog extends ConsumerStatefulWidget {
  const BindServerDialog({
    super.key,
    required this.projectId,
    required this.environment,
    required this.names,
  });

  final String projectId;
  final VaultEnv environment;
  final List<String> names;

  @override
  ConsumerState<BindServerDialog> createState() => _BindServerDialogState();
}

class _BindServerDialogState extends ConsumerState<BindServerDialog> {
  String? _serverId;
  late final Map<String, ServerSecretField?> _fields = {
    for (final n in widget.names) n: ServerSecretField.guess(n),
  };

  /// The project's servers for this environment first, then its others, then the rest.
  List<ServerProfile> _ordered(List<ServerProfile> all) {
    int rank(ServerProfile s) =>
        (s.projectId == widget.projectId ? 0 : 2) + (s.env == widget.environment ? 0 : 1);
    return [...all]..sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : a.name.compareTo(b.name);
    });
  }

  /// Adds a server profile (host, user, port, key: the key goes to the
  /// vault) and picks it.
  Future<void> _addServer() async {
    final saved = await showDialog<ServerProfile>(
      context: context,
      builder: (_) => AddServerDialog(projectId: widget.projectId),
    );
    if (saved != null && mounted) setState(() => _serverId = saved.id);
  }

  @override
  Widget build(BuildContext context) {
    final servers = _ordered(ref.watch(serversProvider).value ?? const <ServerProfile>[]);
    final server = servers.where((s) => s.id == _serverId).firstOrNull ?? servers.firstOrNull;
    final chosen = {for (final MapEntry(:key, :value) in _fields.entries) key: ?value};
    final needsKey = chosen.values.contains(ServerSecretField.key);
    final problem = switch (server) {
      null => 'No server profiles yet: add one',
      _ when chosen.isEmpty => 'Pick a field for at least one variable',
      final s when needsKey && s.authKind != SshAuthKind.key =>
        '${s.name} signs in with a password, so it has no SSH key to bind',
      _ => null,
    };

    return AppDialog(
      key: const Key('bindServer.dialog'),
      title: 'Bind a server profile',
      subtitle: Text(
        'Deploys to ${widget.environment.name} read these variables from the server profile, so '
        'editing the server in Servers updates them. The SSH key stays in the vault.',
        style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
      ),
      width: 560,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Server profile', style: TextStyle(fontSize: 13, color: AppColors.textMuted)),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: DropdownButton<String>(
                  key: const Key('bindServer.server'),
                  isExpanded: true,
                  value: server?.id,
                  hint: const Text('No server profiles'),
                  items: [
                    for (final s in servers)
                      DropdownMenuItem(
                        value: s.id,
                        child: Text(
                          '${s.name} · ${s.user}@${s.host}${s.port == 22 ? '' : ':${s.port}'} · ${s.env.name}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (v) => setState(() => _serverId = v),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                key: const Key('bindServer.addServer'),
                onPressed: _addServer,
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add server'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Text('Variables', style: TextStyle(fontSize: 13, color: AppColors.textMuted)),
          for (final name in widget.names)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      name,
                      style: AppText.mono.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                  SizedBox(
                    width: 200,
                    child: DropdownButton<ServerSecretField?>(
                      key: Key('bindServer.field.$name'),
                      isExpanded: true,
                      value: _fields[name],
                      items: [
                        const DropdownMenuItem(value: null, child: Text('Leave as is')),
                        for (final f in ServerSecretField.values)
                          DropdownMenuItem(value: f, child: Text(f.label)),
                      ],
                      onChanged: (f) => setState(() => _fields[name] = f),
                    ),
                  ),
                ],
              ),
            ),
          if (problem != null) ...[
            const SizedBox(height: 12),
            Text(
              problem,
              key: const Key('bindServer.problem'),
              style: const TextStyle(fontSize: 13, color: AppColors.dangerText),
            ),
          ],
        ],
      ),
      footer: Row(
        children: [
          const Spacer(),
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          const SizedBox(width: 8),
          FilledButton(
            key: const Key('bindServer.save'),
            onPressed: problem != null || server == null
                ? null
                : () => Navigator.of(context).pop((serverId: server.id, fields: chosen)),
            child: Text('Bind ${chosen.length} variable${chosen.length == 1 ? '' : 's'}'),
          ),
        ],
      ),
    );
  }
}
