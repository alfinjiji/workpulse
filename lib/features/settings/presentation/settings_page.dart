import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/file_saver.dart';
import '../../../core/layout/phone_scope.dart';
import '../../../core/link_opener.dart';
import '../../docker/presentation/workspace_roots_dialog.dart';
import '../../vault/presentation/vault_controller.dart';
import '../../vault/presentation/vault_setup.dart';

import '../../../core/app_settings.dart';
import '../../../core/project_colors.dart';
import '../../../core/providers.dart';
import '../../../core/secure_storage.dart';
import '../../../core/sync/github_sync_repo.dart';
import '../../update/presentation/update_check.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../../core/widgets/settings_row.dart';
import '../../projects/presentation/link_repo_dialog.dart';
import '../../projects/presentation/project_dialogs.dart';
import '../../servers/presentation/add_server_dialog.dart';
import '../../servers/presentation/server_menu.dart';
import 'agents_settings_section.dart';
import 'config_sync_row.dart';
import 'deploy_secrets_section.dart';
import 'phone_settings.dart';
import 'project_pipeline_dialog.dart';
import 'queue_policy_section.dart';
import 'runner_hosts_section.dart';
import 'system_settings_section.dart';

enum SettingsTab {
  accounts('Accounts & projects'),
  servers('Servers'),
  vault('Vault'),
  docker('Docker & startup'),
  system('System'),
  pipelines('Pipelines'),
  agents('Agents'),
  notifications('Notifications'),
  updates('Updates');

  const SettingsTab(this.label);
  final String label;

  /// For a phone's app bar, where the full label would be cut off.
  String get shortLabel => switch (this) {
    accounts => 'Accounts',
    docker => 'Docker',
    _ => label,
  };
}

class SettingsTabController extends Notifier<SettingsTab> {
  @override
  SettingsTab build() => SettingsTab.accounts;

  /// Picks [t]; on a phone this also opens it over the index, so a link from
  /// another screen ("Settings → Notifications") lands on the section.
  void select(SettingsTab t) {
    state = t;
    ref.read(settingsDetailOpenProvider.notifier).set(true);
  }
}

final settingsTabProvider = NotifierProvider<SettingsTabController, SettingsTab>(SettingsTabController.new);

/// Phone only: whether the selected section is open, or the index shows.
class SettingsDetailOpen extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool open) => state = open;
}

final settingsDetailOpenProvider = NotifierProvider<SettingsDetailOpen, bool>(SettingsDetailOpen.new);

/// Tabbed settings: Accounts, Servers, Vault, Docker & startup, Pipelines
/// (when the preview is on), Notifications, Updates. Everything here is
/// saved as you change it.
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final caps = ref.watch(capabilitiesProvider);
    final hasUpdate = ref.watch(latestReleaseProvider).value != null;
    final pipelines = ref.watch(pipelinesEnabledProvider);
    final agents = ref.watch(agentsEnabledProvider);
    final tabs = SettingsTab.values.where(
      (t) => switch (t) {
        SettingsTab.docker => caps.hasDocker,
        SettingsTab.system => caps.hasSystemMonitor,
        SettingsTab.pipelines => pipelines,
        SettingsTab.agents => agents,
        _ => true,
      },
    );
    final selected = ref.watch(settingsTabProvider);
    // A tab that was hidden since it was picked falls back to the first one.
    final tab = tabs.contains(selected) ? selected : SettingsTab.accounts;
    final body = switch (tab) {
      SettingsTab.accounts => const _Accounts(),
      SettingsTab.servers => const _Servers(),
      SettingsTab.vault => const _Vault(),
      SettingsTab.docker => const _Docker(),
      SettingsTab.system => const SystemSettingsSection(),
      SettingsTab.pipelines => const _Pipelines(),
      SettingsTab.agents => const AgentsSettings(),
      SettingsTab.notifications => const _Notifications(),
      SettingsTab.updates => const _Updates(),
    };

    if (isPhone(context)) {
      final open = ref.watch(settingsDetailOpenProvider) && tabs.contains(selected);
      return PhoneSettings(tabs: tabs.toList(), open: open ? tab : null, body: body);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: AppColors.border)),
          ),
          child: const Text('Settings', style: AppText.pageTitle),
        ),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 220,
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    for (final t in tabs)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Semantics(
                          selected: t == tab,
                          child: Material(
                            color: t == tab ? AppColors.navActive : Colors.transparent,
                            borderRadius: BorderRadius.circular(AppRadii.md),
                            child: InkWell(
                              key: Key('settings.tab.${t.name}'),
                              borderRadius: BorderRadius.circular(AppRadii.md),
                              onTap: () => ref.read(settingsTabProvider.notifier).select(t),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        t.label,
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w500,
                                          color: t == tab ? AppColors.textStrong : AppColors.textNav,
                                        ),
                                      ),
                                    ),
                                    if (t == SettingsTab.updates && hasUpdate)
                                      const StatusPill(
                                        label: '1',
                                        fg: AppColors.onAccent,
                                        bg: AppColors.accent,
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const VerticalDivider(width: 1),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(28, 20, 28, 28),
                  children: [ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: body)],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Accounts extends ConsumerWidget {
  const _Accounts();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(accountProvider).value;
    final storage = ref.watch(secretStoreStatusProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSection(
          title: 'Accounts',
          children: [
            SettingsRow(
              title: 'GitHub · ${account?.login ?? 'not signed in'}',
              subtitle: 'Your WorkPulse login. Access: repos, projects, org membership',
              trailing: OutlinedButton(
                key: const Key('settings.signOut'),
                onPressed: account == null ? null : () => ref.read(githubAuthProvider).signOut(),
                child: const Text('Sign out'),
              ),
            ),
            const _GitHubSyncRow(),
            const _GoogleRow(),
            const ConfigSyncRow(),
            if (storage != null)
              SettingsRow(
                key: const Key('settings.secretStorage'),
                title: switch (storage.backend) {
                  SecretBackend.keyring => 'Sign-ins stored in the system keyring',
                  SecretBackend.file => 'Sign-ins stored in a private file',
                  SecretBackend.memory => 'Sign-ins kept for this session only',
                },
                subtitle: switch (storage.backend) {
                  SecretBackend.keyring =>
                    storage.reason == null
                        ? 'GitHub, Google and the remembered vault key stay signed in across restarts.'
                        : 'The keyring reported a problem (${storage.reason}); WorkPulse falls back to a private file.',
                  _ =>
                    '${_sentence(storage.reason ?? 'the system keyring is unavailable')}. Saved in ~/.local/share/workpulse/secrets.json, readable only by you.',
                },
                trailing: Icon(
                  storage.backend == SecretBackend.keyring
                      ? Icons.verified_user_outlined
                      : Icons.folder_shared_outlined,
                  size: 18,
                  color: storage.reason == null ? AppColors.success : AppColors.warning,
                ),
              ),
          ],
        ),
        const SizedBox(height: 18),
        const _Projects(),
        const SizedBox(height: 18),
        const _ProjectColors(),
      ],
    );
  }
}

/// `/home/me/x` → `~/x`.
String _tilde(String path) {
  final home = Platform.environment['HOME'] ?? '';
  return home.isNotEmpty && path.startsWith('$home/') ? '~${path.substring(home.length)}' : path;
}

String _sentence(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

/// Linked repos as projects: rename, combine several repos into one, split
/// them again, link and unlink.
class _Projects extends ConsumerWidget {
  const _Projects();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groups = ProjectGroup.of(ref.watch(projectsProvider).value ?? const <Project>[]);
    final github = ref.watch(githubRegistryProvider);
    Future<void> open(Widget dialog) => showDialog<bool>(context: context, builder: (_) => dialog);
    return SettingsSection(
      title: 'Projects',
      subtitle:
          'Rename a project, or combine repos (e.g. frontend + backend) into one project with one board',
      action: github == null
          ? null
          : FilledButton(
              onPressed: () => open(const LinkRepoDialog()),
              child: const Text('+ Link repository'),
            ),
      children: [
        for (final g in groups)
          SettingsRow(
            key: Key('settings.project.${g.members.first.id}'),
            title: g.name,
            subtitle:
                '${[for (final m in g.members) m.repo?.fullName ?? m.id].join(' + ')} · Board: ${g.primary.boardTitle ?? 'none'}',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                OutlinedButton(
                  key: Key('settings.rename.${g.members.first.id}'),
                  onPressed: () => open(RenameProjectDialog(group: g)),
                  child: const Text('Rename'),
                ),
                const SizedBox(width: 8),
                PopupMenuButton<String>(
                  key: Key('settings.projectMenu.${g.members.first.id}'),
                  tooltip: 'More for ${g.name}',
                  color: AppColors.surface,
                  icon: const Icon(Icons.more_horiz, size: 18, color: AppColors.textSecondary),
                  onSelected: (v) async {
                    final registry = ref.read(projectRegistryProvider);
                    switch (v) {
                      case 'combine':
                        await open(CombineProjectsDialog(group: g));
                      case 'split':
                        await registry.setGroup([for (final m in g.members) m.id], null);
                      default:
                        if (v.startsWith('split:')) {
                          await registry.setGroup([v.substring(6)], null);
                        } else if (v.startsWith('unlink:')) {
                          await github?.unlink(v.substring(7));
                        }
                    }
                  },
                  itemBuilder: (_) => [
                    if (groups.length > 1)
                      const PopupMenuItem(value: 'combine', child: Text('Combine with other repos…')),
                    if (g.isCombined) ...[
                      const PopupMenuItem(value: 'split', child: Text('Split into separate projects')),
                      for (final m in g.members)
                        PopupMenuItem(
                          value: 'split:${m.id}',
                          child: Text('Take ${m.repo?.name ?? m.id} out'),
                        ),
                    ],
                    if (github != null)
                      for (final m in g.members)
                        if (m.repo != null)
                          PopupMenuItem(
                            value: 'unlink:${m.repo!.fullName}',
                            child: Text('Unlink ${m.repo!.fullName}'),
                          ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// A colour per project; "Automatic" picks a distinct one.
class _ProjectColors extends ConsumerWidget {
  const _ProjectColors();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final projects = ref.watch(projectsProvider).value ?? const <Project>[];
    final picked = ref.watch(appSettingsProvider.select((s) => s.projectColors));
    if (projects.isEmpty) return const SizedBox.shrink();
    void pick(String id, int? i) => ref
        .read(appSettingsProvider.notifier)
        .update(
          (s) => s.copyWith(
            projectColors: {...s.projectColors}
              ..remove(id)
              ..addAll({id: ?i}),
          ),
        );
    return SettingsSection(
      title: 'Project colours',
      subtitle: 'Shown in the sidebar, on the board, in pull requests, Local & Docker and the vault',
      children: [
        for (final g in ProjectGroup.of(projects))
          if (g.members.first case final p)
            SettingsRow(
              key: Key('settings.color.${p.id}'),
              title: g.name,
              subtitle: picked.containsKey(p.id)
                  ? AppColors.projectPaletteNames[picked[p.id]!.clamp(0, AppColors.projectPalette.length - 1)]
                  : 'Automatic',
              compact: true,
              trailing: PopupMenuButton<int>(
                key: Key('settings.colorPicker.${p.id}'),
                tooltip: 'Colour for ${p.name}',
                color: AppColors.surface,
                onSelected: (i) => pick(p.id, i < 0 ? null : i),
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: -1,
                    child: Row(
                      children: [
                        const Icon(Icons.auto_awesome, size: 14, color: AppColors.textMuted),
                        const SizedBox(width: 10),
                        Text(
                          'Automatic',
                          style: TextStyle(
                            fontSize: 13,
                            color: picked.containsKey(p.id) ? null : AppColors.accentSoft,
                          ),
                        ),
                      ],
                    ),
                  ),
                  for (final (i, c) in AppColors.projectPalette.indexed)
                    PopupMenuItem(
                      key: Key('settings.colorOption.${p.id}.$i'),
                      value: i,
                      child: Row(
                        children: [
                          Container(
                            width: 14,
                            height: 14,
                            decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(4)),
                          ),
                          const SizedBox(width: 10),
                          Text(AppColors.projectPaletteNames[i], style: const TextStyle(fontSize: 13)),
                          if (picked[p.id] == i) ...[
                            const Spacer(),
                            const Icon(Icons.check, size: 14, color: AppColors.accentSoft),
                          ],
                        ],
                      ),
                    ),
                ],
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    border: Border.all(color: AppColors.borderInput),
                    borderRadius: BorderRadius.circular(AppRadii.md),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ProjectSwatch(p.id, size: 14),
                      const SizedBox(width: 8),
                      const Icon(Icons.expand_more, size: 14, color: AppColors.textMuted),
                    ],
                  ),
                ),
              ),
            ),
      ],
    );
  }
}

/// Sync through the private `workpulse-sync` repo: on / off.
class _GitHubSyncRow extends ConsumerWidget {
  const _GitHubSyncRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(githubDemoProvider)) return const SizedBox.shrink();
    final on = ref.watch(appSettingsProvider.select((s) => s.githubSync));
    final login = ref.watch(accountProvider).value?.login;
    final problem = ref.watch(vaultMirrorProblemProvider);
    final health = on ? ref.watch(githubSyncHealthProvider) : null;
    final repo = '${login ?? 'you'}/${GitHubSyncRepo.name}';
    final String status = switch (health) {
      AsyncData(value: (:final repo, :final files)) => () {
        final found = [
          if (files.contains('vault.json')) 'vault',
          if (files.contains('notes.json')) 'notes',
          if (files.contains('config.json')) 'settings',
        ];
        return found.isEmpty
            ? 'Private repo $repo · nothing synced yet'
            : 'Private repo $repo · holds your ${found.join(', ')}';
      }(),
      AsyncError(:final error) => "Can't reach $repo: ${error is AppFailure ? error.message : error}",
      _ => 'Private repo $repo · checking…',
    };
    return SettingsRow(
      key: const Key('settings.githubSync'),
      title: 'GitHub · sync notes, todos, stickies, vault and settings',
      subtitle: !on
          ? 'Off · turn on to sync this device through a private repo on your GitHub account'
          : [status, 'encrypted with your vault key', ?problem].join(' · '),
      trailing: SettingsSwitch(
        label: 'Sync through GitHub',
        value: on,
        onChanged: (v) => ref.read(appSettingsProvider.notifier).update((s) => s.copyWith(githubSync: v)),
      ),
    );
  }
}

/// Google account for the vault Sheet: Connect / Disconnect.
class _GoogleRow extends ConsumerWidget {
  const _GoogleRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final google = ref.watch(googleAuthProvider);
    if (google == null) {
      return const SettingsRow(
        title: 'Google · Sheets for the vault',
        subtitle: 'Demo vault in use (sample data, nothing leaves this device).',
        trailing: SizedBox.shrink(),
      );
    }
    final connected = ref.watch(googleConnectedProvider).value ?? false;
    // With GitHub sync holding the vault, Google is a second copy.
    final optional = ref.watch(appSettingsProvider.select((s) => s.githubSync));
    return SettingsRow(
      title: optional ? 'Google · Sheets for the vault (optional)' : 'Google · Sheets for the vault',
      subtitle: connected
          ? 'Connected · access limited to files WorkPulse creates (drive.file)'
          : optional
          ? 'Not needed · GitHub sync already holds your vault, notes and settings; connect to keep a second copy in Google'
          : 'Not connected · the vault is a Google Sheet holding only ciphertext',
      trailing: connected
          ? OutlinedButton(
              key: const Key('settings.googleDisconnect'),
              onPressed: () async {
                ref.read(vaultSessionProvider.notifier).lock();
                await google.disconnect();
              },
              child: const Text('Disconnect'),
            )
          : FilledButton(
              key: const Key('settings.googleConnect'),
              onPressed: () async {
                final r = await google.connect();
                if (r case Err(:final error) when context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(error.message), duration: const Duration(seconds: 12)),
                  );
                }
              },
              child: const Text('Connect'),
            ),
    );
  }
}

class _Servers extends ConsumerWidget {
  const _Servers();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final servers = ref.watch(serversProvider).value ?? const <ServerProfile>[];
    final settings = ref.watch(appSettingsProvider);
    final controller = ref.read(appSettingsProvider.notifier);
    return SettingsSection(
      title: 'Servers',
      subtitle: 'The details used to open prod and staging shells',
      action: FilledButton(
        onPressed: () => showDialog<ServerProfile>(
          context: context,
          builder: (_) => AddServerDialog(projectId: ref.read(selectedProjectProvider)),
        ),
        child: const Text('+ Add server'),
      ),
      children: [
        for (final s in servers)
          SettingsRow(
            key: Key('settings.server.${s.id}'),
            title: '${s.projectId} · ${s.name}${s.isProd ? '  PROD' : ''}',
            subtitle: [
              '${s.user}@${s.host}:${s.port}',
              s.authKind == SshAuthKind.key ? 'SSH key' : 'password',
              if (s.hostKeyFingerprint != null) 'host key pinned',
              if (s.startupCommand != null) 'runs: ${s.startupCommand}',
            ].join(' · '),
            compact: true,
            trailing: ServerMenu(s),
          ),
        SettingsRow(
          title: 'Ask before connecting to prod',
          subtitle: 'Shows the red confirmation before any prod shell opens',
          trailing: SettingsSwitch(
            label: 'Ask before connecting to prod',
            value: settings.confirmProd,
            onChanged: (v) => controller.update((s) => s.copyWith(confirmProd: v)),
          ),
        ),
        SettingsRow(
          title: 'Read-only reminder on prod',
          subtitle: 'The prod banner and confirmation say "read-only by default"',
          trailing: SettingsSwitch(
            label: 'Read-only reminder on prod',
            value: settings.prodReadOnlyReminder,
            onChanged: (v) => controller.update((s) => s.copyWith(prodReadOnlyReminder: v)),
          ),
        ),
        // Session logs stay off on a phone.
        if (ref.watch(capabilitiesProvider).hasPty)
          SettingsRow(
            title: 'Log SSH sessions',
            subtitle:
                'Saves session output (not what you type) to ${_tilde(sshLogDir())}, readable only by you',
            trailing: SettingsSwitch(
              label: 'Log SSH sessions',
              value: settings.sshSessionLog,
              onChanged: (v) => controller.update((s) => s.copyWith(sshSessionLog: v)),
            ),
          ),
      ],
    );
  }
}

class _Vault extends ConsumerWidget {
  const _Vault();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    final controller = ref.read(appSettingsProvider.notifier);
    final projects = ref.watch(projectsProvider).value?.length ?? 0;
    final sheetUrl = ref.watch(vaultSheetUrlProvider).value;
    final unlocked = ref.watch(vaultSessionProvider).unlocked;
    void needsUnlock() =>
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Unlock the vault first (Vault screen)')));
    return SettingsSection(
      title: 'Vault',
      children: [
        SettingsRow(
          title: 'Google Sheet',
          subtitle: 'WorkPulse Vault · $projects tabs',
          trailing: OutlinedButton(
            onPressed: sheetUrl == null ? null : () => ref.read(linkOpenerProvider).open(sheetUrl),
            child: const Text('Open in Sheets ↗'),
          ),
        ),
        SettingsRow(
          title: 'Lock after inactivity',
          subtitle: 'Clears the decryption key from memory',
          trailing: SettingsSelect<int>(
            label: 'Auto-lock',
            value: settings.autoLockMinutes,
            options: const {5: '5 min', 15: '15 min', 60: '1 hour'},
            onChanged: (v) => controller.update((s) => s.copyWith(autoLockMinutes: v)),
          ),
        ),
        if (ref.watch(deviceAuthProvider) != null)
          SettingsRow(
            title: 'Unlock with fingerprint',
            subtitle: 'After one passphrase unlock, open the vault with fingerprint, face or screen lock',
            trailing: SettingsSwitch(
              key: const Key('settings.biometricVault'),
              label: 'Unlock with fingerprint',
              value: settings.biometricVault,
              onChanged: (v) => controller.update((s) => s.copyWith(biometricVault: v)),
            ),
          )
        else
          SettingsRow(
            title: 'Remember on this device',
            subtitle: 'Keeps the key in the system keyring so you skip the passphrase',
            trailing: SettingsSwitch(
              label: 'Remember on this device',
              value: settings.rememberVault,
              onChanged: (v) => controller.update((s) => s.copyWith(rememberVault: v)),
            ),
          ),
        SettingsRow(
          title: 'Master passphrase',
          subtitle: 'Changing it re-encrypts every row in the Sheet',
          trailing: Wrap(
            spacing: 8,
            children: [
              OutlinedButton(
                key: const Key('settings.changePassphrase'),
                onPressed: unlocked
                    ? () => showDialog<void>(context: context, builder: (_) => const ChangePassphraseDialog())
                    : needsUnlock,
                child: const Text('Change'),
              ),
              OutlinedButton(
                key: const Key('settings.downloadRecovery'),
                onPressed: unlocked
                    ? () async {
                        final key = (await ref.read(vaultRepoProvider).recoveryKey()).valueOrNull;
                        if (key != null) {
                          await ref
                              .read(fileSaverProvider)
                              .saveText('workpulse-recovery-key.txt', recoveryKeyFile(key));
                        }
                      }
                    : needsUnlock,
                child: const Text('Download recovery key'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Docker extends ConsumerWidget {
  const _Docker();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    final controller = ref.read(appSettingsProvider.notifier);
    final state = ref.watch(switchStateProvider).value;
    final last = state is SwitchActive ? state.project.name : null;
    return SettingsSection(
      title: 'Docker & startup',
      children: [
        SettingsRow(
          title: 'Workspace roots',
          subtitle: settings.workspaceRoots.join(' · '),
          trailing: OutlinedButton(
            onPressed: () => showDialog<void>(context: context, builder: (_) => const WorkspaceRootsDialog()),
            child: const Text('Edit'),
          ),
        ),
        SettingsRow(
          title: 'Start WorkPulse on login',
          subtitle: last == null
              ? 'Also starts the last active project'
              : 'Also starts the last active project ($last)',
          trailing: SettingsSwitch(
            label: 'Start WorkPulse on login',
            value: settings.startOnLogin,
            onChanged: (v) => controller.update((s) => s.copyWith(startOnLogin: v)),
          ),
        ),
        SettingsRow(
          title: 'Start timeout',
          subtitle: 'How long to wait for every container to be running',
          trailing: SettingsSelect<int>(
            label: 'Start timeout',
            value: settings.startTimeoutSeconds,
            options: const {60: '60 s', 90: '90 s', 180: '180 s'},
            onChanged: (v) => controller.update((s) => s.copyWith(startTimeoutSeconds: v)),
          ),
        ),
      ],
    );
  }
}

/// Which linked repos use pipelines (each with an editor for where its jobs
/// run, max parallel and overflow), the runner hosts, the shared queue
/// policy, and the vault bindings for deploying from this machine.
class _Pipelines extends ConsumerWidget {
  const _Pipelines();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final projects = [
      for (final p in ref.watch(projectsProvider).value ?? const <Project>[])
        if (p.repo != null) p,
    ];
    final settings = {
      for (final s in ref.watch(pipelineProjectsProvider).value ?? const <PipelineProject>[]) s.projectId: s,
    };
    Future<void> toggle(Project p, bool on) async {
      final current = settings[p.id] ?? PipelineProject(projectId: p.id, repo: p.repo!);
      final r = await ref.read(pipelineProjectStoreProvider).save(current.copyWith(enabled: on));
      if (r case Err(:final error) when context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message)));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSection(
          title: 'Pipelines',
          subtitle: 'Pick the projects whose CI and deploys WorkPulse tracks and runs on your hosts',
          children: [
            if (projects.isEmpty)
              const SettingsRow(
                title: 'No linked repositories',
                subtitle: 'Link a repository in Accounts & projects first',
                trailing: SizedBox.shrink(),
              ),
            for (final p in projects)
              if (settings[p.id]?.enabled ?? false case final on)
                SettingsRow(
                  key: Key('settings.pipeline.${p.id}'),
                  title: p.label,
                  subtitle: p.isPublic
                      ? '${p.repo!.fullName} · Public repository: self-hosted runners never serve public repos'
                      : p.repo!.fullName,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (on)
                        IconButton(
                          key: Key('settings.pipeline.${p.id}.edit'),
                          tooltip: 'Edit ${p.label} pipelines',
                          icon: const Icon(Icons.tune, size: 18, color: AppColors.textMuted),
                          onPressed: () => showDialog<void>(
                            context: context,
                            builder: (_) => ProjectPipelineDialog(project: p, settings: settings[p.id]!),
                          ),
                        ),
                      SettingsSwitch(
                        label: 'Pipelines for ${p.label}',
                        value: on,
                        // A public repo can only be turned off (if it was on before).
                        onChanged: p.isPublic && !on ? null : (v) => toggle(p, v),
                      ),
                    ],
                  ),
                ),
          ],
        ),
        const SizedBox(height: 18),
        const RunnerHostsSection(),
        const SizedBox(height: 18),
        const QueuePolicySection(),
        const SizedBox(height: 18),
        const DeploySecretsSection(),
      ],
    );
  }
}

String notificationCategoryLabel(NotificationCategory c) => switch (c) {
  NotificationCategory.pullRequests => 'PR checks and reviews',
  NotificationCategory.containers => 'Container problems',
  NotificationCategory.board => 'Board changes by others',
  NotificationCategory.syncVault => 'Sync and vault issues',
  NotificationCategory.updates => 'WorkPulse updates',
  NotificationCategory.pipelines => 'Pipelines',
  NotificationCategory.system => 'Disk, battery and cleanup',
};

class _Notifications extends ConsumerWidget {
  const _Notifications();

  static const _help = {
    NotificationCategory.pullRequests: 'Checks fail or pass, review requested, changes requested, approved',
    NotificationCategory.containers: 'A container exits, crashes or keeps restarting',
    NotificationCategory.board: 'A task is assigned to you or moved by someone else',
    NotificationCategory.syncVault: 'GitHub sync fails, a token expires, a vault save fails',
    NotificationCategory.updates: 'A new version of WorkPulse is available',
    NotificationCategory.pipelines:
        'A run fails on the default branch, a deploy finishes, a runner host is offline for 5 min, '
        'a job waits too long',
    NotificationCategory.system: 'A disk is nearly full, the battery is low, auto-clean freed space',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    final controller = ref.read(appSettingsProvider.notifier);
    final caps = ref.watch(capabilitiesProvider);
    final pipelines = ref.watch(pipelinesEnabledProvider);
    String hour(int h) => '${h.toString().padLeft(2, '0')}:00';
    final hours = {for (var h = 0; h < 24; h++) h: hour(h)};
    return SettingsSection(
      title: 'Notifications',
      subtitle: caps.hasWindowControls
          ? 'Shown as Linux desktop notifications and in the bell'
          : "Shown in Android's notifications and in the bell",
      children: [
        if (!caps.hasWindowControls)
          SettingsRow(
            title: 'Background checks',
            subtitle:
                'Checks pull requests and the board about every 15 minutes, even with the app closed. '
                'If nothing arrives, set WorkPulse to "Unrestricted" in Android\'s battery settings.',
            trailing: SettingsSwitch(
              key: const Key('settings.backgroundChecks'),
              label: 'Background checks',
              value: settings.backgroundChecks,
              onChanged: (v) => controller.update((s) => s.copyWith(backgroundChecks: v)),
            ),
          ),
        for (final c in NotificationCategory.values)
          if ((c != NotificationCategory.containers || caps.hasDocker) &&
              (c != NotificationCategory.pipelines || pipelines))
            SettingsRow(
              title: notificationCategoryLabel(c),
              subtitle: _help[c],
              trailing: SettingsSwitch(
                label: notificationCategoryLabel(c),
                value: settings.notifies(c),
                onChanged: (v) => controller.setNotify(c, v),
              ),
            ),
        if (pipelines && settings.notifies(NotificationCategory.pipelines))
          SettingsRow(
            title: 'Long queue',
            subtitle: 'Notify when a pipeline job waits this long for a runner',
            trailing: SettingsSelect<int>(
              label: 'Long queue',
              value: settings.queueWaitMinutes,
              options: {
                for (final m in {5, 10, 15, 30, 60, settings.queueWaitMinutes}) m: '$m min',
              },
              onChanged: (v) => controller.update((s) => s.copyWith(queueWaitMinutes: v)),
            ),
          ),
        SettingsRow(
          title: 'Do not disturb',
          subtitle: 'Notifications still reach the bell, but no desktop pop-ups',
          trailing: Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (settings.dnd) ...[
                SettingsSelect<int>(
                  label: 'Do not disturb from',
                  value: settings.dndFromHour,
                  options: hours,
                  onChanged: (v) => controller.update((s) => s.copyWith(dndFromHour: v)),
                ),
                const Text('to', style: TextStyle(fontSize: 13, color: AppColors.textMuted)),
                SettingsSelect<int>(
                  label: 'Do not disturb until',
                  value: settings.dndToHour,
                  options: hours,
                  onChanged: (v) => controller.update((s) => s.copyWith(dndToHour: v)),
                ),
              ],
              SettingsSwitch(
                label: 'Do not disturb',
                value: settings.dnd,
                onChanged: (v) => controller.update((s) => s.copyWith(dnd: v)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Updates extends ConsumerWidget {
  const _Updates();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    final controller = ref.read(appSettingsProvider.notifier);
    final release = ref.watch(latestReleaseProvider);
    final current = ref.watch(updaterProvider).currentVersion;
    final caps = ref.watch(capabilitiesProvider);
    final latest = release.value;
    final lastCheck = ref.watch(lastUpdateCheckProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (latest != null) ...[
          Container(
            key: const Key('settings.updateBanner'),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF121A2B),
              border: Border.all(color: const Color(0xFF2B3D66)),
              borderRadius: BorderRadius.circular(AppRadii.xl),
            ),
            child: Row(
              children: [
                const Icon(Icons.system_update_alt, color: AppColors.accentSoft),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Version ${latest.version} is available. You have $current.',
                    style: const TextStyle(fontSize: 14),
                  ),
                ),
                FilledButton(
                  onPressed: () => context.go(AppRoute.update.path),
                  child: const Text('View update'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
        ],
        SettingsSection(
          title: 'Updates',
          subtitle: 'From GitHub Releases of alfinjiji/workpulse',
          children: [
            SettingsRow(
              key: const Key('settings.currentVersion'),
              title: 'Current version · $current',
              subtitle: switch (release) {
                _ when release.isLoading => 'Checking GitHub for a newer version…',
                AsyncError(:final error) =>
                  "Couldn't check: ${error is AppFailure ? error.message : "couldn't reach GitHub"}",
                _ when latest != null => 'Version ${latest.version} is available',
                _ => ["You're up to date", if (lastCheck != null) formatCheckedAt(lastCheck)].join(' · '),
              },
              trailing: OutlinedButton.icon(
                key: const Key('settings.checkNow'),
                onPressed: release.isLoading ? null : () => checkForUpdates(ref, context),
                icon: release.isLoading
                    ? const SizedBox.square(dimension: 12, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.refresh, size: 14),
                label: Text(release.isLoading ? 'Checking…' : 'Check now'),
              ),
            ),
            SettingsRow(
              title: 'Include pre-releases',
              subtitle: 'Nightly builds from main. Less tested.',
              trailing: SettingsSwitch(
                label: 'Include pre-releases',
                value: settings.includePrereleases,
                onChanged: (v) => controller.update((s) => s.copyWith(includePrereleases: v)),
              ),
            ),
          ],
        ),
        if (caps.hasLocalDeploy || caps.hasLocalAgents || caps.hasDocker) ...[
          const SizedBox(height: 18),
          SettingsSection(
            title: 'Preview features',
            subtitle: 'Early features, still being built',
            children: [
              if (caps.hasLocalDeploy)
                SettingsRow(
                  title: 'Pipelines',
                  subtitle: kDemoBuild
                      ? 'Always on in the demo'
                      : 'CI runs and deploys on your own runner hosts. Adds Settings → Pipelines.',
                  trailing: SettingsSwitch(
                    label: 'Pipelines preview',
                    value: ref.watch(pipelinesEnabledProvider),
                    onChanged: kDemoBuild
                        ? null
                        : (v) => controller.update((s) => s.copyWith(pipelinesEnabled: v)),
                  ),
                ),
              if (caps.hasDocker)
                SettingsRow(
                  title: 'Hosted apps',
                  subtitle: 'Install and run apps that stay on, such as a Claude connector.',
                  trailing: SettingsSwitch(
                    label: 'Hosted apps preview',
                    value: settings.hostedAppsEnabled,
                    onChanged: (v) => controller.update((s) => s.copyWith(hostedAppsEnabled: v)),
                  ),
                ),
              if (caps.hasLocalAgents)
                SettingsRow(
                  title: 'Agents (beta)',
                  subtitle:
                      'Engineering agents that turn a chat into an issue, a plan, code and a PR, using your '
                      'Claude Code. Adds Agents, Chats and Settings → Agents.',
                  trailing: SettingsSwitch(
                    label: 'Agents beta',
                    value: settings.agentsEnabled,
                    onChanged: (v) => controller.update((s) => s.copyWith(agentsEnabled: v)),
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: 18),
        SettingsSection(
          title: 'Privacy',
          subtitle: 'Nothing is sent unless you turn it on',
          children: [
            SettingsRow(
              title: 'Send crash reports',
              subtitle:
                  'Files a GitHub issue labelled crash in alfinjiji/workpulse with the error, stack trace and '
                  'recent log lines. Tokens, e-mail addresses and your home path are removed.',
              trailing: SettingsSwitch(
                label: 'Send crash reports',
                value: settings.crashReports,
                onChanged: (v) => controller.update((s) => s.copyWith(crashReports: v)),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
