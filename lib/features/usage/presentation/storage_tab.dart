import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/link_opener.dart';
import '../../../core/app_settings.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import 'cleanup_tab.dart';
import 'overview_tab.dart';
import 'system_page.dart';
import 'system_widgets.dart';
import 'volumes_dialog.dart';

final diskUsageProvider = FutureProvider<DiskUsage>((ref) => ref.watch(dockerEngineProvider).systemDf());

/// The last folder scan, kept for the session so coming back is instant.
class DiskScanState {
  const DiskScanState({this.progress, this.at});
  final DiskScanProgress? progress;
  final DateTime? at;
}

class DiskScanController extends Notifier<DiskScanState> {
  StreamSubscription<DiskScanProgress>? _sub;

  @override
  DiskScanState build() => const DiskScanState();

  bool get scanning => _sub != null;

  void scan(String root) {
    unawaited(_sub?.cancel());
    state = DiskScanState(
      progress: DiskScanProgress(root: root),
      at: state.at,
    );
    _sub = ref.read(diskScannerProvider).scan(root).listen((p) {
      if (!ref.mounted) return;
      state = DiskScanState(progress: p, at: p.done ? DateTime.now() : state.at);
    }, onDone: () => _sub = null);
  }

  /// Stops a running scan (leaving the page does this too). The state is
  /// reset a microtask later, so it is safe to call from a widget's dispose.
  void stop() {
    unawaited(_sub?.cancel());
    _sub = null;
    if (!ref.mounted) return; // the app is closing: nothing to reset
    final at = state;
    scheduleMicrotask(() {
      final p = at.progress;
      if (ref.mounted && identical(state, at) && p != null && !p.done) state = const DiskScanState();
    });
  }
}

final diskScanProvider = NotifierProvider<DiskScanController, DiskScanState>(DiskScanController.new);

/// Every mounted disk, what fills a folder, and Docker's disk use.
class StorageTab extends ConsumerStatefulWidget {
  const StorageTab({super.key});

  @override
  ConsumerState<StorageTab> createState() => _StorageTabState();
}

class _StorageTabState extends ConsumerState<StorageTab> {
  late final DiskScanController _scan;
  String? _path;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _scan = ref.read(diskScanProvider.notifier);
  }

  @override
  void dispose() {
    // A scan still running stops when the tab closes.
    _scan.stop();
    super.dispose();
  }

  Future<void> _run(Future<AppResult<int>> Function() action) async {
    setState(() => _busy = true);
    final r = await action();
    if (!mounted) return;
    setState(() => _busy = false);
    ref.invalidate(diskUsageProvider);
    ref.invalidate(cleanupEstimateProvider);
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
    final details = ref.watch(systemDetailsProvider).value;
    final hasDocker = ref.watch(capabilitiesProvider).hasDocker;
    final df = hasDocker ? ref.watch(diskUsageProvider).value : null;
    return TabBody(
      children: [
        BoxGrid(
          minWidth: 420,
          children: [
            SystemBox(
              title: 'Mounted disks',
              note: 'warning below ${ref.watch(appSettingsProvider).diskWarnPercent}% free',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final m in details?.mounts ?? const <MountUsage>[]) MountLine(m),
                  const Hint('Snap images, temporary and network filesystems are left out.'),
                ],
              ),
            ),
            _Explorer(path: _path, onPath: (p) => setState(() => _path = p)),
          ],
        ),
        if (df != null) ..._docker(df),
      ],
    );
  }

  List<Widget> _docker(DiskUsage df) {
    final engine = ref.read(dockerEngineProvider);
    Widget action(String label, bool enabled, Future<AppResult<int>> Function() run) =>
        OutlinedButton(onPressed: _busy || !enabled ? null : () => _run(run), child: Text(label));
    return [
      SectionHeading(
        'Docker disk usage',
        action: FilledButton(
          key: const Key('usage.cleanSafe'),
          onPressed: _busy || df.safeReclaimable == 0 ? null : () => _run(engine.pruneSafe),
          child: Text('Clean up safe items · ${formatBytes(df.safeReclaimable)}'),
        ),
      ),
      SystemTable(
        header: const ['Type', 'Size', 'Can free', 'Action'],
        rows: [
          [
            'Images',
            formatBytes(df.images),
            '${formatBytes(df.imagesReclaimable)} · ${df.unusedImages} unused',
            action(
              'Remove unused images',
              df.imagesReclaimable > 0,
              () => engine.prune(PruneTarget.unusedImages),
            ),
          ],
          [
            'Build cache',
            formatBytes(df.buildCache),
            formatBytes(df.buildCacheReclaimable),
            action(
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
            action(
              'Remove stopped',
              df.containersReclaimable > 0,
              () => engine.prune(PruneTarget.stoppedContainers),
            ),
          ],
        ],
      ),
      const Hint(
        '"Clean up safe items" skips volumes, because they can hold databases. Volumes are always reviewed one by one.',
      ),
      const SectionHeading('Docker by project'),
      SystemTable(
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
    ];
  }
}

/// What fills a folder: a breadcrumb and its subfolders as bars, from one
/// `du` scan of the home folder (run on demand, cancelled when you leave).
class _Explorer extends ConsumerWidget {
  const _Explorer({required this.path, required this.onPath});
  final String? path;
  final ValueChanged<String> onPath;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final home = ref.watch(homeDirProvider);
    final scan = ref.watch(diskScanProvider);
    final p = scan.progress;
    final tree = p?.tree;
    final node = tree == null ? null : (tree.find(path ?? tree.path) ?? tree);
    final scanning = p != null && !p.done;
    final at = scan.at;
    return SystemBox(
      title: node == null ? 'What fills your home folder' : 'What fills ${node.name}',
      note: scanning
          ? 'scanning · ${p.dirs} folders'
          : at == null
          ? null
          : 'scanned ${formatRelative(at)}',
      action: TextButton(
        key: const Key('storage.scan'),
        onPressed: scanning
            ? () => ref.read(diskScanProvider.notifier).stop()
            : () => ref.read(diskScanProvider.notifier).scan(home),
        child: Text(scanning ? 'Stop' : (tree == null ? 'Scan' : 'Rescan')),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (p?.error != null) Hint('Scan failed: ${p!.error}', color: AppColors.danger),
          if (node == null && !scanning)
            Text(
              'Scan $home to see which folders take the most space. It runs at low priority and stays on this disk.',
              style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
            ),
          if (scanning && node == null) ...[
            const LinearProgressIndicator(minHeight: 2),
            Hint('Counted ${p.dirs} folders so far…'),
          ],
          if (node != null && tree != null) ...[
            _Breadcrumb(root: tree, node: node, onPath: onPath),
            const SizedBox(height: 8),
            for (final c in node.children.take(12))
              _FolderRow(
                node: c,
                share: node.bytes == 0 ? 0 : c.bytes / node.bytes,
                onOpen: c.children.isEmpty ? null : () => onPath(c.path),
                onReveal: () => ref.read(linkOpenerProvider).open(Uri.file(c.path)),
              ),
            if (node.children.length > 12) Hint('${node.children.length - 12} smaller folders not shown'),
            if (node.bytes - node.children.fold<int>(0, (a, b) => a + b.bytes) > 0)
              Hint(
                'Files directly in this folder: ${formatBytes(node.bytes - node.children.fold<int>(0, (a, b) => a + b.bytes))}',
              ),
          ],
        ],
      ),
    );
  }
}

class _Breadcrumb extends StatelessWidget {
  const _Breadcrumb({required this.root, required this.node, required this.onPath});
  final DirNode root;
  final DirNode node;
  final ValueChanged<String> onPath;

  @override
  Widget build(BuildContext context) {
    final parts = <DirNode>[];
    var cur = root;
    parts.add(cur);
    while (cur.path != node.path) {
      final next = cur.children
          .where((c) => node.path == c.path || node.path.startsWith('${c.path}/'))
          .firstOrNull;
      if (next == null) break;
      parts.add(next);
      cur = next;
    }
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final (i, n) in parts.indexed) ...[
          if (i > 0) const Text(' › ', style: TextStyle(fontSize: 12, color: AppColors.textFaint)),
          InkWell(
            key: Key('storage.crumb.${n.name}'),
            onTap: i == parts.length - 1 ? null : () => onPath(n.path),
            child: Text(
              i == 0 ? n.path : n.name,
              style: TextStyle(
                fontSize: 12,
                fontWeight: i == parts.length - 1 ? FontWeight.w600 : FontWeight.w400,
                color: i == parts.length - 1 ? AppColors.text : AppColors.accentSoft,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _FolderRow extends StatelessWidget {
  const _FolderRow({required this.node, required this.share, required this.onOpen, required this.onReveal});
  final DirNode node;
  final double share;
  final VoidCallback? onOpen;
  final VoidCallback onReveal;

  @override
  Widget build(BuildContext context) => InkWell(
    key: Key('storage.folder.${node.name}'),
    onTap: onOpen,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                onOpen == null ? Icons.folder_outlined : Icons.folder,
                size: 15,
                color: AppColors.textMuted,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  node.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              Text(
                formatBytes(node.bytes),
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              IconButton(
                tooltip: 'Open in Files',
                visualDensity: VisualDensity.compact,
                iconSize: 15,
                onPressed: onReveal,
                icon: const Icon(Icons.open_in_new),
              ),
            ],
          ),
          MeterBar(share, color: AppColors.accent, height: 4),
        ],
      ),
    ),
  );
}
