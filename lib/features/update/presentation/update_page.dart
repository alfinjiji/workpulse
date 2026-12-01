import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/link_opener.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/markdown_view.dart';

/// What's new in the latest release, and how to install it: download the
/// `.deb` from the release page, then install it with apt.
class UpdatePage extends ConsumerWidget {
  const UpdatePage({super.key});

  static Uri _releasePage(Release r) =>
      Uri.parse('https://github.com/alfinjiji/workpulse/releases/tag/v${r.version}');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
                    debAssetName(r.version),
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
                if (updater.installKind == InstallKind.dev)
                  const Text(
                    'Development build: install a release from GitHub to get updates.',
                    style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                  )
                else ...[
                  const Text(
                    '1. Download the package',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.icon(
                      onPressed: () => ref.read(linkOpenerProvider).open(_releasePage(r)),
                      icon: const Icon(Icons.download, size: 16),
                      label: Text('Download ${debAssetName(r.version)}'),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    '2. Install it from the folder you saved it in',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  _Command(aptInstallCommand(r.version)),
                  const SizedBox(height: 10),
                  const Text(
                    'Then reopen WorkPulse. Your settings, notes and running containers are kept.',
                    style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                  ),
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
