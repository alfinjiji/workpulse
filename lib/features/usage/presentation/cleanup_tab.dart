import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/link_opener.dart';
import '../../../core/app_settings.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import 'system_page.dart';
import 'system_widgets.dart';

/// What each cleanup category would free now (same code path as cleaning).
final cleanupEstimateProvider = FutureProvider.autoDispose<List<CleanupEstimate>>(
  (ref) => ref.watch(diskCleanerProvider).estimate(options: ref.watch(cleanupOptionsProvider)),
);

/// Bytes the Safe group would free.
int safeTotal(List<CleanupEstimate> list) => [
  for (final e in list)
    if (e.category.automatic && e.canClean) e.bytes,
].fold(0, (a, b) => a + b);

const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

/// Caches, Trash, developer caches, idle project builds and (with a
/// password) system caches. Preview → confirm → progress → result.
class CleanupTab extends ConsumerStatefulWidget {
  const CleanupTab({super.key});

  @override
  ConsumerState<CleanupTab> createState() => _CleanupTabState();
}

class _CleanupTabState extends ConsumerState<CleanupTab> {
  Set<String>? _selected;
  final _progress = <String, CleanupProgress>{};
  CleanupResult? _result;
  bool _busy = false;

  Set<String> _defaults(List<CleanupEstimate> list) => {
    for (final e in list)
      if (e.category.automatic && e.canClean) e.category.id,
  };

  Future<void> _clean(List<CleanupEstimate> all) async {
    final selected = _selected ?? _defaults(all);
    final picked = [
      for (final e in all)
        if (selected.contains(e.category.id) && e.canClean) e,
    ];
    if (picked.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => CleanupConfirmDialog(picked: picked),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _busy = true;
      _result = null;
      _progress.clear();
    });
    final cleaner = ref.read(diskCleanerProvider);
    final center = ref.read(notificationCenterProvider);
    final r = await cleaner.clean(
      picked,
      options: ref.read(cleanupOptionsProvider),
      onProgress: (p) {
        if (mounted) setState(() => _progress[p.categoryId] = p);
      },
    );
    if (r.freed > 0) {
      await center.post(
        AppNotification(
          id: 'cleanup:${DateTime.now().microsecondsSinceEpoch}',
          category: NotificationCategory.system,
          title: 'Cleanup freed ${formatBytes(r.freed)}',
          body: [for (final e in picked) e.category.title].join(', '),
          at: DateTime.now(),
          read: true,
        ),
      );
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _result = r;
      _selected = null;
    });
    ref.invalidate(cleanupEstimateProvider);
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(cleanupEstimateProvider);
    final list = async.value;
    final system = ref.watch(appSettingsProvider.select((s) => s.system));
    if (list == null) {
      return TabBody(
        children: [
          if (async.hasError)
            Hint('Could not read sizes: ${async.error}', color: AppColors.danger)
          else ...[
            const LinearProgressIndicator(minHeight: 2),
            const Hint('Working out what can be freed…'),
          ],
        ],
      );
    }
    final selected = _selected ?? _defaults(list);
    final total = [
      for (final e in list)
        if (selected.contains(e.category.id) && e.canClean) e.bytes,
    ].fold(0, (a, b) => a + b);
    final needsPassword = list.any(
      (e) => selected.contains(e.category.id) && e.category.risk == CleanupRisk.password,
    );

    return TabBody(
      children: [
        if (_result case final r?) _ResultBox(result: r, all: list),
        for (final g in CleanupGroup.values)
          if (list.where((e) => e.category.group == g).toList() case final rows when rows.isNotEmpty) ...[
            SectionHeading(g.label),
            Container(
              decoration: BoxDecoration(
                color: AppColors.column,
                border: Border.all(color: AppColors.border),
                borderRadius: BorderRadius.circular(AppRadii.xl),
              ),
              child: Column(
                children: [
                  for (final (i, e) in rows.indexed) ...[
                    if (i > 0) const Divider(),
                    _CategoryRow(
                      estimate: e,
                      checked: selected.contains(e.category.id),
                      progress: _progress[e.category.id],
                      enabled: !_busy && e.canClean,
                      onChanged: (v) => setState(() {
                        final next = {...selected};
                        v ? next.add(e.category.id) : next.remove(e.category.id);
                        _selected = next;
                      }),
                    ),
                  ],
                ],
              ),
            ),
          ],
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.accentBg,
            border: Border.all(color: const Color(0xFF23365C)),
            borderRadius: BorderRadius.circular(AppRadii.lg),
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Text(
                'Selected ${formatBytes(total)}${needsPassword ? ' · asks for your password' : ''}',
                key: const Key('cleanup.total'),
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton(
                    key: const Key('cleanup.largeFiles'),
                    onPressed: _busy
                        ? null
                        : () async {
                            await showDialog<void>(
                              context: context,
                              builder: (_) => const LargeFilesDialog(),
                            );
                            if (mounted) ref.invalidate(cleanupEstimateProvider);
                          },
                    child: const Text('Large files…'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('cleanup.run'),
                    onPressed: _busy || total == 0 && !needsPassword ? null : () => _clean(list),
                    child: Text(_busy ? 'Cleaning…' : 'Clean up'),
                  ),
                ],
              ),
            ],
          ),
        ),
        Hint(
          system.autoClean
              ? 'Auto-clean runs the Safe items every ${_weekdays[system.autoCleanWeekday - 1]} at '
                    '${system.autoCleanHour.toString().padLeft(2, '0')}:00 (or the next time WorkPulse is open). '
                    'Change it in Settings › System.'
              : 'Auto-clean is off. Turn it on in Settings › System.',
        ),
      ],
    );
  }
}

class _CategoryRow extends StatefulWidget {
  const _CategoryRow({
    required this.estimate,
    required this.checked,
    required this.progress,
    required this.enabled,
    required this.onChanged,
  });
  final CleanupEstimate estimate;
  final bool checked;
  final CleanupProgress? progress;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  State<_CategoryRow> createState() => _CategoryRowState();
}

class _CategoryRowState extends State<_CategoryRow> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final e = widget.estimate;
    final c = e.category;
    final p = widget.progress;
    final chip = switch (c.risk) {
      CleanupRisk.safe => const StatusPill(label: 'Safe', fg: AppColors.successText, bg: AppColors.successBg),
      CleanupRisk.review => const StatusPill(label: 'Review', fg: AppColors.warning, bg: Color(0xFF2A2210)),
      CleanupRisk.password => const StatusPill(
        label: 'Password',
        fg: AppColors.dangerText,
        bg: AppColors.prodBg,
      ),
    };
    final sub = [
      c.description,
      ?c.note,
      ?e.skipReason,
      if (e.skippedItems.isNotEmpty) 'Skipped: ${e.skippedItems.join(', ')}',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Checkbox(
                key: Key('cleanup.${c.id}'),
                value: widget.checked && e.canClean,
                onChanged: widget.enabled ? (v) => widget.onChanged(v ?? false) : null,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(c.title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                          chip,
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(sub, style: const TextStyle(fontSize: 12, color: AppColors.textFaint)),
                    ],
                  ),
                ),
              ),
              if (e.items.isNotEmpty && c.method == CleanupMethod.staleBuildDirs)
                IconButton(
                  tooltip: _open ? 'Hide folders' : 'Show folders',
                  onPressed: () => setState(() => _open = !_open),
                  icon: Icon(_open ? Icons.expand_less : Icons.expand_more, size: 18),
                ),
              SizedBox(
                width: 110,
                child: Text(
                  p == null
                      ? (e.sizeKnown ? formatBytes(e.bytes) : 'size after sign-in')
                      : (p.done ? 'Freed ${formatBytes(p.freed)}' : 'Cleaning…'),
                  key: Key('cleanup.${c.id}.size'),
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: p?.done ?? false ? AppColors.successText : AppColors.text,
                  ),
                ),
              ),
              const SizedBox(width: 8),
            ],
          ),
          if (_open)
            Padding(
              padding: const EdgeInsets.fromLTRB(52, 0, 18, 8),
              child: Column(
                children: [
                  for (final (i, item) in e.items.indexed)
                    InfoRow(item.label ?? item.path, formatBytes(item.bytes), last: i == e.items.length - 1),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _ResultBox extends StatelessWidget {
  const _ResultBox({required this.result, required this.all});
  final CleanupResult result;
  final List<CleanupEstimate> all;

  @override
  Widget build(BuildContext context) {
    String title(String id) => cleanupCategory(id)?.title ?? id;
    return Container(
      key: const Key('cleanup.result'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.successBg,
        border: Border.all(color: AppColors.successBorder),
        borderRadius: BorderRadius.circular(AppRadii.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Freed ${formatBytes(result.freed)}',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.successText),
          ),
          for (final e in result.skipped.entries)
            Hint('${title(e.key)}: ${e.value}', color: AppColors.warning),
        ],
      ),
    );
  }
}

/// Lists everything a cleanup will remove before it runs.
class CleanupConfirmDialog extends StatelessWidget {
  const CleanupConfirmDialog({super.key, required this.picked});
  final List<CleanupEstimate> picked;

  @override
  Widget build(BuildContext context) {
    final total = picked.fold(0, (a, e) => a + e.bytes);
    final password = picked.any((e) => e.category.risk == CleanupRisk.password);
    return AppDialog(
      title: 'Clean up ${formatBytes(total)}?',
      width: 560,
      subtitle: Text(
        password
            ? 'Caches are deleted for good and rebuilt when needed. System items ask for your password once.'
            : 'Caches are deleted for good and rebuilt when needed. Nothing you made is touched.',
        style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, e) in picked.indexed) ...[
            InfoRow(
              e.category.title,
              e.sizeKnown ? formatBytes(e.bytes) : 'unknown',
              last: i == picked.length - 1 && e.items.isEmpty,
            ),
            if (e.category.method == CleanupMethod.staleBuildDirs)
              for (final item in e.items)
                Padding(
                  padding: const EdgeInsets.only(left: 16),
                  child: InfoRow(item.label ?? item.path, formatBytes(item.bytes)),
                ),
          ],
        ],
      ),
      footer: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          const SizedBox(width: 8),
          FilledButton(
            key: const Key('cleanup.confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clean up'),
          ),
        ],
      ),
    );
  }
}

/// Big files you haven't opened for a while; ticked ones go to the Trash.
class LargeFilesDialog extends ConsumerStatefulWidget {
  const LargeFilesDialog({super.key});

  @override
  ConsumerState<LargeFilesDialog> createState() => _LargeFilesDialogState();
}

class _LargeFilesDialogState extends ConsumerState<LargeFilesDialog> {
  late int _minMb = ref.read(appSettingsProvider).system.largeFileMinMb;
  late int _days = ref.read(appSettingsProvider).system.largeFileDays;
  List<LargeFile>? _files;
  final _ticked = <String>{};
  bool _busy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _find();
  }

  Future<void> _find() async {
    setState(() {
      _files = null;
      _ticked.clear();
    });
    final files = await ref
        .read(diskCleanerProvider)
        .findLargeFiles(
          root: ref.read(homeDirProvider),
          minBytes: _minMb * 1024 * 1024,
          olderThan: Duration(days: _days),
        );
    if (mounted) setState(() => _files = files);
  }

  Future<void> _trash() async {
    setState(() => _busy = true);
    final r = await ref.read(diskCleanerProvider).trash(_ticked.toList());
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = switch (r) {
        Ok(:final value) =>
          'Moved ${formatBytes(value)} to the Trash. The space is freed when the Trash is emptied (Cleanup › Trash).',
        Err(:final error) => error.message,
      };
    });
    await _find();
  }

  @override
  Widget build(BuildContext context) {
    final files = _files;
    final size = [
      for (final f in files ?? const <LargeFile>[])
        if (_ticked.contains(f.path)) f.bytes,
    ].fold(0, (a, b) => a + b);
    return AppDialog(
      title: 'Large files',
      width: 720,
      subtitle: const Text(
        'Files in your home folder you have not opened for a while. Ticked files move to the Trash, so you can restore them.',
        style: TextStyle(fontSize: 12, color: AppColors.textMuted),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Segmented<int>(
                semanticLabel: 'Minimum size',
                value: _minMb,
                options: {
                  for (final m in {100, 500, 1024, 5120, _minMb})
                    m: m >= 1024 ? '${m ~/ 1024} GB+' : '$m MB+',
                },
                onChanged: (v) {
                  setState(() => _minMb = v);
                  _find();
                },
              ),
              Segmented<int>(
                semanticLabel: 'Not opened for',
                value: _days,
                options: {
                  for (final d in {30, 90, 180, 365, _days}) d: d == 0 ? 'any age' : '$d days',
                },
                onChanged: (v) {
                  setState(() => _days = v);
                  _find();
                },
              ),
            ],
          ),
          if (_message != null) Hint(_message!, color: AppColors.successText),
          const SizedBox(height: 12),
          if (files == null)
            const LinearProgressIndicator(minHeight: 2)
          else if (files.isEmpty)
            const Text('No files match.', style: TextStyle(fontSize: 13, color: AppColors.textFaint))
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 380),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final f in files)
                    Row(
                      key: Key('large.${f.path}'),
                      children: [
                        Checkbox(
                          value: _ticked.contains(f.path),
                          onChanged: _busy
                              ? null
                              : (v) =>
                                    setState(() => v ?? false ? _ticked.add(f.path) : _ticked.remove(f.path)),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                f.path.substring(f.path.lastIndexOf('/') + 1),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                              ),
                              Text(
                                '${f.path} · last opened (approx.) ${formatRelative(f.lastOpened)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11.5, color: AppColors.textFaint),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          formatBytes(f.bytes),
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                        IconButton(
                          tooltip: 'Open folder',
                          iconSize: 16,
                          onPressed: () => ref
                              .read(linkOpenerProvider)
                              .open(Uri.file(f.path.substring(0, f.path.lastIndexOf('/')))),
                          icon: const Icon(Icons.folder_open_outlined),
                        ),
                      ],
                    ),
                ],
              ),
            ),
        ],
      ),
      footer: Row(
        children: [
          Expanded(
            child: Text(
              _ticked.isEmpty ? 'Nothing ticked' : '${_ticked.length} ticked · ${formatBytes(size)}',
              style: const TextStyle(fontSize: 13),
            ),
          ),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
          const SizedBox(width: 8),
          FilledButton(
            key: const Key('large.trash'),
            onPressed: _busy || _ticked.isEmpty ? null : _trash,
            child: const Text('Move to Trash'),
          ),
        ],
      ),
    );
  }
}
