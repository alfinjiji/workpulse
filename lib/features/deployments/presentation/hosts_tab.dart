import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../../core/widgets/status_dot.dart';
import 'deploy_widgets.dart';
import 'deployments_providers.dart';
import 'host_actions.dart';
import 'host_thresholds.dart';
import 'queue_panel.dart';

/// The runner class whose slot is kept free for deploys.
const kDeployClass = 'wp-deploy';

/// Every runner host (global, not per project) and the jobs waiting for them.
class HostsTab extends ConsumerWidget {
  const HostsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => asyncBody(
    ref.watch(runnerHostsProvider),
    what: 'runner hosts',
    retry: () {
      ref.invalidate(runnerHostsProvider);
      ref.read(runnerHostRepoProvider).refresh();
    },
    data: (hosts, banner) {
      if (hosts.isEmpty) {
        return const StateMessage(
          key: Key('deploy.hosts.empty'),
          icon: Icons.dns_outlined,
          title: 'No runner hosts yet',
          text:
              'Add a machine in Settings → Pipelines → Hosts (from one of your server profiles) and it '
              'shows here with its slots, load and queue.',
        );
      }
      final now = DateTime.now();
      final cards = ListView(
        key: const Key('deploy.hosts'),
        padding: const EdgeInsets.fromLTRB(24, 0, 16, 20),
        children: [
          if (banner != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: ClipRRect(borderRadius: BorderRadius.circular(AppRadii.md), child: banner),
            ),
          for (final h in hosts)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: HostCard(host: h, now: now),
            ),
        ],
      );
      final queue = QueuePanel(jobs: waitingJobs(hosts), now: now);
      return LayoutBuilder(
        builder: (context, c) => c.maxWidth < 900
            ? ListView(
                children: [
                  for (final h in hosts)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 0, 24, 14),
                      child: HostCard(host: h, now: now),
                    ),
                  Padding(padding: const EdgeInsets.fromLTRB(24, 0, 24, 20), child: queue),
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: cards),
                  SizedBox(
                    width: 404,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(0, 0, 24, 20),
                      child: queue,
                    ),
                  ),
                ],
              ),
      );
    },
  );
}

/// One host: health, slots per class, CPU/RAM/disk against the gate
/// thresholds, agent version and last seen; why it's unreachable or gated.
class HostCard extends StatelessWidget {
  const HostCard({super.key, required this.host, required this.now});

  final RunnerHost host;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final s = host.status;
    final probe = host.probe;
    final cpus = s != null && s.capability.cpus > 0 ? s.capability.cpus : probe?.cpus ?? 0;
    final memoryMb = s != null && s.capability.memoryMb > 0 ? s.capability.memoryMb : probe?.memoryMb ?? 0;
    final health = host.health(now);
    final draining = host.draining || (s?.draining ?? false);
    final (healthLabel, healthColor) = switch (health) {
      _ when !host.enabled => ('Disabled', AppColors.textMuted),
      HostHealth.offline => ('Unreachable', AppColors.danger),
      _ when draining => ('Draining', AppColors.warning),
      HostHealth.online => ('Online', AppColors.success),
      HostHealth.gated => ('Not taking jobs', AppColors.warning),
    };
    final lastSeen = s == null ? 'never' : formatRelative(s.lastSeen, now: now);
    const sub = TextStyle(fontSize: 12, color: AppColors.textMuted);
    return Container(
      key: Key('deploy.host.${host.id}'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.borderStrong),
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              StatusDot(healthColor, size: 9, glow: health == HostHealth.online && host.enabled && !draining),
              const SizedBox(width: 10),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        host.name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 10),
                    TagChip(host.isLocal ? 'this machine' : 'over SSH'),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Text(
                healthLabel,
                key: Key('deploy.host.${host.id}.health'),
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: healthColor),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            [
              if (s?.agentVersion case final v?)
                host.agentOutdated ? 'agent $v ($kAgentVersion available)' : 'agent $v'
              else
                'agent version unknown',
              if (host.configVersion case final v?)
                host.configPending ? 'config v$v (applying…)' : 'config v$v',
              if (cpus > 0) '$cpus CPUs',
              if (memoryMb > 0) '${(memoryMb / 1024).round()} GB RAM',
              'last seen $lastSeen',
            ].join(' · '),
            key: Key('deploy.host.${host.id}.meta'),
            style: sub,
          ),
          if (!host.enabled)
            _Notice(
              key: Key('deploy.host.${host.id}.disabled'),
              icon: Icons.block,
              color: AppColors.textMuted,
              text:
                  'Disabled: drained on the host (running jobs finish, none start) and WorkPulse no longer reads its '
                  'status. Enable to use it again.',
            )
          else if (health == HostHealth.offline)
            _Notice(
              key: Key('deploy.host.${host.id}.unreachable'),
              icon: Icons.link_off,
              color: AppColors.danger,
              text: [
                s == null
                    ? 'No status read yet.'
                    : 'No status since $lastSeen: the agent is down or the machine is off or unreachable.',
                ?host.readError,
              ].join('\n'),
            )
          else if (draining)
            _Notice(
              key: Key('deploy.host.${host.id}.draining'),
              icon: Icons.hourglass_bottom,
              color: AppColors.warning,
              text: s?.draining ?? false
                  ? 'Draining: running jobs finish, no new runners start. Resume to take jobs again.'
                  : 'Drain requested: the agent applies it within seconds.',
            )
          else if (s?.gate case final gate?)
            _Notice(
              key: Key('deploy.host.${host.id}.gate'),
              icon: Icons.pan_tool_outlined,
              color: AppColors.warning,
              text: 'Gate closed: $gate. Queued jobs wait until it opens.',
            ),
          if (s != null) ...[
            const SizedBox(height: 14),
            Opacity(
              opacity: health == HostHealth.offline ? .55 : 1,
              child: Wrap(
                spacing: 28,
                runSpacing: 14,
                children: [
                  SizedBox(width: 340, child: _Slots(status: s)),
                  SizedBox(
                    width: 340,
                    child: Column(
                      children: [
                        for (final r in resourceReadings(s, HostThresholds.of(s)))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: ResourceBar(key: Key('deploy.host.${host.id}.${r.label}'), reading: r),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            for (final r in s.refusedRepos)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text("Won't serve ${r.repo}: ${r.reason}", style: sub),
              ),
            if (s.errors.lastOrNull case final e? when health != HostHealth.offline)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Last error: ${e.message}',
                  style: const TextStyle(fontSize: 12, color: AppColors.dangerText),
                ),
              ),
          ],
          if (!host.isLocal) ...[
            const SizedBox(height: 14),
            const Divider(height: 1, color: AppColors.border),
            const SizedBox(height: 12),
            HostActions(host: host),
          ],
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({super.key, required this.icon, required this.color, required this.text});

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(top: 12),
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .08),
      border: Border.all(color: color.withValues(alpha: .35)),
      borderRadius: BorderRadius.circular(AppRadii.md),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 15, color: color),
        const SizedBox(width: 10),
        Expanded(
          child: Text(text, style: const TextStyle(fontSize: 12, color: AppColors.textBody, height: 1.4)),
        ),
      ],
    ),
  );
}

/// Slots per runner class: used / free, as boxes; the deploy class is
/// reserved for deploys so CI never takes it.
class _Slots extends StatelessWidget {
  const _Slots({required this.status});

  final HostStatus status;

  @override
  Widget build(BuildContext context) {
    const policy = QueuePolicy();
    final classes = status.slots.keys.toList()
      ..sort((a, b) => policy.priorityOf(a).compareTo(policy.priorityOf(b)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('SLOTS', style: AppText.overline),
        const SizedBox(height: 8),
        if (classes.isEmpty)
          const Text('No slots configured.', style: TextStyle(fontSize: 12, color: AppColors.textFaint)),
        for (final c in classes) _classRow(c, status.slots[c]!),
      ],
    );
  }

  Widget _classRow(String cls, int total) {
    final busy = status.busySlots(cls).clamp(0, total);
    final free = total - busy;
    final reserved = cls == kDeployClass;
    return Padding(
      key: Key('deploy.slots.${status.hostId}.$cls'),
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          SizedBox(
            width: 78,
            child: Text(cls, style: AppText.mono.copyWith(color: AppColors.textSecondary)),
          ),
          for (var i = 0; i < total; i++)
            Container(
              width: 14,
              height: 14,
              margin: const EdgeInsets.only(right: 4),
              decoration: BoxDecoration(
                color: i < busy ? (reserved ? AppColors.purple : AppColors.accent) : Colors.transparent,
                border: Border.all(color: reserved ? AppColors.purple : AppColors.borderInput),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              '$busy used · $free free${reserved ? ' · reserved for deploys' : ''}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}

/// A labelled bar with the gate threshold marked; red once past it.
class ResourceBar extends StatelessWidget {
  const ResourceBar({super.key, required this.reading});

  final ResourceReading reading;

  @override
  Widget build(BuildContext context) {
    final r = reading;
    final color = r.over ? AppColors.danger : AppColors.accent;
    return Semantics(
      label: '${r.label}: ${r.value}, ${r.limit}${r.over ? ', over the limit' : ''}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SizedBox(
                width: 40,
                child: Text(r.label, style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
              ),
              Expanded(
                child: Text(
                  r.value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: r.over ? AppColors.dangerText : AppColors.textBody),
                ),
              ),
              Text(r.limit, style: const TextStyle(fontSize: 11, color: AppColors.textFaint)),
            ],
          ),
          const SizedBox(height: 5),
          SizedBox(
            height: 6,
            child: LayoutBuilder(
              builder: (context, c) => Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFF222A36),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  if (r.fraction case final f?)
                    Container(
                      width: c.maxWidth * f,
                      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
                    ),
                  if (r.threshold case final t?)
                    Positioned(
                      left: (c.maxWidth * t - 1).clamp(0, c.maxWidth - 2),
                      top: -2,
                      bottom: -2,
                      child: Container(width: 2, color: AppColors.warning),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
