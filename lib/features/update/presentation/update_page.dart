import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/link_opener.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/markdown_view.dart';

enum _Step { idle, downloading, ready, failed }

/// What's new in the latest release, then download → verify → restart.
class UpdatePage extends ConsumerStatefulWidget {
  const UpdatePage({super.key});

  @override
  ConsumerState<UpdatePage> createState() => _UpdatePageState();
}

class _UpdatePageState extends ConsumerState<UpdatePage> {
  _Step _step = _Step.idle;
  double _progress = 0;
  String? _error;
  bool _scheduled = false;
  StreamSubscription<double>? _sub;

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _download(Release r) {
    setState(() {
      _step = _Step.downloading;
      _progress = 0;
      _error = null;
    });
    _sub = ref
        .read(updaterProvider)
        .download(r)
        .listen(
          (p) => setState(() => _progress = p),
          onError: (Object e) => setState(() {
            _step = _Step.failed;
            _error = '$e';
          }),
          onDone: () {
            if (mounted && _step == _Step.downloading) setState(() => _step = _Step.ready);
          },
        );
  }

  @override
  Widget build(BuildContext context) {
    final release = ref.watch(latestReleaseProvider);
    final updater = ref.watch(updaterProvider);
    final r = release.value;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Container(
          width: 560,
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: AppColors.surface,
            border: Border.all(color: AppColors.borderStrong),
            borderRadius: BorderRadius.circular(AppRadii.xxl),
          ),
          child: switch (release) {
            AsyncLoading() => const Center(child: CircularProgressIndicator()),
            _ when r == null => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.verified_outlined, size: 36, color: AppColors.success),
                const SizedBox(height: 12),
                Text(
                  "You're up to date · ${updater.currentVersion}",
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
              ],
            ),
            _ => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'WorkPulse ${r.version}',
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  'You have ${updater.currentVersion} · workpulse-${r.version}-x86_64.AppImage · ${formatBytes(r.sizeBytes, decimals: 0)}',
                  style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
                ),
                const SizedBox(height: 18),
                const Text("WHAT'S NEW · FROM THE GITHUB RELEASE", style: AppText.overline),
                const SizedBox(height: 8),
                MarkdownView(r.notes),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => ref
                        .read(linkOpenerProvider)
                        .open(Uri.parse('https://github.com/alfinjiji/workpulse/releases/tag/v${r.version}')),
                    child: const Text('Full release notes on GitHub ↗'),
                  ),
                ),
                const Divider(height: 28),
                ...switch (_step) {
                  _Step.idle || _Step.failed => [
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Text(
                          'Download failed: $_error',
                          style: const TextStyle(color: AppColors.dangerText),
                        ),
                      ),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Your running containers keep running during the restart.',
                            style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                          ),
                        ),
                        FilledButton(
                          onPressed: () => _download(r),
                          child: const Text('Download and install'),
                        ),
                      ],
                    ),
                  ],
                  _Step.downloading => [
                    LinearProgressIndicator(
                      value: _progress,
                      minHeight: 6,
                      backgroundColor: AppColors.navActive,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Downloading… ${formatBytes((r.sizeBytes * _progress).round(), decimals: 0)} / ${formatBytes(r.sizeBytes, decimals: 0)}',
                      style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                    ),
                  ],
                  _Step.ready => [
                    Row(
                      children: [
                        const Icon(Icons.verified, size: 18, color: AppColors.success),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Downloaded and checksum verified',
                            style: TextStyle(fontSize: 13, color: AppColors.successText),
                          ),
                        ),
                        Text(
                          '${formatBytes(r.sizeBytes, decimals: 0)} / ${formatBytes(r.sizeBytes, decimals: 0)}',
                          style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    if (_scheduled)
                      const Text(
                        'Installs the next time WorkPulse starts.',
                        style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                      )
                    else
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          OutlinedButton(
                            onPressed: () => setState(() => _scheduled = true),
                            child: const Text('Install on next launch'),
                          ),
                          const SizedBox(width: 10),
                          FilledButton(
                            onPressed: updater.installAndRestart,
                            child: const Text('Restart now'),
                          ),
                        ],
                      ),
                  ],
                },
              ],
            ),
          },
        ),
      ),
    );
  }
}
