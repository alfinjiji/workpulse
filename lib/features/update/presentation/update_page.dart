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

  Future<void> _install({required bool restart}) async {
    try {
      await ref.read(updaterProvider).install(restart: restart);
      if (mounted) setState(() => _scheduled = true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _step = _Step.failed;
          _error = '$e';
        });
      }
    }
  }

  static Uri _releasePage(Release r) =>
      Uri.parse('https://github.com/alfinjiji/workpulse/releases/tag/v${r.version}');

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
            AsyncLoading() => const Center(
              child: Padding(
                padding: EdgeInsets.all(12),
                child: CircularProgressIndicator(semanticsLabel: 'Checking for updates'),
              ),
            ),
            AsyncError(:final error) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.cloud_off_outlined, size: 36, color: AppColors.textMuted),
                const SizedBox(height: 12),
                const Text(
                  "Couldn't check for updates",
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                Text(
                  error is AppFailure ? error.message : '$error',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
                const SizedBox(height: 14),
                OutlinedButton(
                  onPressed: () => ref.invalidate(latestReleaseProvider),
                  child: const Text('Try again'),
                ),
              ],
            ),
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
                  [
                    'You have ${updater.currentVersion}',
                    ?assetNameFor(updater.installKind, r.version),
                    if (r.sizeBytes > 0) formatBytes(r.sizeBytes, decimals: 0),
                  ].join(' · '),
                  style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
                ),
                const SizedBox(height: 18),
                const Text("WHAT'S NEW · FROM THE GITHUB RELEASE", style: AppText.overline),
                const SizedBox(height: 8),
                MarkdownView(r.notes),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => ref.read(linkOpenerProvider).open(_releasePage(r)),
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
                          'Update failed: $_error',
                          style: const TextStyle(color: AppColors.dangerText),
                        ),
                      ),
                    Row(
                      children: [
                        Expanded(
                          child: Text(switch (updater.installKind) {
                            InstallKind.appImage =>
                              'Your running containers keep running during the restart.',
                            InstallKind.deb =>
                              'Installed from the .deb: download it from the release page, then install it.',
                            InstallKind.dev => 'Development build: updates are not installed.',
                          }, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                        ),
                        if (updater.installKind == InstallKind.appImage)
                          FilledButton(
                            onPressed: () => _download(r),
                            child: const Text('Download and install'),
                          )
                        else
                          FilledButton(
                            onPressed: () => ref.read(linkOpenerProvider).open(_releasePage(r)),
                            child: Text(
                              updater.installKind == InstallKind.deb ? 'Download .deb' : 'Open on GitHub',
                            ),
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
                            onPressed: () => _install(restart: false),
                            child: const Text('Install on next launch'),
                          ),
                          const SizedBox(width: 10),
                          FilledButton(
                            onPressed: () => _install(restart: true),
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
