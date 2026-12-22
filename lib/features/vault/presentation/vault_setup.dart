import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/file_saver.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import 'vault_controller.dart';

const minPassphraseLength = 12;

/// The centred card the vault screens share.
class VaultCard extends StatelessWidget {
  const VaultCard({
    super.key,
    required this.icon,
    required this.title,
    required this.text,
    required this.child,
  });
  final IconData icon;
  final String title;
  final String text;
  final Widget child;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Container(
        width: 460,
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: AppColors.surface,
          border: Border.all(color: AppColors.borderStrong),
          borderRadius: BorderRadius.circular(AppRadii.xxl),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Icon(icon, size: 34, color: AppColors.accentSoft),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
            ),
            const SizedBox(height: 18),
            child,
          ],
        ),
      ),
    ),
  );
}

/// Google isn't connected: the vault Sheet can't be reached.
class GoogleConnectCard extends ConsumerStatefulWidget {
  const GoogleConnectCard({super.key});

  @override
  ConsumerState<GoogleConnectCard> createState() => _GoogleConnectCardState();
}

class _GoogleConnectCardState extends ConsumerState<GoogleConnectCard> {
  bool _busy = false;
  String? _error;

  Future<void> _connect() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final r = await ref.read(googleAuthProvider)!.connect();
    if (mounted) {
      setState(() {
        _busy = false;
        _error = r.errorOrNull?.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => VaultCard(
    icon: Icons.cloud_outlined,
    title: 'Connect Google',
    text: 'The vault is a Google Sheet that only holds ciphertext. WorkPulse asks for access to the files it creates (drive.file), nothing else.',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_error != null) ...[
          Text(_error!, style: const TextStyle(fontSize: 13, color: AppColors.dangerText)),
          const SizedBox(height: 8),
        ],
        FilledButton(
          key: const Key('vault.connectGoogle'),
          onPressed: _busy ? null : _connect,
          child: Text(_busy ? 'Waiting for the browser…' : 'Connect Google'),
        ),
      ],
    ),
  );
}

/// Passphrase + confirmation, with the shared length/match rules.
class _NewPassphraseFields extends StatelessWidget {
  const _NewPassphraseFields({
    required this.pass,
    required this.confirm,
    required this.enabled,
    this.onSubmit,
  });
  final TextEditingController pass;
  final TextEditingController confirm;
  final bool enabled;
  final VoidCallback? onSubmit;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const FieldLabel('New passphrase'),
      TextField(key: const Key('vault.newPassphrase'), controller: pass, obscureText: true, enabled: enabled),
      const SizedBox(height: 10),
      const FieldLabel('Repeat it'),
      TextField(
        key: const Key('vault.confirmPassphrase'),
        controller: confirm,
        obscureText: true,
        enabled: enabled,
        onSubmitted: (_) => onSubmit?.call(),
      ),
      const SizedBox(height: 6),
      const Text(
        'At least $minPassphraseLength characters. It is never stored or sent anywhere; without it (or the recovery key) the vault cannot be opened.',
        style: TextStyle(fontSize: 12, color: AppColors.textFaint),
      ),
    ],
  );
}

String? passphraseProblem(String pass, String confirm) {
  if (pass.length < minPassphraseLength) return 'Use at least $minPassphraseLength characters';
  if (pass != confirm) return "The passphrases don't match";
  return null;
}

/// First run: choose a passphrase, then save the recovery key.
class VaultSetupCard extends ConsumerStatefulWidget {
  const VaultSetupCard({super.key});

  @override
  ConsumerState<VaultSetupCard> createState() => _VaultSetupCardState();
}

class _VaultSetupCardState extends ConsumerState<VaultSetupCard> {
  final _pass = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _error;
  String? _recovery;

  @override
  void dispose() {
    _pass.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final problem = passphraseProblem(_pass.text, _confirm.text);
    if (problem != null) return setState(() => _error = problem);
    setState(() {
      _busy = true;
      _error = null;
    });
    final r = await ref.read(vaultSessionProvider.notifier).create(_pass.text);
    if (!mounted) return;
    // Another device synced its vault meanwhile: unlock that one instead.
    if (r.errorOrNull is ConflictFailure) {
      ref.invalidate(vaultExistsProvider);
      return;
    }
    setState(() {
      _busy = false;
      _error = r.errorOrNull?.message;
      _recovery = r.valueOrNull;
    });
  }

  @override
  Widget build(BuildContext context) {
    final recovery = _recovery;
    if (recovery != null) {
      return VaultCard(
        icon: Icons.key_outlined,
        title: 'Save your recovery key',
        text: 'It opens the vault if you forget the passphrase. WorkPulse cannot recover it for you.',
        child: RecoveryKeyStep(
          recoveryKey: recovery,
          doneLabel: 'Open the vault',
          onDone: () {
            ref.read(vaultSessionProvider.notifier).finishSetup();
            ref.invalidate(vaultExistsProvider);
          },
        ),
      );
    }
    final github = ref.watch(githubSyncRepoProvider) != null;
    final google = ref.watch(googleConnectedProvider).value == true;
    final where = [if (github) 'GitHub', if (google) 'Google'].join(' and ');
    return VaultCard(
      icon: Icons.lock_outline,
      title: 'Set up the vault',
      text:
          'Choose a master passphrase. Secrets are encrypted on this device before they reach '
          '${where.isEmpty ? 'the cloud' : where}.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (github) ...[const _OtherDeviceNote(), const SizedBox(height: 16)],
          _NewPassphraseFields(pass: _pass, confirm: _confirm, enabled: !_busy, onSubmit: _create),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(fontSize: 13, color: AppColors.dangerText)),
          ],
          const SizedBox(height: 14),
          FilledButton(
            key: const Key('vault.create'),
            onPressed: _busy ? null : _create,
            child: Text(_busy ? 'Deriving the key…' : 'Create vault'),
          ),
        ],
      ),
    );
  }
}

/// On a new device: the vault may be on its way from another one.
class _OtherDeviceNote extends ConsumerWidget {
  const _OtherDeviceNote();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final login = ref.watch(accountProvider).value?.login ?? 'you';
    final checking = ref.watch(vaultExistsProvider).isLoading;
    return Container(
      key: const Key('vault.otherDevice'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.background,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Already use WorkPulse on another device?',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textStrong),
          ),
          const SizedBox(height: 4),
          Text(
            'No vault in $login/workpulse-sync yet. Update WorkPulse there and open it: its vault '
            'shows up here by itself, then unlock it with the same passphrase. A vault created here '
            'would be a separate one.',
            style: const TextStyle(fontSize: 12.5, height: 1.45, color: AppColors.textMuted),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const Key('vault.checkAgain'),
              onPressed: checking ? null : () => ref.invalidate(vaultExistsProvider),
              icon: checking
                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.refresh, size: 16),
              label: Text(checking ? 'Checking…' : 'Check again'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Shows the recovery key; [onDone] unlocks only after it was saved to a file.
class RecoveryKeyStep extends ConsumerStatefulWidget {
  const RecoveryKeyStep({
    super.key,
    required this.recoveryKey,
    required this.onDone,
    this.doneLabel = 'Done',
  });
  final String recoveryKey;
  final VoidCallback onDone;
  final String doneLabel;

  @override
  ConsumerState<RecoveryKeyStep> createState() => _RecoveryKeyStepState();
}

class _RecoveryKeyStepState extends ConsumerState<RecoveryKeyStep> {
  bool _saved = false;

  Future<void> _save() async {
    final ok = await ref
        .read(fileSaverProvider)
        .saveText('workpulse-recovery-key.txt', recoveryKeyFile(widget.recoveryKey));
    if (mounted && ok) setState(() => _saved = true);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.background,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(AppRadii.md),
        ),
        child: SelectableText(
          widget.recoveryKey,
          key: const Key('vault.recoveryKey'),
          style: AppText.mono.copyWith(fontSize: 13),
        ),
      ),
      const SizedBox(height: 12),
      OutlinedButton.icon(
        key: const Key('vault.saveRecovery'),
        onPressed: _save,
        icon: Icon(_saved ? Icons.check : Icons.download_outlined, size: 16),
        label: Text(_saved ? 'Saved' : 'Save recovery key…'),
      ),
      const SizedBox(height: 8),
      FilledButton(
        key: const Key('vault.recoveryDone'),
        onPressed: _saved ? widget.onDone : null,
        child: Text(_saved ? widget.doneLabel : 'Save the key to continue'),
      ),
    ],
  );
}

/// Settings → Change passphrase: re-encrypts every row, then a new recovery key.
class ChangePassphraseDialog extends ConsumerStatefulWidget {
  const ChangePassphraseDialog({super.key, this.reset = false});

  /// Opened after a recovery-key unlock: "Set a new passphrase".
  final bool reset;

  @override
  ConsumerState<ChangePassphraseDialog> createState() => _ChangePassphraseDialogState();
}

class _ChangePassphraseDialogState extends ConsumerState<ChangePassphraseDialog> {
  final _pass = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _error;
  String? _recovery;

  @override
  void dispose() {
    _pass.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _change() async {
    final problem = passphraseProblem(_pass.text, _confirm.text);
    if (problem != null) return setState(() => _error = problem);
    setState(() {
      _busy = true;
      _error = null;
    });
    final r = await ref.read(vaultSessionProvider.notifier).changePassphrase(_pass.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = r.errorOrNull?.message;
      _recovery = r.valueOrNull;
    });
  }

  @override
  Widget build(BuildContext context) {
    final recovery = _recovery;
    return AppDialog(
      title: recovery != null
          ? 'Save your new recovery key'
          : widget.reset
          ? 'Set a new passphrase'
          : 'Change passphrase',
      width: 480,
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: recovery != null
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Every row was re-encrypted. Your old recovery key no longer works.',
                    style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: 12),
                  RecoveryKeyStep(recoveryKey: recovery, onDone: () => Navigator.pop(context)),
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.reset) ...[
                    const Text(
                      'Choose a new master passphrase. Every row is re-encrypted with it and you get a new recovery key.',
                      style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                    ),
                    const SizedBox(height: 14),
                  ],
                  _NewPassphraseFields(pass: _pass, confirm: _confirm, enabled: !_busy, onSubmit: _change),
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Text(_error!, style: const TextStyle(fontSize: 13, color: AppColors.dangerText)),
                  ],
                ],
              ),
      ),
      footer: recovery != null
          ? const SizedBox.shrink()
          : Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _busy ? null : () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  key: const Key('vault.change'),
                  onPressed: _busy ? null : _change,
                  child: Text(_busy ? 'Re-encrypting…' : 'Change and re-encrypt'),
                ),
              ],
            ),
    );
  }
}
