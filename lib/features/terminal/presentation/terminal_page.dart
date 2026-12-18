import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/layout/phone_scope.dart';
import 'phone_terminal.dart';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';
import 'package:xterm/xterm.dart' as xt;

import '../../../core/app_settings.dart';
import '../../../core/folder_picker.dart';
import '../../../core/project_colors.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/status_dot.dart';
import '../../docker/presentation/add_project_dialog.dart';
import '../../docker/presentation/container_role_icon.dart';
import '../../servers/presentation/add_server_dialog.dart';
import '../../servers/presentation/connect_server.dart';
import '../../servers/presentation/server_menu.dart';
import 'terminal_controller.dart';

const terminalTheme = xt.TerminalTheme(
  cursor: Color(0xFFE6EAF0),
  selection: Color(0x665B8CFF),
  foreground: Color(0xFFD7DEE8),
  background: Color(0xFF0A0D12),
  black: Color(0xFF0E1116),
  red: Color(0xFFF25F6B),
  green: Color(0xFF34C98B),
  yellow: Color(0xFFF2B33D),
  blue: Color(0xFF5B8CFF),
  magenta: Color(0xFFA78BFA),
  cyan: Color(0xFF56C8D8),
  white: Color(0xFFD7DEE8),
  brightBlack: Color(0xFF4A5465),
  brightRed: Color(0xFFF7A1A9),
  brightGreen: Color(0xFF8FE3BC),
  brightYellow: Color(0xFFF2C86B),
  brightBlue: Color(0xFF9DB8FF),
  brightMagenta: Color(0xFFC4B5FD),
  brightCyan: Color(0xFF8BE0EA),
  brightWhite: Color(0xFFFFFFFF),
  searchHitBackground: Color(0xFFF2B33D),
  searchHitBackgroundCurrent: Color(0xFFF28C3D),
  searchHitForeground: Color(0xFF0B0E13),
);

/// Green for local, blue for container, red for prod.
Color tabColor(TerminalTab t) => switch (t.kind) {
  TerminalKind.host => AppColors.success,
  TerminalKind.container => AppColors.accent,
  TerminalKind.ssh => t.isProd ? AppColors.danger : AppColors.warning,
};

/// Copy and paste without stealing Ctrl+V / Ctrl+A from the shell.
final terminalShortcuts = <ShortcutActivator, Intent>{
  const SingleActivator(LogicalKeyboardKey.keyC, control: true, shift: true): CopySelectionTextIntent.copy,
  const SingleActivator(LogicalKeyboardKey.keyV, control: true, shift: true): const PasteTextIntent(
    SelectionChangedCause.keyboard,
  ),
  const SingleActivator(LogicalKeyboardKey.insert, shift: true): const PasteTextIntent(
    SelectionChangedCause.keyboard,
  ),
};

class _NewTabIntent extends Intent {
  const _NewTabIntent();
}

class _CloseTabIntent extends Intent {
  const _CloseTabIntent();
}

class _NextTabIntent extends Intent {
  const _NextTabIntent();
}

const _tabShortcuts = <ShortcutActivator, Intent>{
  SingleActivator(LogicalKeyboardKey.keyT, control: true, shift: true): _NewTabIntent(),
  SingleActivator(LogicalKeyboardKey.keyW, control: true, shift: true): _CloseTabIntent(),
  SingleActivator(LogicalKeyboardKey.tab, control: true): _NextTabIntent(),
  SingleActivator(LogicalKeyboardKey.pageDown, control: true): _NextTabIntent(),
};

class TerminalPage extends ConsumerWidget {
  const TerminalPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (isPhone(context)) return const PhoneTerminal();
    final tabs = ref.watch(terminalTabsProvider);
    final active = tabs.active;
    final controller = ref.read(terminalTabsProvider.notifier);
    // Ctrl+Shift+T new host shell, Ctrl+Shift+W close, Ctrl+Tab / Ctrl+PgDn next.
    return Shortcuts(
      shortcuts: _tabShortcuts,
      child: Actions(
        actions: {
          _NewTabIntent: CallbackAction<_NewTabIntent>(
            onInvoke: (_) {
              if (!ref.read(capabilitiesProvider).hasPty) return null;
              final id = ref.read(selectedProjectProvider);
              final p = ref.read(localProjectsProvider).where((p) => p.id == id).firstOrNull;
              if (p != null && p.localPath == null) return _setFolder(context, p);
              return controller.openHost(p ?? const Project(id: '', name: 'home'));
            },
          ),
          _CloseTabIntent: CallbackAction<_CloseTabIntent>(
            onInvoke: (_) => active == null ? null : controller.close(active.id),
          ),
          _NextTabIntent: CallbackAction<_NextTabIntent>(onInvoke: (_) => controller.next()),
        },
        child: _layout(tabs, active),
      ),
    );
  }

  Widget _layout(TerminalTabsState tabs, TerminalTab? active) {
    return LayoutBuilder(
      builder: (context, c) => Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _TabStrip(state: tabs),
                if (active == null)
                  const Expanded(child: _EmptyState())
                else ...[
                  if (active.server != null) _SshBanner(tab: active),
                  Expanded(
                    child: Container(
                      key: Key('terminal.view.${active.id}'),
                      color: terminalTheme.background,
                      padding: const EdgeInsets.all(12),
                      child: xt.TerminalView(
                        active.terminal,
                        key: ValueKey(active.id),
                        theme: terminalTheme,
                        autofocus: true,
                        // The focused terminal sees keys first, so it handles the tab keys too.
                        shortcuts: {...terminalShortcuts, ..._tabShortcuts},
                        textStyle: const xt.TerminalStyle(fontFamily: AppFonts.mono, fontSize: 13),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (c.maxWidth >= 860) const SizedBox(width: 280, child: _SidePanel()),
        ],
      ),
    );
  }
}

class _TabStrip extends ConsumerWidget {
  const _TabStrip({required this.state});

  final TerminalTabsState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(terminalTabsProvider.notifier);
    final active = state.active;
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: const BoxDecoration(
        color: AppColors.sidebar,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final t in state.tabs)
                  Semantics(
                    selected: t == active,
                    button: true,
                    label: '${t.title} session',
                    child: InkWell(
                      key: Key('terminal.tab.${t.id}'),
                      onTap: () => controller.activate(t.id),
                      child: Container(
                        padding: const EdgeInsets.only(left: 12, right: 4),
                        margin: const EdgeInsets.only(top: 6),
                        decoration: BoxDecoration(
                          color: t == active
                              ? (t.isProd ? const Color(0xFF2A1215) : AppColors.background)
                              : null,
                          borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
                          border: t == active ? Border(top: BorderSide(color: tabColor(t), width: 2)) : null,
                        ),
                        child: Row(
                          children: [
                            StatusDot(t.status == TabStatus.closed ? AppColors.idle : tabColor(t)),
                            const SizedBox(width: 8),
                            Text(
                              t.title,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: t.isProd ? FontWeight.w700 : FontWeight.w500,
                                color: t.isProd
                                    ? AppColors.prodText
                                    : (t == active ? AppColors.text : AppColors.textNav),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Close ${t.title}',
                              iconSize: 13,
                              visualDensity: VisualDensity.compact,
                              color: AppColors.textFaint,
                              onPressed: () => controller.close(t.id),
                              icon: const Icon(Icons.close),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          // Only shells on this machine start from here; SSH starts from a server.
          if (ref.watch(capabilitiesProvider).hasPty) const _NewSessionButton(),
        ],
      ),
    );
  }
}

class _NewSessionButton extends ConsumerWidget {
  const _NewSessionButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final projects = ref.watch(localProjectsProvider);
    // Every project, the selected one first, so a shell can be opened in any
    // project without switching to it.
    final selected = ref.watch(selectedProjectProvider);
    final all = ProjectGroup.of(projects);
    final groups = [...all.where((g) => g.contains(selected)), ...all.where((g) => !g.contains(selected))];
    final state = ref.watch(switchStateProvider).value;
    final stack = state is SwitchActive ? state.stack : const <Project>[];
    final containers = [
      for (final n in stack.expand((p) => p.composeProjects))
        ...?ref.watch(containersProvider(n)).value?.where((c) => c.isRunning),
    ];
    final controller = ref.read(terminalTabsProvider.notifier);
    PopupMenuEntry<VoidCallback> header(Widget child) => PopupMenuItem(
      enabled: false,
      height: 28,
      child: DefaultTextStyle.merge(style: _menuHeader, child: child),
    );

    return PopupMenuButton<VoidCallback>(
      key: const Key('terminal.new'),
      tooltip: 'New session',
      color: AppColors.surface,
      icon: const Icon(Icons.add, size: 18, color: AppColors.textSecondary),
      onSelected: (open) => open(),
      itemBuilder: (_) => [
        for (final (i, g) in groups.indexed) ...[
          if (i > 0) const PopupMenuDivider(height: 8),
          header(
            Row(
              children: [
                ProjectSwatch(g.members.first.id),
                const SizedBox(width: 8),
                Text(g.name.toUpperCase()),
              ],
            ),
          ),
          for (final p in g.members) ...[
            if (p.localPath == null)
              PopupMenuItem(
                key: Key('terminal.new.${p.id}'),
                value: () => _setFolder(context, p),
                child: Text(
                  'Set folder…${g.isCombined ? ' · ${p.name}' : ''}',
                  style: const TextStyle(fontSize: 13),
                ),
              )
            else
              PopupMenuItem(
                key: Key('terminal.new.${p.id}'),
                value: () => controller.openHost(p),
                child: Text(
                  'Host shell · ${g.isCombined ? '${p.name} · ' : ''}${tildePath(p.localPath!)}',
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            for (final s in p.stacks.where((s) => s.dir != p.localPath))
              PopupMenuItem(
                key: Key('terminal.new.${p.id}.${s.label}'),
                value: () => controller.openHost(p, dir: s.dir),
                child: Text(
                  'Host shell · ${g.isCombined ? '${p.name} · ' : ''}${s.label}',
                  style: const TextStyle(fontSize: 13),
                ),
              ),
          ],
        ],
        if (containers.isNotEmpty) ...[
          const PopupMenuDivider(height: 8),
          header(const Text('RUNNING CONTAINERS')),
        ],
        for (final c in containers)
          PopupMenuItem(
            value: () => controller.openContainer(c),
            child: Text('Container · ${c.name}', style: const TextStyle(fontSize: 13)),
          ),
      ],
    );
  }
}

/// Asks for the folder of a project that has none on this machine.
Future<void> _setFolder(BuildContext context, Project project) => showDialog<bool>(
  context: context,
  builder: (_) => AddProjectDialog(projectId: project.id),
);

const _menuHeader = TextStyle(
  fontSize: 11,
  fontWeight: FontWeight.w600,
  letterSpacing: .8,
  color: AppColors.textFaint,
);

class _SshBanner extends ConsumerWidget {
  const _SshBanner({required this.tab});

  final TerminalTab tab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = tab.server!;
    final prod = s.isProd;
    final fg = prod ? AppColors.prodText : AppColors.textSecondary;
    return Container(
      key: const Key('terminal.sshBanner'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: prod ? AppColors.prodBg : AppColors.surface,
        border: Border(
          bottom: BorderSide(color: prod ? AppColors.danger : AppColors.border, width: prod ? 2 : 1),
        ),
      ),
      child: Semantics(
        liveRegion: true,
        child: Row(
          children: [
            Icon(prod ? Icons.warning_amber_rounded : Icons.dns_outlined, size: 18, color: fg),
            const SizedBox(width: 10),
            if (prod) ...[
              Text(
                'PRODUCTION',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1, color: fg),
              ),
              const SizedBox(width: 12),
            ],
            Text('${s.user}@${s.host}:${s.port}', style: AppText.mono.copyWith(fontSize: 13, color: fg)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                [
                  s.authKind == SshAuthKind.key ? 'SSH key' : 'Password',
                  if (s.hostKeyFingerprint != null) 'host key verified',
                  if (tab.connectionLost)
                    'connection lost'
                  else if (tab.status == TabStatus.closed)
                    'disconnected',
                  if (prod && ref.watch(appSettingsProvider.select((s) => s.prodReadOnlyReminder)))
                    'read-only by default: no deploys or writes from here',
                ].join(' · '),
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: fg),
              ),
            ),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                backgroundColor: Colors.transparent,
                foregroundColor: fg,
                side: BorderSide(color: prod ? AppColors.danger : AppColors.borderStrong),
                minimumSize: const Size(0, 30),
              ),
              onPressed: () => ref.read(terminalTabsProvider.notifier).close(tab.id),
              child: Text(tab.isLive ? 'Disconnect' : 'Close'),
            ),
            if (tab.connectionLost && !tab.isLive) ...[
              const SizedBox(width: 8),
              FilledButton(
                key: const Key('terminal.reconnect'),
                style: FilledButton.styleFrom(
                  backgroundColor: prod ? AppColors.danger : AppColors.accent,
                  minimumSize: const Size(0, 30),
                ),
                onPressed: () => ref.read(terminalTabsProvider.notifier).reconnect(tab.id),
                child: const Text('Reconnect'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends ConsumerWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasPty = ref.watch(capabilitiesProvider).hasPty;
    final projects = ref.watch(localProjectsProvider);
    final members =
        ProjectGroup.find(projects, ref.watch(selectedProjectProvider))?.members ?? const <Project>[];
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.terminal, size: 40, color: AppColors.textFaint),
          const SizedBox(height: 12),
          const Text('No sessions open', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text(
            hasPty
                ? 'Open a host shell, a container shell, or connect to a server.'
                : 'Connect to a server from Settings → Servers.',
            style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.center,
            children: [
              for (final p in hasPty ? members : const <Project>[])
                FilledButton.icon(
                  key: Key('terminal.host.${p.id}'),
                  onPressed: () => p.localPath == null
                      ? _setFolder(context, p)
                      : ref.read(terminalTabsProvider.notifier).openHost(p),
                  icon: Icon(p.localPath == null ? Icons.folder_outlined : Icons.terminal, size: 16),
                  label: Text(p.localPath == null ? 'Set folder for ${p.name}…' : 'Host shell in ${p.name}'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SidePanel extends ConsumerWidget {
  const _SidePanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final projectId = ref.watch(selectedProjectProvider);
    // Servers of every repo in the selected (possibly combined) project.
    final ids = {
      projectId,
      ...?ProjectGroup.find(
        ref.watch(projectsProvider).value ?? const <Project>[],
        projectId,
      )?.members.map((p) => p.id),
    };
    final servers = (ref.watch(serversProvider).value ?? const <ServerProfile>[])
        .where((s) => ids.contains(s.projectId))
        .toList();
    final tabs = ref.watch(terminalTabsProvider);
    final controller = ref.read(terminalTabsProvider.notifier);
    final state = ref.watch(switchStateProvider).value;
    final stack = state is SwitchActive ? state.stack : const <Project>[];
    final containers = [
      for (final n in stack.expand((p) => p.composeProjects)) ...?ref.watch(containersProvider(n)).value,
    ];

    Widget title(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
      child: Text(t.toUpperCase(), style: AppText.overline),
    );

    return Container(
      decoration: const BoxDecoration(
        color: AppColors.sidebar,
        border: Border(left: BorderSide(color: AppColors.border)),
      ),
      child: ListView(
        children: [
          title('$projectId servers'),
          if (servers.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                'No servers for this project yet.',
                style: TextStyle(fontSize: 13, color: AppColors.textFaint),
              ),
            ),
          for (final s in servers)
            Padding(
              key: Key('server.${s.id}'),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Row(
                children: [
                  StatusDot(s.isProd ? AppColors.danger : AppColors.warning),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${s.isProd ? 'Prod' : s.env.name[0].toUpperCase() + s.env.name.substring(1)} · ${s.name}',
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                        Text(
                          '${s.authKind == SshAuthKind.key ? 'SSH key' : 'Password'}${controller.isConnected(s) ? ' · connected' : ''}',
                          style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                        ),
                      ],
                    ),
                  ),
                  if (!tabs.tabs.any((t) => t.server?.id == s.id && t.status != TabStatus.closed))
                    TextButton(onPressed: () => connectServer(context, ref, s), child: const Text('Connect')),
                  ServerMenu(s),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: TextButton(
              onPressed: () => showDialog<ServerProfile>(
                context: context,
                builder: (_) => AddServerDialog(projectId: projectId),
              ),
              child: const Text('+ Add server'),
            ),
          ),
          if (ref.watch(capabilitiesProvider).hasDocker) ...[
            title('Local containers'),
            if (containers.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  'No project is running.',
                  style: TextStyle(fontSize: 13, color: AppColors.textFaint),
                ),
              ),
            for (final c in containers)
              Padding(
                padding: const EdgeInsets.only(left: 16, right: 8),
                child: Row(
                  children: [
                    Icon(containerRoleIcon(ContainerRole.of(c)), size: 15, color: AppColors.accentSoft),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '${c.service}-1',
                        style: AppText.mono.copyWith(fontSize: 13, color: AppColors.text),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Open shell in ${c.service}-1',
                      iconSize: 16,
                      color: AppColors.textSecondary,
                      onPressed: c.isRunning ? () => controller.openContainer(c) : null,
                      icon: const Icon(Icons.terminal),
                    ),
                    IconButton(
                      tooltip: 'Restart ${c.service}-1',
                      iconSize: 16,
                      color: AppColors.textSecondary,
                      onPressed: () async {
                        final f = await controller.restartContainer(c);
                        if (f != null && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(f.message)));
                        }
                      },
                      icon: const Icon(Icons.restart_alt),
                    ),
                  ],
                ),
              ),
          ],
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'Before a prod session opens, WorkPulse asks you to confirm. The prod tab stays red.',
              style: TextStyle(fontSize: 12, height: 1.5, color: AppColors.textFaint),
            ),
          ),
        ],
      ),
    );
  }
}
