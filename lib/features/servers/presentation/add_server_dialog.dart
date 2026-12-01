import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../vault/presentation/vault_controller.dart';
import '../../vault/presentation/vault_page.dart' show VaultUnlockCard;
import '../../vault/presentation/vault_ui.dart';

/// Add a server (Settings → Servers, or "+ Add server" in Terminal). The key
/// or password is encrypted into the vault; SQLite keeps only a reference.
/// Pops with the saved [ServerProfile].
class AddServerDialog extends ConsumerStatefulWidget {
  const AddServerDialog({super.key, required this.projectId});
  final String projectId;

  @override
  ConsumerState<AddServerDialog> createState() => _AddServerDialogState();
}

class _AddServerDialogState extends ConsumerState<AddServerDialog> {
  final _name = TextEditingController();
  final _host = TextEditingController();
  final _port = TextEditingController(text: '22');
  final _user = TextEditingController(text: 'deploy');
  final _keyPass = TextEditingController();
  final _password = TextEditingController();
  VaultEnv _env = VaultEnv.prod;
  SshAuthKind _auth = SshAuthKind.key;
  List<LocalSshKey> _keys = const [];
  LocalSshKey? _key;
  HostKey? _tested;
  String? _testError;
  bool _testing = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    for (final c in [_name, _host, _port, _user, _password]) {
      c.addListener(() => setState(() {}));
    }
    for (final c in [_host, _port]) {
      c.addListener(() => _tested = null);
    }
    ref.read(serverRepoProvider).listLocalKeys().then((keys) {
      if (mounted) setState(() => (_keys = keys, _key = keys.firstOrNull));
    });
  }

  @override
  void dispose() {
    for (final c in [_name, _host, _port, _user, _keyPass, _password]) {
      c.dispose();
    }
    super.dispose();
  }

  int? get _portNumber {
    final p = int.tryParse(_port.text.trim());
    return p != null && p > 0 && p < 65536 ? p : null;
  }

  bool get _formOk =>
      _name.text.trim().isNotEmpty &&
      _host.text.trim().isNotEmpty &&
      _portNumber != null &&
      _user.text.trim().isNotEmpty &&
      (_auth == SshAuthKind.key ? _key != null : _password.text.isNotEmpty);

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _testError = null;
      _tested = null;
    });
    final r = await ref.read(sshConnectorProvider).probe(_host.text.trim(), _portNumber ?? 22);
    if (!mounted) return;
    setState(() {
      _testing = false;
      switch (r) {
        case Ok(:final value):
          _tested = value;
        case Err(:final error):
          _testError = error.message;
      }
    });
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    setState(() {
      _saving = true;
      _error = null;
    });
    // The key is read (and decrypted with its passphrase) once, here; from
    // then on only the vault holds it.
    final String secret;
    if (_auth == SshAuthKind.key) {
      final read = await ref
          .read(serverRepoProvider)
          .readPrivateKey(_key!.path, passphrase: _key!.hasPassphrase ? _keyPass.text : null);
      if (!mounted) return;
      if (read case Err(:final error)) {
        setState(() {
          _saving = false;
          _error = error.message;
        });
        return;
      }
      secret = read.valueOrNull!;
    } else {
      secret = _password.text;
    }
    final stored = await ref
        .read(vaultRepoProvider)
        .add(
          widget.projectId,
          NewSecret(
            env: _env,
            label: _auth == SshAuthKind.key ? '$name SSH key' : '$name password',
            kind: _auth == SshAuthKind.key ? SecretKind.sshKey : SecretKind.password,
            secret: secret,
            username: _user.text.trim(),
            hint: _auth == SshAuthKind.key ? '${_key!.type.toLowerCase()} · ${_key!.fingerprint}' : null,
          ),
        );
    if (!mounted) return;
    if (stored case Err(:final error)) {
      setState(() {
        _saving = false;
        _error = error.message;
      });
      return;
    }
    ref.invalidate(vaultEntriesProvider(widget.projectId));
    final saved = await ref
        .read(serverRepoProvider)
        .save(
          ServerProfile(
            id: '${widget.projectId}-${name.toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '-')}',
            projectId: widget.projectId,
            name: name,
            env: _env,
            host: _host.text.trim(),
            port: _portNumber!,
            user: _user.text.trim(),
            authKind: _auth,
            vaultRef: stored.valueOrNull!.id,
            hostKeyFingerprint: _tested?.fingerprint,
          ),
        );
    if (!mounted) return;
    switch (saved) {
      case Ok(:final value):
        Navigator.of(context).pop(value);
      case Err(:final error):
        setState(() {
          _saving = false;
          _error = error.message;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final unlocked = ref.watch(vaultSessionProvider).unlocked;
    final name = _name.text.trim().isEmpty ? 'this server' : _name.text.trim();
    Widget field(String label, Widget child, {Key? key}) => Column(
      key: key,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [FieldLabel(label), child],
    );

    return AppDialog(
      title: 'Add server',
      subtitle: Text(widget.projectId, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: field('Name', TextField(key: const Key('server.name'), controller: _name)),
              ),
              const SizedBox(width: 16),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const FieldLabel('Environment'),
                  EnvSegmented(value: _env, onChanged: (v) => setState(() => _env = v)),
                ],
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 3,
                child: field('Host', TextField(key: const Key('server.host'), controller: _host)),
              ),
              const SizedBox(width: 12),
              SizedBox(
                width: 80,
                child: field('Port', TextField(key: const Key('server.port'), controller: _port)),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: field('User', TextField(key: const Key('server.user'), controller: _user)),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const FieldLabel('Sign in with'),
          Align(
            alignment: Alignment.centerLeft,
            child: Segmented<SshAuthKind>(
              semanticLabel: 'Authentication',
              options: const {SshAuthKind.key: 'SSH key', SshAuthKind.password: 'Password'},
              value: _auth,
              onChanged: (v) => setState(() => _auth = v),
            ),
          ),
          const SizedBox(height: 14),
          if (_auth == SshAuthKind.key) ...[
            const FieldLabel('Keys found in ~/.ssh'),
            for (final k in _keys)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Semantics(
                  inMutuallyExclusiveGroup: true,
                  checked: k == _key,
                  button: true,
                  child: InkWell(
                    key: Key('server.key.${k.path}'),
                    borderRadius: BorderRadius.circular(AppRadii.md),
                    onTap: () => setState(() => _key = k),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: k == _key ? AppColors.accentBg : AppColors.input,
                        borderRadius: BorderRadius.circular(AppRadii.md),
                        border: Border.all(color: k == _key ? AppColors.accent : AppColors.borderInput),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            k == _key ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                            size: 16,
                            color: k == _key ? AppColors.accent : AppColors.textFaint,
                          ),
                          const SizedBox(width: 10),
                          Text(
                            k.path.split('/').last,
                            style: AppText.mono.copyWith(fontSize: 13, color: AppColors.text),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              '${k.type.toLowerCase()} · ${k.fingerprint} · ${k.hasPassphrase ? 'has passphrase' : 'no passphrase'}',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            const Row(
              children: [
                Text('Key not listed? ', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                Tooltip(
                  message: 'The file picker arrives with the SSH adapter (task 12)',
                  child: TextButton(
                    onPressed: null,
                    child: Text('Browse for a file', style: TextStyle(fontSize: 12)),
                  ),
                ),
              ],
            ),
            if (_key?.hasPassphrase ?? false) ...[
              const SizedBox(height: 6),
              field(
                'Key passphrase',
                TextField(key: const Key('server.keyPassphrase'), controller: _keyPass, obscureText: true),
              ),
            ],
          ] else
            field(
              'Password',
              TextField(key: const Key('server.password'), controller: _password, obscureText: true),
            ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _tested != null ? AppColors.successBg : AppColors.input,
              borderRadius: BorderRadius.circular(AppRadii.md),
              border: Border.all(
                color: _tested != null
                    ? AppColors.successBorder
                    : _testError != null
                    ? AppColors.dangerBorder
                    : AppColors.borderInput,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  _tested != null
                      ? Icons.check_circle_outline
                      : (_testError != null ? Icons.error_outline : Icons.lan_outlined),
                  size: 18,
                  color: _tested != null
                      ? AppColors.success
                      : (_testError != null ? AppColors.dangerText : AppColors.textMuted),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _tested != null
                        ? 'Connection test passed · Host key ${_tested!.type.replaceFirst('ssh-', '').toUpperCase()} ${_tested!.fingerprint} will be pinned'
                        : _testError ?? 'Test the connection to see and pin the server host key.',
                    style: TextStyle(
                      fontSize: 13,
                      color: _tested != null
                          ? AppColors.successText
                          : (_testError != null ? AppColors.dangerText : AppColors.textSecondary),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                OutlinedButton(
                  key: const Key('server.test'),
                  onPressed: _formOk && !_testing ? _test : null,
                  child: Text(_testing ? 'Testing…' : (_tested != null ? 'Test again' : 'Test connection')),
                ),
              ],
            ),
          ),
          if (!unlocked) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.input,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(color: AppColors.borderInput),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Unlock the vault to save this server. Its key or password is stored there.',
                    style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                  ),
                  SizedBox(height: 10),
                  VaultUnlockCard(compact: true),
                ],
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: const TextStyle(fontSize: 13, color: AppColors.dangerText)),
          ],
        ],
      ),
      footer: Row(
        children: [
          Expanded(
            child: Text(
              _auth == SshAuthKind.key
                  ? 'A copy of the key is encrypted into the vault as "$name SSH key" (${_env.name}), so Android can use it too.'
                  : 'The password is encrypted into the vault as "$name password" (${_env.name}).',
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ),
          const SizedBox(width: 12),
          OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          const SizedBox(width: 10),
          Tooltip(
            message: _tested == null ? 'Test the connection first' : '',
            child: FilledButton(
              key: const Key('server.save'),
              onPressed: _formOk && _tested != null && unlocked && !_saving ? _save : null,
              child: Text(_saving ? 'Saving…' : 'Save server'),
            ),
          ),
        ],
      ),
    );
  }
}
