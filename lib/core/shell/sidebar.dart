import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../platform/capabilities.dart';
import '../providers.dart';
import '../router/routes.dart';
import '../theme/app_theme.dart';
import '../widgets/status_dot.dart';
import '../../features/terminal/presentation/terminal_controller.dart';
import '../../features/update/presentation/update_controller.dart';

/// The screens in the sidebar, in order (Ctrl+1 … Ctrl+9 follow it).
List<AppRoute> sidebarRoutes(Capabilities caps) =>
    AppRoute.values.where((r) => r.inSidebar && (!r.needsDocker || caps.hasDocker)).toList();

/// Left navigation: brand, screens, projects, update card, resource meter
/// and the signed-in account.
class Sidebar extends ConsumerWidget {
  const Sidebar({super.key, required this.location});

  final String location;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final caps = ref.watch(capabilitiesProvider);
    final active = AppRoute.fromLocation(location);
    final openPrs = ref.watch(pullsProvider).value?.where((p) => PrStatusFilter.open.matches(p.state)).length;
    final openTabs = ref.watch(terminalTabsProvider).tabs.length;
    final release = ref.watch(latestReleaseProvider).value;
    final dismissed = ref.watch(dismissedUpdateProvider);
    final showUpdate = release != null && dismissed != release.version;

    final items = sidebarRoutes(caps);

    return Container(
      width: 232,
      decoration: const BoxDecoration(
        color: AppColors.sidebar,
        border: Border(right: BorderSide(color: AppColors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
              children: [
                const _Brand(),
                const SizedBox(height: 18),
                for (final (i, r) in items.indexed)
                  _NavItem(
                    route: r,
                    shortcut: i < 9 ? 'Ctrl+${i + 1}' : null,
                    selected: r == active,
                    trailing: switch (r) {
                      AppRoute.pulls when openPrs != null => Text(
                        '$openPrs',
                        style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                      ),
                      AppRoute.terminal when openTabs > 0 => Text(
                        '$openTabs',
                        style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                      ),
                      AppRoute.settings when release != null => Container(
                        key: const Key('sidebar.settingsDot'),
                        width: 7,
                        height: 7,
                        decoration: const BoxDecoration(color: AppColors.accent, shape: BoxShape.circle),
                      ),
                      _ => null,
                    },
                  ),
                const SizedBox(height: 18),
                const _ProjectList(),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (showUpdate) ...[
                  _UpdateCard(release: release, current: ref.watch(updaterProvider).currentVersion),
                  const SizedBox(height: 10),
                ],
                if (caps.hasDocker) ...[
                  _ResourceMeter(selected: active == AppRoute.usage),
                  const SizedBox(height: 10),
                ],
                const _AccountFooter(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Brand extends StatelessWidget {
  const _Brand();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 8),
    child: Row(
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(color: AppColors.accent, borderRadius: BorderRadius.circular(8)),
          child: const Icon(Icons.monitor_heart_outlined, size: 18, color: AppColors.onAccent),
        ),
        const SizedBox(width: 10),
        const Text(
          'WorkPulse',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, letterSpacing: -0.2),
        ),
      ],
    ),
  );
}

class _NavItem extends StatelessWidget {
  const _NavItem({required this.route, required this.selected, this.shortcut, this.trailing});

  final AppRoute route;
  final String? shortcut;
  final bool selected;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? AppColors.textStrong : AppColors.textNav;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Semantics(
        selected: selected,
        button: true,
        child: Material(
          color: selected ? AppColors.navActive : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadii.md),
          child: InkWell(
            key: Key('nav.${route.name}'),
            borderRadius: BorderRadius.circular(AppRadii.md),
            onTap: () => context.go(route.path),
            child: Tooltip(
              message: shortcut == null ? route.label : '${route.label} · $shortcut',
              waitDuration: const Duration(milliseconds: 800),
              excludeFromSemantics: true,
              child: SizedBox(
                height: 34,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(
                    children: [
                      Icon(route.icon, size: 16, color: fg),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          route.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: fg),
                        ),
                      ),
                      ?trailing,
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ProjectList extends ConsumerWidget {
  const _ProjectList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final projects = ref.watch(projectsProvider).value ?? const <Project>[];
    final selected = ref.watch(selectedProjectProvider);
    final state = ref.watch(switchStateProvider).value;
    final runningId = state is SwitchActive ? state.project.id : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(10, 0, 10, 6),
          child: Text(
            'PROJECTS',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: .9,
              color: AppColors.textFaint,
            ),
          ),
        ),
        for (final p in projects)
          Material(
            color: p.id == selected ? const Color(0xFF141A23) : Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadii.md),
            child: InkWell(
              key: Key('project.${p.id}'),
              borderRadius: BorderRadius.circular(AppRadii.md),
              onTap: () {
                ref.read(selectedProjectProvider.notifier).select(p.id);
                context.go(AppRoute.board.path);
              },
              child: SizedBox(
                height: 30,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(
                    children: [
                      StatusDot(p.id == runningId ? AppColors.success : AppColors.idle),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          p.name,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: p.id == selected ? AppColors.text : AppColors.textSecondary,
                          ),
                        ),
                      ),
                      if (p.id == runningId)
                        const Text('running', style: TextStyle(fontSize: 11, color: AppColors.success)),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _UpdateCard extends ConsumerWidget {
  const _UpdateCard({required this.release, required this.current});

  final Release release;
  final String current;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(updateControllerProvider);
    final mine = progress.version == release.version;
    final installed = mine && progress.step == UpdateStep.installed;
    final downloading = mine && progress.step == UpdateStep.downloading;
    return Container(
      key: const Key('sidebar.updateCard'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF121A2B),
        border: Border.all(color: const Color(0xFF2B3D66)),
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      child: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'UPDATE',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: .9,
                  color: AppColors.accentSoft,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                installed
                    ? 'Version ${release.version} is installed. Restart to use it.'
                    : downloading
                    ? 'Downloading ${release.version}… ${(progress.progress * 100).round()}%'
                    : 'Version ${release.version} is available. You have $current.',
                style: const TextStyle(fontSize: 13, height: 1.4),
              ),
              const SizedBox(height: 8),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.accentSoft,
                      minimumSize: const Size(0, 30),
                      shape: const StadiumBorder(),
                      textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                    onPressed: installed
                        ? ref.read(updateControllerProvider.notifier).restart
                        : () => context.go(AppRoute.update.path),
                    child: Text(installed ? 'Restart now' : 'Install'),
                  ),
                  const SizedBox(width: 4),
                  TextButton(
                    onPressed: () => context.go(AppRoute.update.path),
                    child: const Text("What's new", style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ],
          ),
          Positioned(
            top: -6,
            right: -6,
            child: IconButton(
              tooltip: 'Dismiss update',
              iconSize: 12,
              visualDensity: VisualDensity.compact,
              color: AppColors.textFaint,
              onPressed: () => ref.read(dismissedUpdateProvider.notifier).dismiss(release.version),
              icon: const Icon(Icons.close),
            ),
          ),
        ],
      ),
    );
  }
}

class _ResourceMeter extends ConsumerWidget {
  const _ResourceMeter({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(resourcesProvider).value;
    return Semantics(
      button: true,
      label: 'Resource usage details',
      child: Material(
        color: selected ? AppColors.navActive : const Color(0xFF121821),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
          side: const BorderSide(color: Color(0xFF22303A)),
        ),
        child: InkWell(
          key: const Key('sidebar.resources'),
          borderRadius: BorderRadius.circular(AppRadii.lg),
          onTap: () => context.go(AppRoute.usage.path),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Row(
                  children: [
                    Text(
                      'RESOURCES',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        letterSpacing: .7,
                        color: AppColors.textFaint,
                      ),
                    ),
                    Spacer(),
                    Flexible(
                      child: Text(
                        'Details →',
                        maxLines: 1,
                        overflow: TextOverflow.clip,
                        style: TextStyle(fontSize: 11, color: AppColors.accentSoft),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 9),
                _MeterRow(
                  label: 'RAM',
                  value: s == null
                      ? '–'
                      : '${formatBytes(s.memUsed)} / ${formatBytes(s.memTotal, decimals: 0)}',
                  docker: s?.memDockerFraction ?? 0,
                  other: s?.memOtherFraction ?? 0,
                ),
                const SizedBox(height: 9),
                _MeterRow(
                  label: 'Disk',
                  value: s == null
                      ? '–'
                      : '${formatBytes(s.diskUsed, decimals: 0)} / ${formatBytes(s.diskTotal, decimals: 0)}',
                  docker: s?.diskDockerFraction ?? 0,
                  other: s?.diskOtherFraction ?? 0,
                ),
                const SizedBox(height: 9),
                const Row(
                  children: [
                    _Legend(color: AppColors.accent, label: 'Docker'),
                    SizedBox(width: 12),
                    _Legend(color: AppColors.idle, label: 'Other'),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MeterRow extends StatelessWidget {
  const _MeterRow({required this.label, required this.value, required this.docker, required this.other});

  final String label;
  final String value;
  final double docker;
  final double other;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Text(label, style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ),
        ],
      ),
      const SizedBox(height: 6),
      ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: SizedBox(
          height: 6,
          child: LayoutBuilder(
            builder: (context, c) => Stack(
              children: [
                Container(color: const Color(0xFF222A36)),
                Row(
                  children: [
                    Container(width: c.maxWidth * docker.clamp(0, 1), color: AppColors.accent),
                    Container(
                      width: c.maxWidth * other.clamp(0, 1 - docker.clamp(0, 1)),
                      color: AppColors.idle,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ],
  );
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
      ),
      const SizedBox(width: 5),
      Text(label, style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
    ],
  );
}

class _AccountFooter extends ConsumerWidget {
  const _AccountFooter();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(accountProvider).value;
    return Container(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 14,
            backgroundColor: AppColors.avatar,
            child: Text(
              account?.initials ?? '?',
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFFCFD7E3)),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  account?.login ?? 'Not signed in',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                const Text('GitHub', style: TextStyle(fontSize: 11, color: AppColors.textMuted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
