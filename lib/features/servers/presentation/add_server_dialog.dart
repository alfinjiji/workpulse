import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../../core/file_saver.dart';
import '../../vault/presentation/vault_controller.dart';
import '../../vault/presentation/vault_page.dart' show VaultUnlockCard;
import '../../vault/presentation/vault_ui.dart';

/// Add a server (Settings → Servers, or "+ Add server" in Terminal), or edit
/// [existing]. The key or password is encrypted into the vault; SQLite keeps
/// only a reference. Pops with the saved [ServerProfile].
class AddServerDialog extends ConsumerStatefulWidget {
  const AddServerDialog({super.key, required this.projectId, this.existing});

  /// The project a new server goes to unless another is picked.
  final String projectId;
  final ServerProfile? existing;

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
  final _startup = TextEditingController();
  final _pem = TextEditingController();

  /// Key source on a phone (no ~/.ssh): pasted or picked, or one already in the vault.
  bool _pasting = false;
  VaultEntry? _vaultKey;
  late String _projectId = widget.existing?.projectId ?? widget.projectId;
  VaultEnv _env = VaultEnv.prod;
  SshAuthKind _auth = SshAuthKind.key;
  List<LocalSshKey> _keys = const [];
  LocalSshKey? _key;

  /// Editing and still using the key or password already in the vault.
  bool _keepStored = false;
  HostKey? _tested;
  String? _testError;
  bool _testing = false;
  bool _saving = false;
  String? _error;

  ServerProfile? get _existing => widget.existing;
  bool get _editing => _existing != null;

  @override
  void initState() {
    super.initState();
    final e = _existing;
    if (e != null) {
      _name.text = e.name;
      _host.text = e.host;
      _port.text = '${e.port}';
      _user.text = e.user;
      _startup.text = e.startupCommand ?? '';
      _env = e.env;
      _auth = e.authKind;
      _keepStored = true;
    }
    for (final c in [_name, _host, _port, _user, _password, _keyPass, _pem]) {
      c.addListener(() => setState(() {}));
    }
    // Test connection logs in, so anything it used must be tested again.
    for (final c in [_host, _port, _user, _password, _keyPass, _pem]) {
      c.addListener(() => _tested = null);
    }
    ref.read(serverRepoProvider).listLocalKeys().then((keys) {
      if (mounted) setState(() => (_keys = keys, _key = _keepStored ? null : keys.firstOrNull));
    });
  }

  @override
  void dispose() {
    for (final c in [_name, _host, _port, _user, _keyPass, _password, _startup, _pem]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Whether the connection details differ from the saved server (a new
  /// server always does), so Save needs a passing test first.
  bool get _needsTest {
    final e = _existing;
    if (e == null || !_keepStored || _auth != e.authKind) return true;
    return _host.text.trim() != e.host || _portNumber != e.port || _user.text.trim() != e.user;
  }

  void _pickKey(LocalSshKey? k) => setState(() {
    _key = k;
    _keepStored = k == null;
    _pasting = false;
    _vaultKey = null;
    _tested = null;
  });

  void _pickPaste() => setState(() {
    _key = null;
    _keepStored = false;
    _pasting = true;
    _vaultKey = null;
    _tested = null;
  });

  void _pickVaultKey(VaultEntry e) => setState(() {
    _key = null;
    _keepStored = false;
    _pasting = false;
    _vaultKey = e;
    _tested = null;
  });

  Future<void> _openKeyFile() async {
    final text = await ref.read(fileSaverProvider).openText();
    if (text == null || !mounted) return;
    _pem.text = text;
    _pickPaste();
  }

  bool get _hasNewKey =>
      _key != null || _vaultKey != null || (_pasting && _pem.text.contains('PRIVATE KEY-----'));

  int? get _portNumber {
    final p = int.tryParse(_port.text.trim());
    return p != null && p > 0 && p < 65536 ? p : null;
  }

  bool get _formOk =>
      _name.text.trim().isNotEmpty &&
      _host.text.trim().isNotEmpty &&
      _portNumber != null &&
      _user.text.trim().isNotEmpty &&
      (_usingStored || (_auth == SshAuthKind.key ? _hasNewKey : _password.text.isNotEmpty));

  /// Editing with the same sign-in kind and no new key or password given.
  bool get _usingStored =>
      _editing &&
      _auth == _existing!.authKind &&
      (_auth == SshAuthKind.key ? _keepStored : _password.text.isEmpty);

  /// The key (PEM) or password the form points at: a new one, or the one
  /// already in the vault when editing.
  Future<AppResult<String>> _secret() async {
    if (_usingStored) {
      final vault = ref.read(vaultRepoProvider);
      if (!vault.isUnlocked) {
        return const Err(VaultFailure('Unlock the vault first: the stored key is in there'));
      }
      final listed = await vault.list(_existing!.projectId);
      if (listed case Err(:final error)) return Err(error);
      final r = await vault.reveal(_existing!.vaultRef);
      if (r is Err) {
        return const Err(NotFoundFailure('The stored key is no longer in the vault: pick the key again'));
      }
      return r;
    }
    if (_auth == SshAuthKind.password) return Ok(_password.text);
    if (_vaultKey case final e?) {
      if (!ref.read(vaultRepoProvider).isUnlocked) return const Err(VaultFailure('Unlock the vault first'));
      return ref.read(vaultRepoProvider).reveal(e.id);
    }
    if (_pasting) {
      return ref
          .read(serverRepoProvider)
          .openPrivateKey(_pem.text, passphrase: _keyPass.text.isEmpty ? null : _keyPass.text);
    }
    // The key is read (and decrypted with its passphrase) here; from then on
    // only the vault holds it.
    return ref
        .read(serverRepoProvider)
        .readPrivateKey(_key!.path, passphrase: _key!.hasPassphrase ? _keyPass.text : null);
  }

  ServerProfile _profile({required String id, required String vaultRef, String? fingerprint}) =>
      ServerProfile(
        id: id,
        projectId: _projectId,
        name: _name.text.trim(),
        env: _env,
        host: _host.text.trim(),
        port: _portNumber ?? 22,
        user: _user.text.trim(),
        authKind: _auth,
        vaultRef: vaultRef,
        hostKeyFingerprint: fingerprint,
        startupCommand: _startup.text.trim().isEmpty ? null : _startup.text.trim(),
      );

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _testError = null;
      _tested = null;
    });
    final secret = await _secret();
    if (!mounted) return;
    final AppResult<HostKey> r = switch (secret) {
      // Unpinned on purpose: the test is what pins (or re-pins) the key.
      Ok(:final value) =>
        await ref.read(sshConnectorProvider).test(_profile(id: _existing?.id ?? 'test', vaultRef: ''), value),
      Err(:final error) => Err(error),
    };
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

  String _newId() {
    final base = '$_projectId-${_name.text.trim().toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '-')}';
    final taken = {for (final s in ref.read(serversProvider).value ?? const <ServerProfile>[]) s.id};
    var id = base;
    for (var n = 2; taken.contains(id); n++) {
      id = '$base-$n';
    }
    return id;
  }

  void _fail(AppFailure f) => setState(() {
    _saving = false;
    _error = f.message;
  });

  Future<void> _save() async {
    final name = _name.text.trim();
    final old = _existing;
    setState(() {
      _saving = true;
      _error = null;
    });
    final vault = ref.read(vaultRepoProvider);
    // The vault entry is bound to its project, env and label, so changing
    // any of them (or the secret) stores a fresh entry.
    final label = _auth == SshAuthKind.key ? '$name SSH key' : '$name password';
    final reuse =
        old != null && _usingStored && old.projectId == _projectId && old.env == _env && old.name == name;
    var vaultRef = old?.vaultRef ?? '';
    final chosen = _auth == SshAuthKind.key && !_usingStored ? _vaultKey : null;
    if (chosen != null) {
      vaultRef = chosen.id; // the key already in the vault; no second copy
    } else if (!reuse) {
      final secret = await _secret();
      if (!mounted) return;
      if (secret case Err(:final error)) return _fail(error);
      final stored = await vault.add(
        _projectId,
        NewSecret(
          env: _env,
          label: label,
          kind: _auth == SshAuthKind.key ? SecretKind.sshKey : SecretKind.password,
          secret: secret.valueOrNull!,
          username: _user.text.trim(),
          hint: _key == null ? null : '${_key!.type.toLowerCase()} · ${_key!.fingerprint}',
        ),
      );
      if (!mounted) return;
      if (stored case Err(:final error)) return _fail(error);
      vaultRef = stored.valueOrNull!.id;
      ref.invalidate(vaultEntriesProvider(_projectId));
    }
    final saved = await ref
        .read(serverRepoProvider)
        .save(
          _profile(
            id: old?.id ?? _newId(),
            vaultRef: vaultRef,
            fingerprint: _tested?.fingerprint ?? old?.hostKeyFingerprint,
          ),
        );
    if (!mounted) return;
    if (saved case Err(:final error)) return _fail(error);
    final shared = (ref.read(serversProvider).value ?? const <ServerProfile>[]).any(
      (s) => s.id != old?.id && s.vaultRef == old?.vaultRef,
    );
    if (old != null && vaultRef != old.vaultRef && !shared) {
      // The old entry is replaced; a failure here only leaves a stray row.
      await vault.delete(old.vaultRef);
      ref.invalidate(vaultEntriesProvider(old.projectId));
      if (!mounted) return;
    }
    Navigator.of(context).pop(saved.valueOrNull);
  }

  @override
  Widget build(BuildContext context) {
    final unlocked = ref.watch(vaultSessionProvider).unlocked;
    final vaultKeys = [
      for (final e in ref.watch(vaultEntriesProvider(_projectId)).value ?? const <VaultEntry>[])
        if (e.kind == SecretKind.sshKey && e.id != _existing?.vaultRef) e,
    ];
    final name = _name.text.trim().isEmpty ? 'this server' : _name.text.trim();
    Widget field(String label, Widget child, {Key? key}) => Column(
      key: key,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [FieldLabel(label), child],
    );

    final projects = ref.watch(projectsProvider).value ?? const <Project>[];
    final projectIds = {_projectId, for (final p in projects) p.id};
    String projectName(String id) => projects.where((p) => p.id == id).firstOrNull?.name ?? id;
    final pinned = _existing?.hostKeyFingerprint;

    return AppDialog(
      title: _editing ? 'Edit server' : 'Add server',
      subtitle: _editing
          ? Text(_existing!.name, style: const TextStyle(fontSize: 12, color: AppColors.textMuted))
          : null,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          field(
            'Project',
            DropdownButtonFormField<String>(
              key: const Key('server.project'),
              initialValue: _projectId,
              dropdownColor: AppColors.surface,
              style: const TextStyle(fontSize: 14, color: AppColors.text),
              items: [for (final id in projectIds) DropdownMenuItem(value: id, child: Text(projectName(id)))],
              onChanged: (v) => setState(() => _projectId = v ?? _projectId),
            ),
          ),
          const SizedBox(height: 16),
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
              onChanged: (v) => setState(() {
                _auth = v;
                _tested = null;
              }),
            ),
          ),
          const SizedBox(height: 14),
          if (_auth == SshAuthKind.key) ...[
            if (_keys.isNotEmpty) const FieldLabel('Keys found in ~/.ssh'),
            if (_editing && _existing!.authKind == SshAuthKind.key)
              _KeyOption(
                key: const Key('server.key.stored'),
                selected: _keepStored,
                title: 'Keep the stored key',
                detail: 'the key already in the vault for this server',
                onTap: () => _pickKey(null),
              ),
            for (final k in _keys)
              _KeyOption(
                key: Key('server.key.${k.path}'),
                selected: k == _key,
                title: k.path.split('/').last,
                detail:
                    '${k.type.toLowerCase()} · ${k.fingerprint} · ${k.hasPassphrase ? 'has passphrase' : 'no passphrase'}',
                onTap: () => _pickKey(k),
              ),
            for (final e in vaultKeys)
              _KeyOption(
                key: Key('server.vaultKey.${e.id}'),
                selected: _vaultKey?.id == e.id,
                title: e.label,
                detail: 'in the vault · ${envLabel(e.env)}${e.hint == null ? '' : ' · ${e.hint}'}',
                onTap: () => _pickVaultKey(e),
              ),
            _KeyOption(
              key: const Key('server.key.paste'),
              selected: _pasting,
              title: 'Paste a key',
              detail: 'the whole private key file, or open one',
              onTap: _pickPaste,
            ),
            if (_pasting) ...[
              TextField(
                key: const Key('server.pem'),
                controller: _pem,
                minLines: 4,
                maxLines: 8,
                autocorrect: false,
                enableSuggestions: false,
                style: AppText.mono.copyWith(fontSize: 12, color: AppColors.text),
                decoration: const InputDecoration(
                  hintText: '-----BEGIN OPENSSH PRIVATE KEY-----\n…\n-----END OPENSSH PRIVATE KEY-----',
                ),
              ),
              const SizedBox(height: 6),
              field(
                'Key passphrase (if it has one)',
                TextField(key: const Key('server.pastedPassphrase'), controller: _keyPass, obscureText: true),
              ),
            ],
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('server.key.file'),
                onPressed: _openKeyFile,
                icon: const Icon(Icons.file_open_outlined, size: 16),
                label: const Text('Open a key file', style: TextStyle(fontSize: 12)),
              ),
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
              TextField(
                key: const Key('server.password'),
                controller: _password,
                obscureText: true,
                decoration: InputDecoration(
                  hintText: _editing && _existing!.authKind == SshAuthKind.password
                      ? 'Leave empty to keep the stored password'
                      : null,
                ),
              ),
            ),
          const SizedBox(height: 16),
          field(
            'Run on connect (optional)',
            TextField(
              key: const Key('server.startup'),
              controller: _startup,
              style: AppText.mono.copyWith(fontSize: 13, color: AppColors.text),
              decoration: const InputDecoration(hintText: 'cd /srv/project/current && exec bash'),
            ),
          ),
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text(
              'Runs instead of the login shell, like  ssh -t host "<command>". End it with  exec bash  to '
              'keep a shell open.',
              style: TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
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
                        ? 'Connection test passed: signed in as ${_user.text.trim()} · Host key '
                              '${_tested!.type.replaceFirst('ssh-', '').toUpperCase()} ${_tested!.fingerprint} '
                              '${_tested!.fingerprint == pinned ? 'matches the pinned key' : (pinned == null ? 'will be pinned' : 'will replace the pinned $pinned')}'
                        : _testError ??
                              (_needsTest
                                  ? 'Test the connection: it signs in with this key and pins the server host key.'
                                  : 'Connection details unchanged; the pinned host key stays.'),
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
            message: _needsTest && _tested == null ? 'Test the connection first' : '',
            child: FilledButton(
              key: const Key('server.save'),
              onPressed: _formOk && (!_needsTest || _tested != null) && unlocked && !_saving ? _save : null,
              child: Text(_saving ? 'Saving…' : (_editing ? 'Save changes' : 'Save server')),
            ),
          ),
        ],
      ),
    );
  }
}

class _KeyOption extends StatelessWidget {
  const _KeyOption({
    super.key,
    required this.selected,
    required this.title,
    required this.detail,
    required this.onTap,
  });
  final bool selected;
  final String title;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.md),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: selected ? AppColors.accentBg : AppColors.input,
            borderRadius: BorderRadius.circular(AppRadii.md),
            border: Border.all(color: selected ? AppColors.accent : AppColors.borderInput),
          ),
          child: Row(
            children: [
              Icon(
                selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                size: 16,
                color: selected ? AppColors.accent : AppColors.textFaint,
              ),
              const SizedBox(width: 10),
              Text(title, style: AppText.mono.copyWith(fontSize: 13, color: AppColors.text)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  detail,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
