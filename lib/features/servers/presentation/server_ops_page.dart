import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/project_colors.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../usage/presentation/system_widgets.dart';
import 'add_server_dialog.dart';
import 'connect_server.dart';
import 'server_action_dialog.dart';
import 'server_ops_controller.dart';

/// Servers: live health of every linked server (agentless, over SSH) and the
/// tools to free disk and memory on them. `/fleet?server=<id>` opens one.
class ServerOpsPage extends ConsumerWidget {
  const ServerOpsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final servers = ref.watch(serversProvider);
    final list = [...servers.value ?? const <ServerProfile>[]]
      ..sort((a, b) {
        final env = b.env.index.compareTo(a.env.index);
        return env != 0 ? env : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    final asked = GoRouterState.of(context).uri.queryParameters['server'];
    final picked = ref.watch(selectedServerProvider) ?? asked;
    final selected = list.where((s) => s.id == picked).firstOrNull ?? list.firstOrNull;

    if (servers.isLoading && !servers.hasValue) return const Center(child: CircularProgressIndicator());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PageHeader(servers: list),
        Expanded(
          child: list.isEmpty
              ? const _Empty()
              : LayoutBuilder(
                  builder: (context, c) {
                    final wide = c.maxWidth >= 900;
                    final detail = selected == null
                        ? const SizedBox.shrink()
                        : _ServerDetail(key: ValueKey(selected.id), server: selected);
                    if (!wide) {
                      return picked == null
                          ? _FleetList(servers: list, selectedId: null)
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                TextButton.icon(
                                  key: const Key('serverOps.back'),
                                  onPressed: () => ref.read(selectedServerProvider.notifier).select(null),
                                  icon: const Icon(Icons.arrow_back, size: 16),
                                  label: const Text('All servers'),
                                ),
                                Expanded(child: detail),
                              ],
                            );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: 330,
                          child: _FleetList(servers: list, selectedId: selected?.id),
                        ),
                        const VerticalDivider(width: 1),
                        Expanded(child: detail),
                      ],
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _PageHeader extends ConsumerWidget {
  const _PageHeader({required this.servers});

  final List<ServerProfile> servers;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final health = [for (final s in servers) ref.watch(serverHealthProvider(s.id))];
    final online = health.where((h) => h.reachable).length;
    final attention = health
        .where((h) => (h.level?.index ?? 0) > 0 || (h.error != null && h.stats == null))
        .length;
    final reclaim = health.fold<int>(0, (a, h) => a + (h.stats?.dockerReclaimable ?? 0));
    final every = ref.watch(serverPollIntervalProvider);
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 16),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Servers', style: AppText.pageTitle),
                    SizedBox(height: 4),
                    Text(
                      'Live health of your linked servers over SSH: nothing is installed on them',
                      style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                    ),
                  ],
                ),
              ),
              if (every > Duration.zero)
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: const BoxDecoration(color: AppColors.success, shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Live · every ${every.inSeconds}s',
                        style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                      ),
                    ],
                  ),
                ),
              OutlinedButton.icon(
                key: const Key('serverOps.add'),
                onPressed: () => showDialog<ServerProfile>(
                  context: context,
                  builder: (_) => AddServerDialog(projectId: ref.read(selectedProjectProvider)),
                ),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add server'),
              ),
            ],
          ),
          if (servers.isNotEmpty) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                _Kpi(
                  key: const Key('serverOps.kpi.online'),
                  label: 'Reachable',
                  value: '$online',
                  suffix: '/ ${servers.length}',
                  color: online < servers.length ? AppColors.warning : null,
                ),
                const SizedBox(width: 12),
                _Kpi(
                  key: const Key('serverOps.kpi.attention'),
                  label: 'Need attention',
                  value: '$attention',
                  color: attention > 0 ? AppColors.danger : null,
                ),
                const SizedBox(width: 12),
                _Kpi(
                  key: const Key('serverOps.kpi.reclaim'),
                  label: 'Docker space to reclaim',
                  value: reclaim == 0 ? '—' : formatBytes(reclaim),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _Kpi extends StatelessWidget {
  const _Kpi({super.key, required this.label, required this.value, this.suffix, this.color});

  final String label;
  final String value;
  final String? suffix;
  final Color? color;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: AppColors.column,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
          const SizedBox(height: 2),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: value,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: color ?? AppColors.textStrong,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (suffix case final s?)
                  TextSpan(
                    text: '  $s',
                    style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _Empty extends ConsumerWidget {
  const _Empty();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.dns_outlined, size: 36, color: AppColors.textFaint),
          const SizedBox(height: 12),
          const Text('No servers yet', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          const Text(
            'Add a server with its SSH key or password (kept in the vault). Its CPU, memory, disk and '
            'containers show up here.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: AppColors.textMuted),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            key: const Key('serverOps.empty.add'),
            onPressed: () => showDialog<ServerProfile>(
              context: context,
              builder: (_) => AddServerDialog(projectId: ref.read(selectedProjectProvider)),
            ),
            icon: const Icon(Icons.add, size: 16),
            label: const Text('Add server'),
          ),
        ],
      ),
    ),
  );
}

// --- Fleet list ----------------------------------------------------------------

class _FleetList extends ConsumerWidget {
  const _FleetList({required this.servers, required this.selectedId});

  final List<ServerProfile> servers;
  final String? selectedId;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ListView.separated(
    key: const Key('serverOps.list'),
    padding: const EdgeInsets.all(12),
    itemCount: servers.length,
    separatorBuilder: (_, _) => const SizedBox(height: 8),
    itemBuilder: (context, i) => _FleetCard(server: servers[i], selected: servers[i].id == selectedId),
  );
}

(Color, String) _levelLook(ServerHealth h) {
  if (h.stats == null && h.error != null) return (AppColors.danger, 'Unreachable');
  if (h.stats == null) return (AppColors.textFaint, 'Checking…');
  if (h.error != null) return (AppColors.warning, 'Stale');
  return switch (h.level!) {
    ServerHealthLevel.ok => (AppColors.success, 'Healthy'),
    ServerHealthLevel.warning => (AppColors.warning, 'Warning'),
    ServerHealthLevel.critical => (AppColors.danger, 'Critical'),
  };
}

class _FleetCard extends ConsumerWidget {
  const _FleetCard({required this.server, required this.selected});

  final ServerProfile server;
  final bool selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = ref.watch(serverHealthProvider(server.id));
    final s = h.stats;
    final (color, label) = _levelLook(h);
    Widget meter(String name, double? v) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            v == null ? '$name —' : '$name ${(v * 100).round()}%',
            style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
          ),
          const SizedBox(height: 3),
          MeterBar(v ?? 0, height: 4, color: v == null ? AppColors.borderStrong : null),
        ],
      ),
    );
    return Material(
      color: selected ? AppColors.navActive : AppColors.column,
      borderRadius: BorderRadius.circular(AppRadii.xl),
      child: InkWell(
        key: Key('serverOps.card.${server.id}'),
        borderRadius: BorderRadius.circular(AppRadii.xl),
        onTap: () => ref.read(selectedServerProvider.notifier).select(server.id),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadii.xl),
            border: Border.all(color: selected ? AppColors.accent : AppColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Tooltip(
                    message: label,
                    child: Container(
                      key: Key('serverOps.card.${server.id}.status'),
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      server.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                  _EnvBadge(server.env),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  ProjectSwatch(server.projectId),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      server.host,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.mono.copyWith(fontSize: 11, color: AppColors.textFaint),
                    ),
                  ),
                  Text(label, style: TextStyle(fontSize: 11, color: color)),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  meter('CPU', s?.cpuPercent == null ? null : s!.cpuPercent! / 100),
                  const SizedBox(width: 10),
                  meter('Mem', s == null || s.memTotal == 0 ? null : s.memPercent / 100),
                  const SizedBox(width: 10),
                  meter('Disk', s == null || s.diskTotal == 0 ? null : s.diskPercent / 100),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EnvBadge extends StatelessWidget {
  const _EnvBadge(this.env);

  final VaultEnv env;

  @override
  Widget build(BuildContext context) {
    final (fg, bg) = switch (env) {
      VaultEnv.prod => (AppColors.prodText, AppColors.prodBg),
      VaultEnv.staging => (const Color(0xFFF2C86B), const Color(0xFF2A2212)),
      VaultEnv.dev => (AppColors.textMuted, AppColors.input),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(AppRadii.sm)),
      child: Text(
        env.name.toUpperCase(),
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: .6, color: fg),
      ),
    );
  }
}

// --- Detail ----------------------------------------------------------------------

class _ServerDetail extends ConsumerWidget {
  const _ServerDetail({super.key, required this.server});

  final ServerProfile server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = ref.watch(serverHealthProvider(server.id));
    final s = h.stats;
    final ctrl = ref.read(serverHealthProvider(server.id).notifier);
    return ListView(
      key: Key('serverOps.detail.${server.id}'),
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 32),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          server.name,
                          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 10),
                      _EnvBadge(server.env),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${server.user}@${server.host}:${server.port}',
                    style: AppText.mono.copyWith(fontSize: 12, color: AppColors.textMuted),
                  ),
                  if (s != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      [?s.os, ?s.kernel, if (s.uptime case final u?) 'up ${_uptime(u)}'].join(' · '),
                      key: const Key('serverOps.detail.os'),
                      style: const TextStyle(fontSize: 12, color: AppColors.textFaint),
                    ),
                  ],
                ],
              ),
            ),
            IconButton(
              key: const Key('serverOps.refresh'),
              tooltip: 'Refresh now',
              onPressed: h.loading ? null : ctrl.refresh,
              icon: h.loading
                  ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.refresh, size: 18),
            ),
            const SizedBox(width: 4),
            OutlinedButton.icon(
              key: const Key('serverOps.shell'),
              onPressed: () => connectServer(context, ref, server),
              icon: const Icon(Icons.terminal, size: 16),
              label: const Text('Open shell'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (h.error case final e?) ...[
          _Callout(
            key: const Key('serverOps.error'),
            color: AppColors.danger,
            icon: Icons.cloud_off_outlined,
            text: s == null
                ? "Couldn't reach ${server.name}: ${e.message}"
                : 'The last refresh failed (${e.message}); showing the previous reading.',
            action: TextButton(onPressed: ctrl.refresh, child: const Text('Retry')),
          ),
          const SizedBox(height: 12),
        ],
        if (s == null && h.error == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 48),
            child: Center(child: CircularProgressIndicator()),
          ),
        if (s != null) ...[
          for (final issue in healthIssues(s))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _Callout(
                color: issue.level == ServerHealthLevel.critical ? AppColors.danger : AppColors.warning,
                icon: Icons.warning_amber_rounded,
                text: issue.message,
              ),
            ),
          _Metrics(stats: s, cpu: h.cpu, mem: h.mem),
          const SizedBox(height: 16),
          _Cleanup(server: server, health: h),
          if (s.hasDocker) ...[const SizedBox(height: 16), _Containers(server: server, health: h)],
        ],
      ],
    );
  }
}

String _uptime(Duration d) => d.inDays > 0
    ? '${d.inDays}d ${d.inHours % 24}h'
    : d.inHours > 0
    ? '${d.inHours}h ${d.inMinutes % 60}m'
    : '${d.inMinutes}m';

class _Callout extends StatelessWidget {
  const _Callout({super.key, required this.color, required this.icon, required this.text, this.action});

  final Color color;
  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .1),
      borderRadius: BorderRadius.circular(AppRadii.lg),
      border: Border.all(color: color.withValues(alpha: .45)),
    ),
    child: Row(
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 10),
        Expanded(
          child: Text(text, style: const TextStyle(fontSize: 13, color: AppColors.textBody)),
        ),
        ?action,
      ],
    ),
  );
}

class _Metrics extends StatelessWidget {
  const _Metrics({required this.stats, required this.cpu, required this.mem});

  final ServerStats stats;
  final List<double> cpu;
  final List<double> mem;

  @override
  Widget build(BuildContext context) {
    final s = stats;
    Widget tile(
      String key,
      String title,
      String value,
      String note, {
      double? meter,
      List<double>? spark,
      String? tooltip,
    }) => Tooltip(
      message: tooltip ?? '',
      child: Container(
        key: Key('serverOps.metric.$key'),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.column,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
            const SizedBox(height: 4),
            Text(
              value,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 2),
            Text(
              note,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11.5, color: AppColors.textFaint),
            ),
            const SizedBox(height: 8),
            if (spark != null && spark.length > 1)
              Sparkline(spark, color: loadColor(spark.last))
            else if (meter != null)
              SizedBox(
                height: 26,
                child: Align(alignment: Alignment.bottomLeft, child: MeterBar(meter)),
              )
            else
              const SizedBox(height: 26),
          ],
        ),
      ),
    );
    final load = s.loadPerCore;
    return BoxGrid(
      minWidth: 200,
      children: [
        tile(
          'cpu',
          'CPU',
          s.cpuPercent == null ? '—' : '${s.cpuPercent!.round()}%',
          s.cpus == null ? 'measuring…' : '${s.cpus} cores',
          meter: s.cpuPercent == null ? null : s.cpuPercent! / 100,
          spark: cpu,
        ),
        tile(
          'memory',
          'Memory',
          s.memTotal == 0 ? '—' : '${s.memPercent.round()}%',
          s.memTotal == 0 ? 'unknown' : '${formatBytes(s.memUsed)} of ${formatBytes(s.memTotal)}',
          tooltip: s.swapTotal > 0
              ? 'Swap: ${formatBytes(s.swapUsed)} of ${formatBytes(s.swapTotal)} used'
              : null,
          meter: s.memTotal == 0 ? null : s.memPercent / 100,
          spark: mem,
        ),
        tile(
          'disk',
          'Disk (/)',
          s.diskTotal == 0 ? '—' : '${s.diskPercent.round()}%',
          s.diskTotal == 0
              ? 'unknown'
              : '${formatBytes(s.diskAvailable)} free of ${formatBytes(s.diskTotal)}',
          meter: s.diskTotal == 0 ? null : s.diskPercent / 100,
        ),
        tile(
          'load',
          'Load',
          s.load1 == null ? '—' : s.load1!.toStringAsFixed(2),
          s.load5 == null ? '' : '5m ${s.load5!.toStringAsFixed(2)} · 15m ${s.load15!.toStringAsFixed(2)}',
          meter: load == null ? null : (load / 2).clamp(0, 1).toDouble(),
        ),
      ],
    );
  }
}

// --- Cleanup -------------------------------------------------------------------

/// Runs [action] on [server] after asking; reports what it freed.
Future<void> runServerAction(
  BuildContext context,
  WidgetRef ref,
  ServerProfile server,
  MaintenanceAction action, {
  String? estimate,
}) async {
  final health = ref.read(serverHealthProvider(server.id));
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => ServerActionDialog(
      server: server,
      action: action,
      typedForProd: ref.read(confirmProdProvider),
      estimate: estimate,
      sudoMissing: action.kind.needsSudo && !(health.stats?.canSudo ?? true),
    ),
  );
  if (ok != true || !context.mounted) return;
  await ref.read(serverHealthProvider(server.id).notifier).run(action);
}

class _Cleanup extends ConsumerWidget {
  const _Cleanup({required this.server, required this.health});

  final ServerProfile server;
  final ServerHealth health;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = health.stats!;
    String? estimate(MaintenanceKind k) => switch (k) {
      MaintenanceKind.dockerCleanup =>
        s.dockerReclaimable > 0 ? 'about ${formatBytes(s.dockerReclaimable)}' : null,
      MaintenanceKind.journalVacuum when (s.journalBytes ?? 0) > 200 * 1024 * 1024 =>
        'about ${formatBytes(s.journalBytes! - 200 * 1024 * 1024)}',
      _ => null,
    };
    final kinds = [
      if (s.hasDocker) MaintenanceKind.dockerCleanup,
      MaintenanceKind.dropCaches,
      MaintenanceKind.journalVacuum,
      MaintenanceKind.aptClean,
    ];
    return SystemBox(
      key: const Key('serverOps.cleanup'),
      title: 'Free up resources',
      note: switch (s.sudo) {
        SudoAccess.root => 'Logged in as root',
        SudoAccess.passwordless => 'Passwordless sudo available',
        SudoAccess.none => 'No passwordless sudo: some actions need it',
      },
      child: Column(
        children: [
          for (final (i, k) in kinds.indexed)
            _ActionRow(
              server: server,
              action: MaintenanceAction(k),
              status: health.actions[MaintenanceAction(k)],
              estimate: estimate(k),
              detail: switch (k) {
                MaintenanceKind.dockerCleanup =>
                  '${s.stoppedContainers} stopped container${s.stoppedContainers == 1 ? '' : 's'} · '
                      '${formatBytes(s.dockerReclaimable)} reclaimable (volumes kept)',
                MaintenanceKind.journalVacuum =>
                  s.journalBytes == null
                      ? 'Journal size unknown'
                      : 'Journal takes ${formatBytes(s.journalBytes!)}',
                MaintenanceKind.dropCaches => '${formatBytes(s.memAvailable)} available now',
                _ => k.description,
              },
              sudoMissing: k.needsSudo && !s.canSudo,
              last: i == kinds.length - 1,
            ),
        ],
      ),
    );
  }
}

class _ActionRow extends ConsumerWidget {
  const _ActionRow({
    required this.server,
    required this.action,
    required this.status,
    required this.detail,
    required this.sudoMissing,
    this.estimate,
    this.last = false,
  });

  final ServerProfile server;
  final MaintenanceAction action;
  final ActionStatus? status;
  final String detail;
  final String? estimate;
  final bool sudoMissing;
  final bool last;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final k = action.kind;
    final running = status is ActionRunning;
    return Container(
      key: Key('serverOps.action.${k.name}'),
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: last ? null : const Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(k.label, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                        if (k.needsSudo) ...[
                          const SizedBox(width: 8),
                          Tooltip(
                            message: sudoMissing
                                ? 'Needs passwordless sudo, which this login does not seem to have'
                                : "Runs with 'sudo -n'",
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(AppRadii.sm),
                                border: Border.all(
                                  color: sudoMissing ? AppColors.warning : AppColors.borderStrong,
                                ),
                              ),
                              child: Text(
                                'sudo',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: sudoMissing ? AppColors.warning : AppColors.textMuted,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      detail,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              OutlinedButton(
                key: Key('serverOps.action.${k.name}.run'),
                onPressed: running
                    ? null
                    : () => runServerAction(context, ref, server, action, estimate: estimate),
                child: running
                    ? const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(estimate == null ? 'Run' : 'Free ${estimate!.replaceFirst('about ', '~')}'),
              ),
            ],
          ),
          if (status case final st? when st is! ActionRunning)
            _ActionResult(
              key: Key('serverOps.action.${k.name}.result'),
              status: st,
              onDismiss: () => ref.read(serverHealthProvider(server.id).notifier).dismiss(action),
            ),
        ],
      ),
    );
  }
}

class _ActionResult extends StatefulWidget {
  const _ActionResult({super.key, required this.status, required this.onDismiss});

  final ActionStatus status;
  final VoidCallback onDismiss;

  @override
  State<_ActionResult> createState() => _ActionResultState();

  static String _freed(MaintenanceResult r, int? memBefore) {
    if (r.dockerReclaimed > 0) return 'Done · reclaimed ${formatBytes(r.dockerReclaimed)}';
    if (r.memAvailableDelta case (final before, final after)) {
      final gained = after - before;
      return gained > 0
          ? 'Done · ${formatBytes(gained)} more memory available'
          : 'Done · the cache was already small';
    }
    return 'Done';
  }
}

class _ActionResultState extends State<_ActionResult> {
  bool _showOutput = false;

  @override
  Widget build(BuildContext context) {
    final (ok, headline, output) = switch (widget.status) {
      ActionDone(:final result, :final memBefore) when result.ok => (
        true,
        _ActionResult._freed(result, memBefore),
        result.output,
      ),
      ActionDone(:final result) => (false, result.failureHint ?? 'Failed', result.output),
      ActionFailed(:final failure) => (false, failure.message, ''),
      ActionRunning() => (true, '', ''),
    };
    final color = ok ? AppColors.success : AppColors.danger;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: color.withValues(alpha: .4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(ok ? Icons.check_circle_outline : Icons.error_outline, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(headline, style: const TextStyle(fontSize: 12.5, color: AppColors.textBody)),
                if (output.trim().isNotEmpty) ...[
                  InkWell(
                    onTap: () => setState(() => _showOutput = !_showOutput),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text(
                        _showOutput ? 'Hide output' : 'Show output',
                        style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                      ),
                    ),
                  ),
                  if (_showOutput)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(8),
                      color: AppColors.input,
                      child: SelectableText(
                        output,
                        style: AppText.mono.copyWith(fontSize: 11, color: AppColors.textSecondary),
                      ),
                    ),
                ],
              ],
            ),
          ),
          IconButton(
            tooltip: 'Dismiss',
            visualDensity: VisualDensity.compact,
            iconSize: 16,
            onPressed: widget.onDismiss,
            icon: const Icon(Icons.close),
          ),
        ],
      ),
    );
  }
}

// --- Containers ------------------------------------------------------------------

class _Containers extends ConsumerWidget {
  const _Containers({required this.server, required this.health});

  final ServerProfile server;
  final ServerHealth health;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = health.stats!;
    final top = s.containers.take(10).toList();
    return SystemBox(
      key: const Key('serverOps.containers'),
      title: 'Containers by memory',
      note: '${s.containers.length} running · ${s.stoppedContainers} stopped',
      child: top.isEmpty
          ? const Text('No running containers', style: TextStyle(fontSize: 13, color: AppColors.textMuted))
          : Column(
              children: [
                for (final (i, c) in top.indexed)
                  Container(
                    key: Key('serverOps.container.${c.name}'),
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    decoration: BoxDecoration(
                      border: i == top.length - 1
                          ? null
                          : const Border(bottom: BorderSide(color: AppColors.border)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          flex: 4,
                          child: Text(
                            c.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.mono.copyWith(fontSize: 12.5, color: AppColors.textStrong),
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Text(
                            '${c.cpuPercent.toStringAsFixed(1)}% CPU',
                            style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                          ),
                        ),
                        Expanded(
                          flex: 3,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${formatBytes(c.memBytes)} · ${c.memPercent.toStringAsFixed(1)}%',
                                style: const TextStyle(fontSize: 12, color: AppColors.textBody),
                              ),
                              const SizedBox(height: 3),
                              MeterBar(c.memPercent / 100, height: 3),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Builder(
                          builder: (context) {
                            final action = MaintenanceAction(
                              MaintenanceKind.restartContainer,
                              container: c.name,
                            );
                            final st = health.actions[action];
                            return switch (st) {
                              ActionRunning() => const SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              ),
                              ActionDone(:final result) when result.ok => const Tooltip(
                                message: 'Restarted',
                                child: Icon(Icons.check_circle_outline, size: 18, color: AppColors.success),
                              ),
                              ActionDone(:final result) => Tooltip(
                                message: result.failureHint ?? 'Failed',
                                child: const Icon(Icons.error_outline, size: 18, color: AppColors.danger),
                              ),
                              ActionFailed(:final failure) => Tooltip(
                                message: failure.message,
                                child: const Icon(Icons.error_outline, size: 18, color: AppColors.danger),
                              ),
                              null => TextButton(
                                key: Key('serverOps.container.${c.name}.restart'),
                                onPressed: () => unawaited(runServerAction(context, ref, server, action)),
                                child: const Text('Restart'),
                              ),
                            };
                          },
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}
