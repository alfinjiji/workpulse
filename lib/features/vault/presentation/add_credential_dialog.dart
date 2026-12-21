import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/layout/phone_scope.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import 'vault_ui.dart';

/// "+ Add credential" (pops with the new [VaultEntry]), or, given [entry]
/// and its decrypted [secret], "Edit credential" (pops with the updated
/// entry). An edit keeps the entry's id, so deploy-secret bindings and
/// server profiles that point at it keep working; its project stays fixed.
class AddCredentialDialog extends ConsumerStatefulWidget {
  const AddCredentialDialog({super.key, required this.initialProject}) : entry = null, secret = null;

  const AddCredentialDialog.edit({super.key, required VaultEntry this.entry, required String this.secret})
    : initialProject = '';

  final String initialProject;
  final VaultEntry? entry;
  final String? secret;

  @override
  ConsumerState<AddCredentialDialog> createState() => _AddCredentialDialogState();
}

class _AddCredentialDialogState extends ConsumerState<AddCredentialDialog> {
  late final VaultEntry? _editing = widget.entry;
  late String _project = _editing?.projectId ?? widget.initialProject;
  late VaultEnv _env = _editing?.env ?? VaultEnv.dev;
  late SecretKind _kind = _editing?.kind ?? SecretKind.password;
  late final _label = TextEditingController(text: _editing?.label);
  late final _user = TextEditingController(text: _editing?.username);
  late final _secret = TextEditingController(text: widget.secret);
  late final _notes = TextEditingController(text: _editing?.notes);
  bool _show = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    for (final c in [_label, _secret]) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final c in [_label, _user, _secret, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  String get _secretLabel => switch (_kind) {
    SecretKind.password => 'Password',
    SecretKind.apiKey => 'API key',
    SecretKind.sshKey => 'Private key',
    SecretKind.url => 'URL',
    SecretKind.note => 'Note',
  };

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    String? opt(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
    final editing = _editing;
    final secret = NewSecret(
      env: _env,
      label: _label.text.trim(),
      kind: _kind,
      secret: _secret.text,
      username: opt(_user),
      notes: opt(_notes),
      hint: switch (_kind) {
        SecretKind.url => _secret.text.trim(),
        // An unchanged secret keeps its preview (a key prefix or fingerprint).
        _ when editing != null && editing.kind == _kind && _secret.text == widget.secret => editing.hint,
        _ => null,
      },
    );
    final repo = ref.read(vaultRepoProvider);
    final r = editing == null ? await repo.add(_project, secret) : await repo.update(editing.id, secret);
    if (!mounted) return;
    switch (r) {
      case Ok(:final value):
        Navigator.of(context).pop(value);
      case Err(:final error):
        setState(() {
          _busy = false;
          _error = error.message;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final projects = ref.watch(projectsProvider).value ?? const <Project>[];
    final editing = _editing != null;
    final canSave = _label.text.trim().isNotEmpty && _secret.text.isNotEmpty && !_busy;
    final multiline = _kind == SecretKind.sshKey || _kind == SecretKind.note;

    // A phone stacks the paired fields: side by side they don't fit.
    final phone = MediaQuery.sizeOf(context).width < kPhoneBreakpoint;
    Widget half(Widget a, Widget b) => phone
        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [a, const SizedBox(height: 16), b])
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: a),
              const SizedBox(width: 16),
              Expanded(child: b),
            ],
          );
    Widget field(String label, Widget child) =>
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [FieldLabel(label), child]);

    return AppDialog(
      title: editing ? 'Edit credential' : 'Add credential',
      subtitle: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: editing ? 'in the ' : 'to the '),
            TextSpan(
              text: _project,
              style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.textBody),
            ),
            const TextSpan(text: ' tab'),
          ],
        ),
        style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          half(
            field(
              'Project',
              DropdownButtonFormField<String>(
                initialValue: _project,
                dropdownColor: AppColors.surface,
                items: [
                  for (final p in projects) DropdownMenuItem(value: p.id, child: Text(p.label)),
                  // A local-only or unlinked project still shows its own tab.
                  if (!projects.any((p) => p.id == _project))
                    DropdownMenuItem(value: _project, child: Text(_project)),
                ],
                // Entries can't move between tabs: the project is fixed on edit.
                onChanged: editing ? null : (v) => setState(() => _project = v ?? _project),
              ),
            ),
            field(
              'Environment',
              Align(
                alignment: Alignment.centerLeft,
                child: EnvSegmented(value: _env, onChanged: (v) => setState(() => _env = v)),
              ),
            ),
          ),
          const SizedBox(height: 16),
          const FieldLabel('Kind'),
          Row(
            children: [
              for (final k in SecretKind.values) ...[
                if (k != SecretKind.values.first) const SizedBox(width: 8),
                Expanded(
                  child: Semantics(
                    inMutuallyExclusiveGroup: true,
                    checked: _kind == k,
                    button: true,
                    child: InkWell(
                      key: Key('credential.kind.${k.name}'),
                      borderRadius: BorderRadius.circular(9),
                      onTap: () => setState(() => _kind = k),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(
                          color: _kind == k ? AppColors.accentBg : AppColors.input,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: _kind == k ? AppColors.accent : AppColors.borderInput),
                        ),
                        child: Column(
                          children: [
                            Icon(
                              kindIcon(k),
                              size: 18,
                              color: _kind == k ? AppColors.textStrong : AppColors.textSecondary,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              kindLabel(k),
                              style: TextStyle(
                                fontSize: 12,
                                color: _kind == k ? AppColors.textStrong : AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),
          half(
            field('Label', TextField(key: const Key('credential.label'), controller: _label)),
            field('Username (optional)', TextField(key: const Key('credential.username'), controller: _user)),
          ),
          const SizedBox(height: 16),
          FieldLabel(_secretLabel),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  key: const Key('credential.secret'),
                  controller: _secret,
                  obscureText: !_show && !multiline,
                  minLines: multiline ? 4 : 1,
                  maxLines: multiline ? 8 : 1,
                  style: AppText.mono.copyWith(fontSize: 13, color: AppColors.text),
                ),
              ),
              if (!multiline) ...[
                const SizedBox(width: 8),
                IconButton(
                  tooltip: _show ? 'Hide' : 'Show',
                  onPressed: () => setState(() => _show = !_show),
                  icon: Icon(_show ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 18),
                ),
              ],
              if (_kind == SecretKind.password)
                IconButton(
                  tooltip: 'Generate strong password',
                  onPressed: () => setState(() {
                    _secret.text = generatePassword();
                    _show = true;
                  }),
                  icon: const Icon(Icons.auto_fix_high, size: 18),
                ),
            ],
          ),
          if (_kind == SecretKind.password) ...[
            const SizedBox(height: 6),
            const Text(
              'Use the wand to generate a 24-character password.',
              style: TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ],
          const SizedBox(height: 16),
          field('Notes (optional)', TextField(key: const Key('credential.notes'), controller: _notes)),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: const TextStyle(fontSize: 13, color: AppColors.dangerText)),
          ],
        ],
      ),
      footer: Row(
        children: [
          const Icon(Icons.shield_outlined, size: 15, color: AppColors.success),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              editing
                  ? 'Encrypted on this device, then saved over this row in the $_project tab of your Sheet.'
                  : 'Encrypted on this device, then saved as a new row in the $_project tab of your Sheet.',
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ),
          const SizedBox(width: 12),
          OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          const SizedBox(width: 10),
          FilledButton(
            key: const Key('credential.save'),
            onPressed: canSave ? _save : null,
            child: Text(
              _busy
                  ? 'Saving…'
                  : editing
                  ? 'Save changes'
                  : 'Save to vault',
            ),
          ),
        ],
      ),
    );
  }
}
