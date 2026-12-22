import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show HardwareKeyboard, KeyEvent, KeyboardLockMode;
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/layout/phone_scope.dart';
import '../../../core/project_colors.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../../core/widgets/phone_widgets.dart';
import 'add_credential_dialog.dart';
import 'vault_controller.dart';
import 'vault_setup.dart';
import 'vault_ui.dart';

/// Credentials from the encrypted Google Sheet, one tab per project.
class VaultPage extends ConsumerWidget {
  const VaultPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(vaultSessionProvider);
    if (session.unlocked) return const _UnlockedVault();
    if (!ref.watch(vaultBackendProvider) && ref.watch(googleConnectedProvider).value == false) {
      return const GoogleConnectCard();
    }
    final exists = ref.watch(vaultExistsProvider);
    return switch (exists) {
      // Kept while it looks again (what was typed stays).
      _ when exists.value == false && (exists.isLoading || !exists.hasError) => const VaultSetupCard(),
      AsyncData() => const VaultUnlockCard(),
      AsyncError(:final error) => VaultCard(
        icon: Icons.cloud_off_outlined,
        title: "Couldn't reach the vault",
        text: error is AppFailure ? error.message : '$error',
        child: OutlinedButton(
          onPressed: () => ref.invalidate(vaultExistsProvider),
          child: const Text('Try again'),
        ),
      ),
      _ => const Center(child: CircularProgressIndicator()),
    };
  }
}

/// Passphrase prompt. Also used inline by forms that need the vault.
class VaultUnlockCard extends ConsumerStatefulWidget {
  const VaultUnlockCard({super.key, this.compact = false});
  final bool compact;

  @override
  ConsumerState<VaultUnlockCard> createState() => _VaultUnlockCardState();
}

class _VaultUnlockCardState extends ConsumerState<VaultUnlockCard> {
  final _pass = TextEditingController();
  bool _busy = false;
  bool _obscure = true;
  bool _recovery = false;
  bool _capsLock = HardwareKeyboard.instance.lockModesEnabled.contains(KeyboardLockMode.capsLock);
  String? _error;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    // Phone: offer the fingerprint right away when a key is kept for it.
    if (!widget.compact) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        final can = await ref.read(vaultDeviceUnlockProvider.future);
        if (can && mounted) await _unlockWithDevice();
      });
    }
  }

  Future<void> _unlockWithDevice() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final r = await ref.read(vaultSessionProvider.notifier).unlockWithDevice();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = switch (r) {
        DeviceAuthResult.unavailable =>
          'Fingerprint or face unlock isn\'t set up on this phone. Use the passphrase.',
        null => 'Unlock with the passphrase once to turn fingerprint unlock back on.',
        _ => null,
      };
    });
  }

  bool _onKey(KeyEvent _) {
    final on = HardwareKeyboard.instance.lockModesEnabled.contains(KeyboardLockMode.capsLock);
    if (on != _capsLock && mounted) setState(() => _capsLock = on);
    return false;
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _pass.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final session = ref.read(vaultSessionProvider.notifier);
    final f = _recovery ? await session.unlockWithRecoveryKey(_pass.text) : await session.unlock(_pass.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = f?.message;
    });
    if (f == null) _pass.clear();
  }

  @override
  Widget build(BuildContext context) {
    final form = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.compact) ...[
          const Icon(Icons.lock_outline, size: 34, color: AppColors.accentSoft),
          const SizedBox(height: 12),
          const Text(
            'Vault is locked',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          const Text(
            'Enter your master passphrase. Secrets are decrypted on this device only.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: AppColors.textMuted),
          ),
          const SizedBox(height: 18),
        ],
        FieldLabel(_recovery ? 'Recovery key (WPRK1-…)' : 'Master passphrase'),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('vault.passphrase'),
                controller: _pass,
                obscureText: _obscure,
                autofocus: !widget.compact,
                enabled: !_busy,
                onSubmitted: (_) => _unlock(),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: _obscure ? 'Show passphrase' : 'Hide passphrase',
              onPressed: () => setState(() => _obscure = !_obscure),
              icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 18),
            ),
          ],
        ),
        if (!_recovery && _capsLock) ...[
          const SizedBox(height: 6),
          const Row(
            key: Key('vault.capsLock'),
            children: [
              Icon(Icons.keyboard_capslock, size: 14, color: AppColors.warning),
              SizedBox(width: 6),
              Text('Caps Lock is on', style: TextStyle(fontSize: 12, color: AppColors.warning)),
            ],
          ),
        ],
        if (_recovery) ...[
          const SizedBox(height: 6),
          const Text(
            'Forgot your passphrase? Unlock with the recovery key, then set a new passphrase.',
            style: TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!, style: const TextStyle(fontSize: 13, color: AppColors.dangerText)),
        ],
        const SizedBox(height: 14),
        FilledButton(
          key: const Key('vault.unlock'),
          onPressed: _busy ? null : _unlock,
          child: Text(_busy ? 'Unlocking…' : 'Unlock vault'),
        ),
        if (ref.watch(vaultDeviceUnlockProvider).value ?? false) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('vault.unlockDevice'),
            onPressed: _busy ? null : _unlockWithDevice,
            icon: const Icon(Icons.fingerprint, size: 18),
            label: const Text('Unlock with fingerprint'),
          ),
        ],
        TextButton(
          key: const Key('vault.useRecovery'),
          onPressed: _busy
              ? null
              : () => setState(() {
                  _recovery = !_recovery;
                  _error = null;
                  _pass.clear();
                }),
          child: Text(_recovery ? 'Use the passphrase instead' : 'Forgot it? Use the recovery key'),
        ),
        if (ref.watch(demoModeProvider)) ...[
          const SizedBox(height: 12),
          const Text(
            'Demo data: the passphrase is "correct horse".',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: AppColors.textFaint),
          ),
        ],
      ],
    );
    if (widget.compact) return form;
    return Center(
      child: Container(
        width: 420,
        margin: const EdgeInsets.all(16),
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: AppColors.surface,
          border: Border.all(color: AppColors.borderStrong),
          borderRadius: BorderRadius.circular(AppRadii.xxl),
        ),
        child: form,
      ),
    );
  }
}

class _UnlockedVault extends ConsumerStatefulWidget {
  const _UnlockedVault();

  @override
  ConsumerState<_UnlockedVault> createState() => _UnlockedVaultState();
}

class _UnlockedVaultState extends ConsumerState<_UnlockedVault> {
  late String _project = ref.read(selectedProjectProvider);
  VaultEnv? _env;
  String _query = '';
  final Map<String, String> _revealed = {};

  void _touch() => ref.read(vaultSessionProvider.notifier).touch();

  Future<void> _reveal(VaultEntry e) async {
    _touch();
    if (_revealed.containsKey(e.id)) {
      setState(() => _revealed.remove(e.id));
      return;
    }
    final r = await ref.read(vaultRepoProvider).reveal(e.id);
    if (!mounted) return;
    switch (r) {
      case Ok(:final value):
        setState(() => _revealed[e.id] = value);
      case Err(:final error):
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  Future<void> _copy(VaultEntry e) async {
    _touch();
    final r = await ref.read(vaultRepoProvider).reveal(e.id);
    if (!mounted) return;
    switch (r) {
      case Ok(:final value):
        await ref.read(secretClipboardProvider).copy(value);
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('Copied "${e.label}". The clipboard clears in 30 s.')));
        }
      case Err(:final error):
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  Future<void> _delete(VaultEntry e) async {
    _touch();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        title: 'Delete "${e.label}"?',
        width: 460,
        body: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            'The ${envLabel(e.env)} ${kindLabel(e.kind).toLowerCase()} is removed from the ${e.projectId} tab of the vault Sheet, '
            'on every machine. This cannot be undone.',
            style: const TextStyle(fontSize: 13, height: 1.4, color: AppColors.textBody),
          ),
        ),
        footer: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            const SizedBox(width: 8),
            FilledButton(
              key: const Key('vault.delete.confirm'),
              style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final r = await ref.read(vaultRepoProvider).delete(e.id);
    if (!mounted) return;
    _revealed.remove(e.id);
    ref.invalidate(vaultEntriesProvider(e.projectId));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(switch (r) {
          Ok() => 'Deleted "${e.label}"',
          Err(:final error) => error.message,
        }),
      ),
    );
  }

  Future<void> _edit(VaultEntry e) async {
    _touch();
    // The dialog opens on the decrypted secret, so a label-only edit keeps it.
    final r = await ref.read(vaultRepoProvider).reveal(e.id);
    if (!mounted) return;
    final secret = r.valueOrNull;
    if (secret == null) {
      final message = r.errorOrNull?.message ?? "Couldn't open ${e.label}";
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      return;
    }
    final updated = await showDialog<VaultEntry>(
      context: context,
      builder: (_) => AddCredentialDialog.edit(entry: e, secret: secret),
    );
    if (updated == null || !mounted) return;
    // A shown secret would be stale now.
    setState(() => _revealed.remove(e.id));
    ref.invalidate(vaultEntriesProvider(updated.projectId));
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Saved changes to "${updated.label}"')));
  }

  Future<void> _add() async {
    _touch();
    final added = await showDialog<VaultEntry>(
      context: context,
      builder: (_) => AddCredentialDialog(initialProject: _project),
    );
    if (added == null || !mounted) return;
    ref.invalidate(vaultEntriesProvider(added.projectId));
    setState(() => _project = added.projectId);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Saved "${added.label}" to the ${added.projectId} tab')));
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(vaultSessionProvider);
    final projects = ref.watch(projectsProvider).value ?? const <Project>[];
    final entries = ref.watch(vaultEntriesProvider(_project));
    final all = entries.value ?? const <VaultEntry>[];
    final q = _query.trim().toLowerCase();
    final searched = all.where(
      (e) => q.isEmpty || e.label.toLowerCase().contains(q) || (e.username ?? '').toLowerCase().contains(q),
    );
    final rows = searched.where((e) => _env == null || e.env == _env).toList()
      ..sort((a, b) => b.env.index.compareTo(a.env.index));
    final left = session.locksAt?.difference(DateTime.now());
    if (isPhone(context)) {
      // The phone follows the project picked in the app bar.
      final project = ref.watch(selectedProjectProvider);
      if (project != _project) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            setState(() {
              _project = project;
              _revealed.clear();
            });
          }
        });
      }
      return _phone(session, entries, searched.length, searched, rows, left);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (session.viaRecoveryKey) const _RecoveryNotice(),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: AppColors.border)),
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 12,
            children: [
              const Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Vault', style: AppText.pageTitle),
                  SizedBox(height: 4),
                  Text(
                    'Google Sheet WorkPulse Vault · one tab per project',
                    style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                  ),
                ],
              ),
              Wrap(
                spacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.lock_open, size: 15, color: AppColors.success),
                      const SizedBox(width: 6),
                      Text(
                        left == null
                            ? 'Unlocked'
                            : 'Unlocked · locks in ${left.inMinutes.clamp(0, 999) + 1} min',
                        style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                  OutlinedButton(
                    onPressed: ref.read(vaultSessionProvider.notifier).lock,
                    child: const Text('Lock now'),
                  ),
                  FilledButton(onPressed: _add, child: const Text('+ Add credential')),
                ],
              ),
            ],
          ),
        ),
        Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: AppColors.border)),
          ),
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final p in projects)
                Semantics(
                  selected: p.id == _project,
                  button: true,
                  child: InkWell(
                    key: Key('vault.tab.${p.id}'),
                    onTap: () => setState(() {
                      _project = p.id;
                      _revealed.clear();
                      _touch();
                    }),
                    child: Container(
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: p.id == _project ? AppColors.accent : Colors.transparent,
                            width: 2,
                          ),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ProjectSwatch(p.id, size: 8),
                          const SizedBox(width: 8),
                          Text(
                            p.label,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: p.id == _project ? AppColors.text : AppColors.textNav,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 14, 24, 14),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ToggleChip(
                key: const Key('vault.env.all'),
                label: 'All',
                count: searched.length,
                selected: _env == null,
                onTap: () => setState(() => _env = null),
              ),
              for (final e in VaultEnv.values)
                ToggleChip(
                  key: Key('vault.env.${e.name}'),
                  label: envLabel(e),
                  count: searched.where((x) => x.env == e).length,
                  selected: _env == e,
                  onTap: () => setState(() => _env = e),
                ),
              const SizedBox(width: 8),
              SearchField(hint: 'Search credentials', onChanged: (v) => setState(() => _query = v)),
            ],
          ),
        ),
        Expanded(
          child: Container(
            margin: const EdgeInsets.fromLTRB(24, 0, 24, 12),
            decoration: BoxDecoration(
              color: AppColors.column,
              border: Border.all(color: AppColors.border),
              borderRadius: BorderRadius.circular(AppRadii.xl),
            ),
            child: Column(
              children: [
                const _HeaderRow(),
                const Divider(),
                Expanded(
                  child: switch (entries) {
                    AsyncError(:final error) => Center(
                      child: Text(
                        "Couldn't read the vault: $error",
                        style: const TextStyle(color: AppColors.dangerText),
                      ),
                    ),
                    AsyncLoading() when all.isEmpty => const Center(child: CircularProgressIndicator()),
                    _ when rows.isEmpty => const Center(
                      child: Text(
                        'No credentials match.',
                        style: TextStyle(fontSize: 13, color: AppColors.textFaint),
                      ),
                    ),
                    _ => ListView.separated(
                      itemCount: rows.length,
                      separatorBuilder: (_, _) => const Divider(),
                      itemBuilder: (_, i) => _row(rows[i]),
                    ),
                  },
                ),
              ],
            ),
          ),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(24, 0, 24, 16),
          child: Text(
            'Encrypted on this device (AES-256-GCM) before upload. The Sheet only stores ciphertext. Copied secrets clear from the clipboard after 30 s.',
            style: TextStyle(fontSize: 12, color: AppColors.textFaint),
          ),
        ),
      ],
    );
  }

  Widget _phone(
    VaultSession session,
    AsyncValue<List<VaultEntry>> entries,
    int total,
    Iterable<VaultEntry> searched,
    List<VaultEntry> rows,
    Duration? left,
  ) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('vault.add'),
        onPressed: _add,
        icon: const Icon(Icons.add),
        label: const Text('Add'),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (session.viaRecoveryKey) const _RecoveryNotice(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 8, 0),
            child: Row(
              children: [
                const Icon(Icons.lock_open, size: 15, color: AppColors.success),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    left == null ? 'Unlocked' : 'Unlocked · locks in ${left.inMinutes.clamp(0, 999) + 1} min',
                    style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
                  ),
                ),
                TextButton.icon(
                  key: const Key('vault.lock'),
                  onPressed: ref.read(vaultSessionProvider.notifier).lock,
                  icon: const Icon(Icons.lock_outline, size: 16),
                  label: const Text('Lock now'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: SearchField(hint: 'Search credentials', onChanged: (v) => setState(() => _query = v)),
          ),
          PhoneChipBar(
            children: [
              PhoneChip(
                key: const Key('vault.env.all'),
                label: 'All',
                count: total,
                selected: _env == null,
                onTap: () => setState(() => _env = null),
              ),
              for (final e in VaultEnv.values)
                PhoneChip(
                  key: Key('vault.env.${e.name}'),
                  label: envLabel(e),
                  count: searched.where((x) => x.env == e).length,
                  selected: _env == e,
                  onTap: () => setState(() => _env = e),
                ),
            ],
          ),
          Expanded(
            child: switch (entries) {
              AsyncError(:final error) => PhoneEmpty(
                icon: Icons.error_outline,
                title: "Couldn't read the vault",
                text: '$error',
              ),
              AsyncLoading() when (entries.value ?? const []).isEmpty => const Center(
                child: CircularProgressIndicator(),
              ),
              _ when rows.isEmpty => const PhoneEmpty(
                icon: Icons.key_outlined,
                title: 'No credentials match',
                text: 'Add one with the button below, or pick another project at the top.',
              ),
              _ => ListView.builder(
                key: const Key('vault.list'),
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
                itemCount: rows.length,
                itemBuilder: (_, i) => _phoneRow(rows[i]),
              ),
            },
          ),
        ],
      ),
    );
  }

  Widget _phoneRow(VaultEntry e) {
    final revealed = _revealed[e.id];
    final canReveal = e.kind != SecretKind.sshKey && e.kind != SecretKind.url;
    final secretText =
        revealed ??
        switch (e.kind) {
          SecretKind.sshKey || SecretKind.url => e.hint ?? '••••••••',
          _ => '${e.hint ?? ''}••••••••',
        };
    return Container(
      key: Key('vault.row.${e.id}'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 4, 8),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              EnvPill(e.env),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  e.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'More for ${e.label}',
                icon: const Icon(Icons.more_vert, size: 20, color: AppColors.textSecondary),
                onSelected: (v) => v == 'edit' ? _edit(e) : _delete(e),
                itemBuilder: (_) => [
                  PopupMenuItem(key: Key('vault.edit.${e.id}'), value: 'edit', child: const Text('Edit')),
                  PopupMenuItem(
                    key: Key('vault.delete.${e.id}'),
                    value: 'delete',
                    child: const Text('Delete', style: TextStyle(color: AppColors.dangerText)),
                  ),
                ],
              ),
            ],
          ),
          Text(
            [kindLabel(e.kind), ?e.username, shortDate(e.updatedAt)].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  secretText,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.mono.copyWith(
                    fontSize: 13,
                    color: revealed != null ? AppColors.warning : AppColors.textBody,
                  ),
                ),
              ),
              if (canReveal)
                IconButton(
                  tooltip: revealed == null ? 'Reveal ${e.label}' : 'Hide ${e.label}',
                  color: AppColors.textSecondary,
                  onPressed: () => _reveal(e),
                  icon: Icon(
                    revealed == null ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                    size: 20,
                  ),
                ),
              IconButton(
                tooltip: 'Copy ${e.label}',
                color: AppColors.textSecondary,
                onPressed: () => _copy(e),
                icon: const Icon(Icons.copy, size: 20),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _row(VaultEntry e) {
    final revealed = _revealed[e.id];
    final secretText =
        revealed ??
        switch (e.kind) {
          SecretKind.sshKey || SecretKind.url => e.hint ?? '••••••••',
          _ => '${e.hint ?? ''}••••••••',
        };
    final canReveal = e.kind != SecretKind.sshKey && e.kind != SecretKind.url;
    return Padding(
      key: Key('vault.row.${e.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          SizedBox(
            width: 90,
            child: Align(alignment: Alignment.centerLeft, child: EnvPill(e.env)),
          ),
          Expanded(
            flex: 3,
            child: Text(e.label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
          ),
          Expanded(
            flex: 2,
            child: Text(kindCode(e.kind), style: AppText.mono.copyWith(color: AppColors.textMuted)),
          ),
          Expanded(
            flex: 2,
            child: Text(
              e.username ?? '—',
              style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
          ),
          Expanded(
            flex: 4,
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    secretText,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.mono.copyWith(
                      fontSize: 13,
                      color: revealed != null ? AppColors.warning : AppColors.textBody,
                    ),
                  ),
                ),
                if (canReveal)
                  IconButton(
                    tooltip: revealed == null ? 'Reveal ${e.label}' : 'Hide ${e.label}',
                    iconSize: 16,
                    color: AppColors.textSecondary,
                    onPressed: () => _reveal(e),
                    icon: Icon(revealed == null ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                  ),
                IconButton(
                  tooltip: 'Copy ${e.label}',
                  iconSize: 16,
                  color: AppColors.textSecondary,
                  onPressed: () => _copy(e),
                  icon: const Icon(Icons.copy),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 70,
            child: Text(
              shortDate(e.updatedAt),
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ),
          SizedBox(
            width: 40,
            child: IconButton(
              key: Key('vault.edit.${e.id}'),
              tooltip: 'Edit ${e.label}',
              iconSize: 16,
              color: AppColors.textSecondary,
              onPressed: () => _edit(e),
              icon: const Icon(Icons.edit_outlined),
            ),
          ),
          SizedBox(
            width: 40,
            child: IconButton(
              key: Key('vault.delete.${e.id}'),
              tooltip: 'Delete ${e.label}',
              iconSize: 16,
              color: AppColors.dangerText,
              onPressed: () => _delete(e),
              icon: const Icon(Icons.delete_outline),
            ),
          ),
        ],
      ),
    );
  }
}

class _HeaderRow extends StatelessWidget {
  const _HeaderRow();

  @override
  Widget build(BuildContext context) {
    Text h(String t) => Text(
      t.toUpperCase(),
      style: const TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: .6,
        color: AppColors.textFaint,
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          SizedBox(width: 90, child: h('Env')),
          Expanded(flex: 3, child: h('Label')),
          Expanded(flex: 2, child: h('Kind')),
          Expanded(flex: 2, child: h('Username')),
          Expanded(flex: 4, child: h('Secret')),
          SizedBox(width: 70, child: h('Updated')),
          const SizedBox(width: 80),
        ],
      ),
    );
  }
}

/// After a recovery-key unlock: the passphrase is likely forgotten.
class _RecoveryNotice extends ConsumerWidget {
  const _RecoveryNotice();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Container(
    key: const Key('vault.recoveryNotice'),
    padding: const EdgeInsets.fromLTRB(24, 10, 12, 10),
    decoration: const BoxDecoration(
      color: Color(0xFF121A2B),
      border: Border(bottom: BorderSide(color: Color(0xFF2B3D66))),
    ),
    child: Row(
      children: [
        const Icon(Icons.key_outlined, size: 16, color: AppColors.accentSoft),
        const SizedBox(width: 10),
        const Expanded(
          child: Text(
            'You unlocked with the recovery key. Forgot the passphrase? Set a new one now.',
            style: TextStyle(fontSize: 13),
          ),
        ),
        TextButton(
          onPressed: () => ref.read(vaultSessionProvider.notifier).dismissRecoveryNotice(),
          child: const Text('Not now'),
        ),
        const SizedBox(width: 6),
        FilledButton(
          key: const Key('vault.setNewPassphrase'),
          onPressed: () =>
              showDialog<void>(context: context, builder: (_) => const ChangePassphraseDialog(reset: true)),
          child: const Text('Set new passphrase'),
        ),
      ],
    ),
  );
}
