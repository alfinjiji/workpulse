import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/folder_picker.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import 'hosted_controller.dart';
import 'hosted_log_view.dart';

/// A vault entry the user can pick as a secret. The value stays in the vault
/// until Install is pressed.
class _Entry {
  const _Entry(this.id, this.label);
  final String id;
  final String label;
}

enum _Step { folder, settings, install }

class AddAppDialog extends ConsumerStatefulWidget {
  const AddAppDialog({super.key, this.existing});

  /// Set when changing the settings of an installed app.
  final HostedInstall? existing;

  @override
  ConsumerState<AddAppDialog> createState() => _AddAppDialogState();
}

class _AddAppDialogState extends ConsumerState<AddAppDialog> {
  late final _folder = TextEditingController(text: widget.existing?.folder);
  final _settings = <String, TextEditingController>{};
  late final _picked = <String, String>{...?widget.existing?.secretEntries};
  var _step = _Step.folder;
  HostedAppManifest? _manifest;
  List<HostedCheck> _checks = const [];
  HostedExisting _onDisk = const HostedExisting();
  List<_Entry> _entries = const [];
  String? _error;
  var _busy = false;
  var _done = false;

  @override
  void dispose() {
    _folder.dispose();
    for (final c in _settings.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _browse() async {
    final path = await ref.read(folderPickerProvider).pick();
    if (path != null && mounted) setState(() => _folder.text = path);
  }

  Future<void> _read() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final repo = ref.read(hostedAppRepoProvider);
    final folder = _folder.text.trim();
    final result = await repo.manifest(folder);
    if (!mounted) return;
    switch (result) {
      case Err(:final error):
        setState(() {
          _busy = false;
          _error = error.message;
        });
      case Ok(:final value):
        final checks = await repo.check(value, folder);
        final onDisk = await repo.existing(value, folder);
        final entries = await _vaultEntries();
        if (!mounted) return;
        setState(() {
          _busy = false;
          _manifest = value;
          _checks = checks;
          _onDisk = onDisk;
          _entries = entries;
          for (final s in value.settings) {
            (_settings[s.key] ??= TextEditingController()).text =
                widget.existing?.settings[s.key] ?? onDisk.settings[s.key] ?? '';
          }
          // An entry deleted from the vault since the last install is dropped.
          _picked.removeWhere((_, id) => !entries.any((e) => e.id == id));
          _step = _Step.settings;
        });
    }
  }

  Future<List<_Entry>> _vaultEntries() async {
    final vault = ref.read(vaultRepoProvider);
    if (!vault.isUnlocked) return const [];
    final projects = ref.read(projectsProvider).value ?? const <Project>[];
    final entries = <_Entry>[];
    for (final project in projects) {
      if (await vault.list(project.id) case Ok(:final value)) {
        entries.addAll([for (final e in value) _Entry(e.id, '${project.name} · ${e.label}')]);
      }
    }
    return entries;
  }

  Future<void> _install() async {
    final manifest = _manifest!;
    setState(() {
      _busy = true;
      _error = null;
    });
    final vault = ref.read(vaultRepoProvider);
    final secrets = <String, String>{};
    for (final entry in _picked.entries) {
      switch (await vault.reveal(entry.value)) {
        case Ok(:final value):
          secrets[entry.key] = value;
        case Err(:final error):
          if (mounted) {
            setState(() {
              _busy = false;
              _error = error.message;
            });
          }
          return;
      }
    }
    if (!mounted) return;
    final install = HostedInstall(
      appId: manifest.id,
      composeProject: manifest.composeProject,
      folder: _folder.text.trim(),
      settings: {
        for (final s in manifest.settings)
          if (_settings[s.key]!.text.trim().isNotEmpty) s.key: _settings[s.key]!.text.trim(),
      },
      secretEntries: {
        // A locked vault cannot list entries, so what was chosen before is still remembered.
        if (!vault.isUnlocked) ...?widget.existing?.secretEntries,
        ..._picked,
      },
    );
    setState(() => _step = _Step.install);
    // Recorded first, so switching leaves it alone even if the install stops half way.
    await ref.read(hostedInstallsProvider).save(install);
    final failure = await ref
        .read(hostedBusyProvider.notifier)
        .run(
          manifest.id,
          'Installing',
          () => ref.read(hostedAppRepoProvider).install(manifest, install, secrets: secrets),
        );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _done = failure == null;
      _error = failure;
    });
  }

  bool get _blocked => _checks.any((c) => c.level == HostedCheckLevel.blocked);

  @override
  Widget build(BuildContext context) {
    final manifest = _manifest;
    // Keeps the log listening from before the install starts.
    ref.watch(hostedLogProvider);
    return AppDialog(
      title: widget.existing == null ? 'Add app' : 'App settings',
      subtitle: Text(switch (_step) {
        _Step.folder => 'Step 1 of 3 · Choose the app folder',
        _Step.settings => 'Step 2 of 3 · Checks, settings and secrets',
        _Step.install => 'Step 3 of 3 · Install on this machine',
      }, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
      body: switch (_step) {
        _Step.folder => _folderStep(),
        _Step.settings => _settingsStep(manifest!),
        _Step.install => _installStep(),
      },
      footer: Row(
        children: [
          TextButton(
            key: const Key('hosted.add.cancel'),
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: Text(_done ? 'Close' : 'Cancel'),
          ),
          const Spacer(),
          if (_step == _Step.settings) ...[
            OutlinedButton(
              onPressed: _busy ? null : () => setState(() => _step = _Step.folder),
              child: const Text('Back'),
            ),
            const SizedBox(width: 8),
          ],
          if (_step == _Step.install && _error != null)
            OutlinedButton(onPressed: () => setState(() => _step = _Step.settings), child: const Text('Back'))
          else if (_step != _Step.install)
            FilledButton(
              key: const Key('hosted.add.next'),
              onPressed: _busy || (_step == _Step.settings && _blocked)
                  ? null
                  : () => unawaited(_step == _Step.folder ? _read() : _install()),
              child: Text(_step == _Step.folder ? 'Continue' : 'Install'),
            ),
        ],
      ),
    );
  }

  Widget _errorText() => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Text(_error!, style: const TextStyle(color: AppColors.danger)),
  );

  Widget _folderStep() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      const FieldLabel('Folder with workpulse.app.json'),
      Row(
        children: [
          Expanded(
            child: TextField(
              key: const Key('hosted.add.folder'),
              controller: _folder,
              enabled: widget.existing == null,
              decoration: const InputDecoration(hintText: '/home/you/projects/app'),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            onPressed: widget.existing == null ? () => unawaited(_browse()) : null,
            child: const Text('Browse'),
          ),
        ],
      ),
      const SizedBox(height: 12),
      const Text(
        'Installing builds and runs what is in this folder. Only add code you trust.',
        style: TextStyle(fontSize: 12, color: AppColors.textMuted),
      ),
      if (_error != null) _errorText(),
    ],
  );

  Widget _settingsStep(HostedAppManifest manifest) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(manifest.name, style: const TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      for (final check in _checks)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            children: [
              Icon(
                switch (check.level) {
                  HostedCheckLevel.ok => Icons.check_circle_outline,
                  HostedCheckLevel.warning => Icons.warning_amber_outlined,
                  HostedCheckLevel.blocked => Icons.block,
                },
                size: 16,
                color: switch (check.level) {
                  HostedCheckLevel.ok => AppColors.success,
                  HostedCheckLevel.warning => AppColors.warning,
                  HostedCheckLevel.blocked => AppColors.danger,
                },
              ),
              const SizedBox(width: 8),
              Expanded(child: Text(check.label)),
              Flexible(
                child: Text(check.value, style: const TextStyle(color: AppColors.textMuted)),
              ),
            ],
          ),
        ),
      for (final s in manifest.settings) ...[
        const SizedBox(height: 10),
        FieldLabel(s.label),
        TextField(
          key: Key('hosted.add.setting.${s.key}'),
          controller: _settings[s.key],
          decoration: InputDecoration(hintText: s.hint),
        ),
      ],
      if (manifest.secrets.isNotEmpty && !ref.watch(vaultRepoProvider).isUnlocked)
        const Padding(
          padding: EdgeInsets.only(top: 12),
          child: Text(
            'The vault is locked. Unlock it on the Vault screen to pick secrets.',
            style: TextStyle(color: AppColors.warning),
          ),
        ),
      for (final s in manifest.secrets) ...[
        const SizedBox(height: 10),
        FieldLabel(s.label),
        DropdownButtonFormField<String>(
          key: Key('hosted.add.secret.${s.file}'),
          initialValue: _picked[s.file] ?? '',
          isExpanded: true,
          items: [
            DropdownMenuItem(
              value: '',
              child: Text(_onDisk.secretFiles.contains(s.file) ? 'Keep the current value' : 'Leave empty'),
            ),
            for (final e in _entries)
              DropdownMenuItem(
                value: e.id,
                child: Text(e.label, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (id) => setState(() {
            if (id == null || id.isEmpty) {
              _picked.remove(s.file);
            } else {
              _picked[s.file] = id;
            }
          }),
        ),
      ],
      const SizedBox(height: 10),
      const Text(
        'Secrets are copied into owner-only files in the app folder, so the app can restart while the vault is '
        'locked.',
        style: TextStyle(fontSize: 12, color: AppColors.textMuted),
      ),
      if (_error != null) _errorText(),
    ],
  );

  Widget _installStep() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        _done
            ? 'Installed. It keeps running when WorkPulse is closed.'
            : _busy
            ? 'Building and starting. The first build takes a few minutes.'
            : 'The install did not finish.',
      ),
      const SizedBox(height: 12),
      const HostedLogView(),
      if (_error != null) _errorText(),
    ],
  );
}
