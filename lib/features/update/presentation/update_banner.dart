import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/app_theme.dart';
import 'update_controller.dart';

/// The bar under the title bar while an update needs attention: the install
/// (system password prompt), "Restart now", or why it failed.
class UpdateBanner extends ConsumerWidget {
  const UpdateBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final release = ref.watch(latestReleaseProvider).value;
    final progress = ref.watch(updateControllerProvider);
    final dismissed = ref.watch(dismissedUpdateProvider);
    final updater = ref.watch(updaterProvider);
    final controller = ref.read(updateControllerProvider.notifier);

    // "Available" and the download live in the sidebar's update tile; the
    // bar shows only what needs attention: the password prompt, the restart
    // and failures.
    if (progress.step == UpdateStep.idle || progress.step == UpdateStep.downloading) {
      return const SizedBox.shrink();
    }
    final version = progress.version ?? release?.version ?? '';
    // Dismissed: hidden until the next version (never mid-download or install).
    if (!progress.busy && dismissed == version) return const SizedBox.shrink();

    Widget button(String label, VoidCallback onPressed, {Key? key}) => FilledButton(
      key: key,
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 30),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
      ),
      onPressed: onPressed,
      child: Text(label),
    );
    Widget link(String label, VoidCallback onPressed) => TextButton(
      style: TextButton.styleFrom(minimumSize: const Size(0, 30), textStyle: const TextStyle(fontSize: 12)),
      onPressed: onPressed,
      child: Text(label),
    );
    void whatsNew() => context.go(AppRoute.update.path);

    final (IconData icon, Color color, String text, List<Widget> actions) = switch (progress.step) {
      UpdateStep.idle => (
        Icons.system_update_alt,
        AppColors.accentSoft,
        'WorkPulse $version is available. You have ${updater.currentVersion}.',
        [
          link("What's new", whatsNew),
          if (updater.installKind == InstallKind.deb)
            button('Update', () => controller.start(release!), key: const Key('update.banner.update')),
        ],
      ),
      UpdateStep.downloading => (
        Icons.downloading,
        AppColors.accentSoft,
        'Downloading WorkPulse $version… ${(progress.progress * 100).round()}%',
        const <Widget>[],
      ),
      UpdateStep.installing => (
        Icons.lock_open,
        AppColors.accentSoft,
        'Installing WorkPulse $version. Enter your password in the system prompt to continue.',
        const <Widget>[],
      ),
      UpdateStep.installed => (
        Icons.verified,
        AppColors.success,
        'WorkPulse $version is installed. Restart to start using it.',
        [button('Restart now', controller.restart, key: const Key('update.banner.restart'))],
      ),
      UpdateStep.failed => (
        Icons.error_outline,
        AppColors.dangerText,
        'Update to $version failed: ${progress.error}',
        [
          link('Install manually', whatsNew),
          if (release != null) button('Try again', () => controller.start(release)),
        ],
      ),
    };

    return Container(
      key: const Key('update.banner'),
      padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
      decoration: const BoxDecoration(
        color: Color(0xFF121A2B),
        border: Border(bottom: BorderSide(color: Color(0xFF2B3D66))),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              if (progress.step == UpdateStep.installing)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 10),
                  child: SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                ),
              for (final a in actions) Padding(padding: const EdgeInsets.only(left: 6), child: a),
              if (!progress.busy)
                IconButton(
                  tooltip: 'Dismiss update',
                  iconSize: 14,
                  visualDensity: VisualDensity.compact,
                  color: AppColors.textFaint,
                  onPressed: () {
                    ref.read(dismissedUpdateProvider.notifier).dismiss(version);
                    if (progress.step == UpdateStep.failed) ref.invalidate(updateControllerProvider);
                  },
                  icon: const Icon(Icons.close),
                )
              else
                const SizedBox(width: 8),
            ],
          ),
          if (progress.step == UpdateStep.downloading)
            Padding(
              padding: const EdgeInsets.only(top: 6, right: 10),
              child: LinearProgressIndicator(
                value: progress.progress,
                minHeight: 4,
                backgroundColor: AppColors.navActive,
              ),
            ),
        ],
      ),
    );
  }
}
