import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/link_opener.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/markdown_view.dart';
import 'update_controller.dart';

/// What's new in the latest release, then download → verify → install, and
/// restart when convenient. The work itself lives in [UpdateController] so it
/// carries on (and can start on its own) when this page is closed.
class UpdatePage extends ConsumerWidget {
  const UpdatePage({super.key});

  static Uri _releasePage(Release r) =>
      Uri.parse('https://github.com/alfinjiji/workpulse/releases/tag/v${r.version}');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final release = ref.watch(latestReleaseProvider);
    final updater = ref.watch(updaterProvider);
    final progress = ref.watch(updateControllerProvider);
    final controller = ref.read(updateControllerProvider.notifier);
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
                ...switch (progress.step) {
                  UpdateStep.idle || UpdateStep.failed => [
                    if (progress.error != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Text(
                          'Update failed: ${progress.error}',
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
                            onPressed: () => controller.start(r),
                            child: Text(progress.error == null ? 'Download and install' : 'Try again'),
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
                  UpdateStep.downloading => [
                    LinearProgressIndicator(
                      value: progress.progress,
                      minHeight: 6,
                      backgroundColor: AppColors.navActive,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Downloading… ${formatBytes((r.sizeBytes * progress.progress).round(), decimals: 0)} / ${formatBytes(r.sizeBytes, decimals: 0)}',
                      style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                    ),
                  ],
                  UpdateStep.installed => [
                    Row(
                      children: [
                        const Icon(Icons.verified, size: 18, color: AppColors.success),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Version ${progress.version} is installed (checksum verified). '
                            'It starts the next time you open WorkPulse.',
                            style: const TextStyle(fontSize: 13, color: AppColors.successText),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton(onPressed: controller.restart, child: const Text('Restart now')),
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
