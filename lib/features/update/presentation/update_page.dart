import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/link_opener.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/markdown_view.dart';
import 'update_check.dart';
import 'update_controller.dart';

/// What's new in the latest release, and Update (download, check, apt behind
/// the system password prompt, restart), or the manual apt steps.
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
                  onPressed: () => checkForUpdates(ref, context),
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
                if (ref.watch(lastUpdateCheckProvider) case final at?) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Last ${formatCheckedAt(at)}',
                    style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                  ),
                ],
                const SizedBox(height: 14),
                OutlinedButton(
                  key: const Key('update.page.checkAgain'),
                  onPressed: () => checkForUpdates(ref, context),
                  child: const Text('Check again'),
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
                    // The release's size is the .deb's; a phone downloads something else.
                    if (updater.installKind != InstallKind.apk) ...[
                      debAssetName(r.version),
                      if (r.sizeBytes > 0) formatBytes(r.sizeBytes, decimals: 0),
                    ],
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
                if (updater.installKind == InstallKind.dev)
                  const Text(
                    'Development build: install a release from GitHub to get updates.',
                    style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                  )
                else if (updater.installKind == InstallKind.apk) ...[
                  Text(
                    r.apkUrl == null
                        ? 'This release has no Android package. Open the release page to check for one later.'
                        : 'Download ${apkAssetName(r.version)}'
                              '${r.apkSizeBytes > 0 ? ' (${formatBytes(r.apkSizeBytes, decimals: 0)})' : ''}, then open it: '
                              'Android installs it over this version and keeps your data. The first time, allow your '
                              'browser to install apps when Android asks.',
                    style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (r.apkUrl case final apk?)
                        FilledButton.icon(
                          key: const Key('update.page.apk'),
                          onPressed: () => ref.read(linkOpenerProvider).open(apk),
                          icon: const Icon(Icons.download, size: 16),
                          label: const Text('Download APK'),
                        ),
                      OutlinedButton(
                        key: const Key('update.page.releasePage'),
                        onPressed: () => ref.read(linkOpenerProvider).open(_releasePage(r)),
                        child: const Text('Open release page'),
                      ),
                    ],
                  ),
                ] else ...[
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          switch (progress.step) {
                            UpdateStep.idle =>
                              'Downloads the package, checks it, and installs it with apt. '
                                  'Ubuntu asks for your password once.',
                            UpdateStep.downloading => 'Downloading… ${(progress.progress * 100).round()}%',
                            UpdateStep.installing => 'Installing. Enter your password in the system prompt.',
                            UpdateStep.installed => 'Version ${progress.version} is installed.',
                            UpdateStep.failed => 'Update failed: ${progress.error}',
                          },
                          style: TextStyle(
                            fontSize: 12,
                            color: progress.step == UpdateStep.failed
                                ? AppColors.dangerText
                                : AppColors.textMuted,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      if (progress.step == UpdateStep.installed)
                        FilledButton(onPressed: controller.restart, child: const Text('Restart now'))
                      else
                        FilledButton(
                          key: const Key('update.page.update'),
                          onPressed: progress.busy ? null : () => controller.start(r),
                          child: Text(progress.step == UpdateStep.failed ? 'Try again' : 'Update'),
                        ),
                    ],
                  ),
                  if (progress.step == UpdateStep.downloading) ...[
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: progress.progress,
                      minHeight: 6,
                      backgroundColor: AppColors.navActive,
                    ),
                  ],
                  const SizedBox(height: 20),
                  const Text('OR INSTALL IT YOURSELF', style: AppText.overline),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: () => ref.read(linkOpenerProvider).open(_releasePage(r)),
                      icon: const Icon(Icons.download, size: 16),
                      label: Text('Download ${debAssetName(r.version)}'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  _Command(aptInstallCommand(r.version)),
                ],
              ],
            ),
          },
        ),
      ),
    );
  }
}

/// A shell command with a copy button.
class _Command extends ConsumerWidget {
  const _Command(this.command);

  final String command;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Container(
    key: const Key('update.command'),
    padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
    decoration: BoxDecoration(
      color: AppColors.background,
      border: Border.all(color: AppColors.borderStrong),
      borderRadius: BorderRadius.circular(AppRadii.md),
    ),
    child: Row(
      children: [
        Expanded(
          child: SelectableText(command, style: const TextStyle(fontFamily: 'JetBrainsMono', fontSize: 12)),
        ),
        IconButton(
          tooltip: 'Copy command',
          iconSize: 16,
          onPressed: () async {
            await ref.read(linkOpenerProvider).copy(command);
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Command copied')));
            }
          },
          icon: const Icon(Icons.copy),
        ),
      ],
    ),
  );
}
