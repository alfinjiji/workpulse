import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import 'volumes_dialog.dart';

final diskUsageProvider = FutureProvider<DiskUsage>((ref) => ref.watch(dockerEngineProvider).systemDf());

/// RAM and disk for this machine and Docker, with cleanup.
class UsagePage extends ConsumerStatefulWidget {
  const UsagePage({super.key});

  @override
  ConsumerState<UsagePage> createState() => _UsagePageState();
}

class _UsagePageState extends ConsumerState<UsagePage> {
  bool _busy = false;

  Future<void> _run(Future<AppResult<int>> Function() action) async {
    setState(() => _busy = true);
    final r = await action();
    if (!mounted) return;
    setState(() => _busy = false);
    ref.invalidate(diskUsageProvider);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(switch (r) {
          Ok(:final value) => 'Freed ${formatBytes(value)}',
          Err(:final error) => error.message,
        }),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final snap = ref.watch(resourcesProvider).value;
    final df = ref.watch(diskUsageProvider).value;
    final engine = ref.read(dockerEngineProvider);
    final state = ref.watch(switchStateProvider).value;
    final stack = state is SwitchActive ? state.stack : const <Project>[];
    // Built in two steps on purpose: a cascade `..sort` after the ternary
    // would sort the const empty list when nothing runs, and throw.
    final containers = <ContainerInfo>[
      for (final n in stack.expand((p) => p.composeProjects))
        ...?ref.watch(containersProvider(n)).value?.where((c) => c.isRunning),
    ]..sort((a, b) => b.memoryBytes.compareTo(a.memoryBytes));

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: AppColors.border)),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('RAM and storage', style: AppText.pageTitle),
              SizedBox(height: 4),
              Text(
                'This machine and Docker · refreshes every 5 s',
                style: TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
            ],
          ),
        ),
        if (snap != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
            child: Wrap(
              spacing: 16,
              runSpacing: 16,
              children: [
                _Card(
                  title: 'RAM',
                  headline: '${formatBytes(snap.memUsed)} of ${formatBytes(snap.memTotal, decimals: 0)}',
                  docker: snap.memDocker,
                  other: snap.memUsed - snap.memDocker,
                  total: snap.memTotal,
                  dockerLabel: stack.isEmpty
                      ? 'Docker'
                      : 'Docker (${stack.first.groupName} containers + engine)',
                  dockerDetail: containers
                      .map((c) => '${c.service} ${formatBytes(c.memoryBytes, decimals: 0)}')
                      .join(' · '),
                  otherLabel: 'Other apps (browser, IDE, system)',
                ),
                _Card(
                  title: 'Disk',
                  headline:
                      '${snap.diskMount}  ${formatBytes(snap.diskUsed, decimals: 0)} of ${formatBytes(snap.diskTotal, decimals: 0)}',
                  docker: snap.diskDocker,
                  other: snap.diskUsed - snap.diskDocker,
                  total: snap.diskTotal,
                  dockerLabel: 'Docker (images, volumes, cache)',
                  otherLabel: 'Everything else',
                  footer: df == null
                      ? null
                      : '${formatBytes(df.safeReclaimable + df.volumesReclaimable)} of Docker data can be cleaned up',
                ),
              ],
            ),
          ),
        if (df != null) ...[
          _SectionTitle(
            'Docker disk usage',
            action: FilledButton(
              key: const Key('usage.cleanSafe'),
              onPressed: _busy || df.safeReclaimable == 0 ? null : () => _run(engine.pruneSafe),
              child: Text('Clean up safe items · ${formatBytes(df.safeReclaimable)}'),
            ),
          ),
          _Table(
            header: const ['Type', 'Size', 'Can free', 'Action'],
            rows: [
              [
                'Images',
                formatBytes(df.images),
                '${formatBytes(df.imagesReclaimable)} · ${df.unusedImages} unused',
                _action(
                  'Remove unused images',
                  df.imagesReclaimable > 0,
                  () => engine.prune(PruneTarget.unusedImages),
                ),
              ],
              [
                'Build cache',
                formatBytes(df.buildCache),
                formatBytes(df.buildCacheReclaimable),
                _action(
                  'Clear build cache',
                  df.buildCacheReclaimable > 0,
                  () => engine.prune(PruneTarget.buildCache),
                ),
              ],
              [
                'Volumes',
                formatBytes(df.volumes),
                '${formatBytes(df.volumesReclaimable)} · ${df.orphanedVolumes} orphaned',
                OutlinedButton(
                  key: const Key('usage.reviewVolumes'),
                  onPressed: df.volumeList.isEmpty
                      ? null
                      : () async {
                          await showDialog<void>(
                            context: context,
                            builder: (_) => VolumesDialog(volumes: df.volumeList),
                          );
                          if (mounted) ref.invalidate(diskUsageProvider);
                        },
                  child: const Text('Review volumes…'),
                ),
              ],
              [
                'Containers',
                formatBytes(df.containers),
                '${formatBytes(df.containersReclaimable)} · ${df.stoppedContainers} stopped',
                _action(
                  'Remove stopped',
                  df.containersReclaimable > 0,
                  () => engine.prune(PruneTarget.stoppedContainers),
                ),
              ],
            ],
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 8, 24, 0),
            child: Text(
              '"Clean up safe items" skips volumes, because they can hold databases. Volumes are always reviewed one by one.',
              style: TextStyle(fontSize: 12, color: AppColors.textFaint),
            ),
          ),
          const _SectionTitle('By project'),
          _Table(
            header: const ['Project', 'Images', 'Volumes', 'Total'],
            rows: [
              for (final e
                  in (df.byProject.entries.toList()..sort((a, b) {
                    if (a.key.isEmpty) return 1;
                    if (b.key.isEmpty) return -1;
                    return b.value.total.compareTo(a.value.total);
                  })))
                [
                  e.key.isEmpty ? 'Not linked to a project' : e.key,
                  formatBytes(e.value.images),
                  formatBytes(e.value.volumes),
                  formatBytes(e.value.total),
                ],
            ],
          ),
        ],
      ],
    );
  }

  Widget _action(String label, bool enabled, Future<AppResult<int>> Function() run) =>
      OutlinedButton(onPressed: _busy || !enabled ? null : () => _run(run), child: Text(label));
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title, {this.action});
  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 28, 24, 10),
    child: Row(
      children: [
        Expanded(
          child: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        ),
        ?action,
      ],
    ),
  );
}

class _Card extends StatelessWidget {
  const _Card({
    required this.title,
    required this.headline,
    required this.docker,
    required this.other,
    required this.total,
    required this.dockerLabel,
    required this.otherLabel,
    this.dockerDetail,
    this.footer,
  });

  final String title;
  final String headline;
  final int docker;
  final int other;
  final int total;
  final String dockerLabel;
  final String otherLabel;
  final String? dockerDetail;
  final String? footer;

  @override
  Widget build(BuildContext context) {
    // A failed reading can report 0 or negative numbers; never let the bar's
    // `clamp(1, total)` see an upper bound below its lower one.
    final total = this.total < 1 ? 1 : this.total;
    final free = (total - docker - other).clamp(0, total);
    Widget legend(Color c, String label, int bytes, {String? detail}) => Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 10,
            height: 10,
            margin: const EdgeInsets.only(top: 4),
            decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontSize: 13)),
                if (detail != null && detail.isNotEmpty)
                  Text(detail, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
              ],
            ),
          ),
          Text(formatBytes(bytes), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        ],
      ),
    );

    return Container(
      width: 520,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.column,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              const Spacer(),
              Text(headline, style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
            ],
          ),
          const SizedBox(height: 12),
          Semantics(
            label:
                '$dockerLabel ${formatBytes(docker)}, other ${formatBytes(other)}, free ${formatBytes(free)}',
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: SizedBox(
                height: 12,
                child: Row(
                  children: [
                    Expanded(
                      flex: docker.clamp(1, total),
                      child: Container(color: AppColors.accent),
                    ),
                    Expanded(
                      flex: other.clamp(1, total),
                      child: Container(color: AppColors.idle),
                    ),
                    Expanded(
                      flex: free.clamp(1, total),
                      child: Container(color: const Color(0xFF222A36)),
                    ),
                  ],
                ),
              ),
            ),
          ),
          legend(AppColors.accent, dockerLabel, docker, detail: dockerDetail),
          legend(AppColors.idle, otherLabel, other),
          legend(const Color(0xFF222A36), 'Free', free),
          if (footer != null) ...[
            const SizedBox(height: 12),
            Text(footer!, style: const TextStyle(fontSize: 12, color: AppColors.accentSoft)),
          ],
        ],
      ),
    );
  }
}

class _Table extends StatelessWidget {
  const _Table({required this.header, required this.rows});
  final List<String> header;
  final List<List<Object>> rows;

  @override
  Widget build(BuildContext context) {
    Widget cell(Object v, {bool head = false}) => v is Widget
        ? Align(alignment: Alignment.centerLeft, child: v)
        : Text(
            head ? '$v'.toUpperCase() : '$v',
            style: head
                ? const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: .6,
                    color: AppColors.textFaint,
                  )
                : const TextStyle(fontSize: 13),
          );
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 24),
      decoration: BoxDecoration(
        color: AppColors.column,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      child: Column(
        children: [
          for (final (i, r) in [header, ...rows].indexed) ...[
            if (i > 0) const Divider(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [for (final v in r) Expanded(child: cell(v, head: i == 0))],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
