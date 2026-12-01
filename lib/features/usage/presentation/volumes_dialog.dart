import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';

/// Docker volumes, reviewed one by one. Volumes can hold databases, so each
/// removal is confirmed on its own row and in-use volumes can't be removed.
class VolumesDialog extends ConsumerStatefulWidget {
  const VolumesDialog({super.key, required this.volumes});
  final List<VolumeUsage> volumes;

  @override
  ConsumerState<VolumesDialog> createState() => _VolumesDialogState();
}

class _VolumesDialogState extends ConsumerState<VolumesDialog> {
  late final List<VolumeUsage> _volumes = [...widget.volumes]
    ..sort((a, b) {
      if (a.orphaned != b.orphaned) return a.orphaned ? -1 : 1;
      return b.size.compareTo(a.size);
    });
  String? _confirming;
  String? _busy;
  String? _error;
  int _freed = 0;

  Future<void> _remove(VolumeUsage v) async {
    setState(() {
      _busy = v.name;
      _error = null;
    });
    final r = await ref.read(dockerEngineProvider).removeVolume(v.name);
    if (!mounted) return;
    setState(() {
      _busy = null;
      _confirming = null;
      switch (r) {
        case Ok():
          _volumes.remove(v);
          _freed += v.size;
        case Err(:final error):
          _error = error.message;
      }
    });
  }

  @override
  Widget build(BuildContext context) => AppDialog(
    title: 'Review volumes',
    width: 620,
    subtitle: const Text(
      'Removing a volume deletes its data for good. Volumes still used by a container are kept.',
      style: TextStyle(fontSize: 12, color: AppColors.textMuted),
    ),
    body: ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 420),
      child: _volumes.isEmpty
          ? const Padding(
              padding: EdgeInsets.all(24),
              child: Text('No volumes.', style: TextStyle(fontSize: 13, color: AppColors.textFaint)),
            )
          : ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              children: [
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(_error!, style: const TextStyle(fontSize: 12, color: AppColors.danger)),
                  ),
                for (final v in _volumes) _row(v),
              ],
            ),
    ),
    footer: Row(
      children: [
        if (_freed > 0)
          Text(
            'Freed ${formatBytes(_freed)}',
            style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
        const Spacer(),
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
      ],
    ),
  );

  Widget _row(VolumeUsage v) {
    final confirming = _confirming == v.name;
    final busy = _busy == v.name;
    return Container(
      key: Key('volume.${v.name}'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  v.name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontFamily: 'JetBrainsMono', fontSize: 12.5),
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    formatBytes(v.size),
                    v.project ?? 'no project',
                    v.orphaned
                        ? 'not used by any container'
                        : 'used by ${v.refCount} container${v.refCount == 1 ? '' : 's'}',
                  ].join(' · '),
                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (!v.orphaned)
            const StatusPill(label: 'In use', fg: AppColors.textMuted, bg: AppColors.column)
          else if (confirming) ...[
            TextButton(
              onPressed: busy ? null : () => setState(() => _confirming = null),
              child: const Text('Keep'),
            ),
            const SizedBox(width: 6),
            FilledButton(
              key: Key('volume.${v.name}.confirm'),
              style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
              onPressed: busy ? null : () => _remove(v),
              child: Text(busy ? 'Removing…' : 'Delete ${formatBytes(v.size)}'),
            ),
          ] else
            OutlinedButton(
              key: Key('volume.${v.name}.remove'),
              onPressed: _busy != null ? null : () => setState(() => _confirming = v.name),
              child: const Text('Remove…'),
            ),
        ],
      ),
    );
  }
}
