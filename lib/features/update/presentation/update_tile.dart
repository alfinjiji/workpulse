import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/app_theme.dart';
import 'update_controller.dart';

/// The sidebar card above Resources: "Update available" → Update now
/// (download, check, system password prompt) → "Restart to finish".
/// Hidden when there is nothing to install, or the user dismissed that
/// version.
class UpdateTile extends ConsumerWidget {
  const UpdateTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final release = ref.watch(latestReleaseProvider).value;
    final progress = ref.watch(updateControllerProvider);
    final dismissed = ref.watch(dismissedUpdateProvider);
    final updater = ref.watch(updaterProvider);
    final controller = ref.read(updateControllerProvider.notifier);

    final active = progress.step != UpdateStep.idle;
    if (release == null && !active) return const SizedBox.shrink();
    final version = progress.version ?? release!.version;
    if (!active && dismissed == version) return const SizedBox.shrink();
    final canInstall = updater.installKind == InstallKind.deb;
    void whatsNew() => context.go(AppRoute.update.path);

    final (String title, String text, Color tone) = switch (progress.step) {
      UpdateStep.idle => (
        'Update available',
        'WorkPulse $version · you have ${updater.currentVersion}',
        AppColors.accentSoft,
      ),
      UpdateStep.downloading => (
        'Downloading $version',
        '${(progress.progress * 100).round()}% · checking it after',
        AppColors.accentSoft,
      ),
      UpdateStep.installing => (
        'Installing $version',
        'Enter your password in the system prompt',
        AppColors.accentSoft,
      ),
      UpdateStep.installed => ('Update installed', 'Restart WorkPulse to use $version', AppColors.success),
      UpdateStep.failed => ('Update failed', progress.error ?? 'Something went wrong', AppColors.dangerText),
    };

    Widget primary(String label, VoidCallback? onPressed, Key key) => FilledButton(
      key: key,
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 30),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
      ),
      onPressed: onPressed,
      child: Text(label, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis),
    );
    final link = InkWell(
      key: const Key('update.tile.whatsNew'),
      borderRadius: BorderRadius.circular(4),
      onTap: whatsNew,
      child: const Padding(
        padding: EdgeInsets.symmetric(vertical: 2),
        child: Text("What's new →", style: TextStyle(fontSize: 11.5, color: AppColors.accentSoft)),
      ),
    );

    final actions = switch (progress.step) {
      UpdateStep.idle => [
        Expanded(
          child: primary(
            canInstall ? 'Update now' : 'View update',
            canInstall ? () => controller.start(release!) : whatsNew,
            const Key('update.tile.update'),
          ),
        ),
      ],
      UpdateStep.installed => [
        Expanded(child: primary('Restart to finish', controller.restart, const Key('update.tile.restart'))),
      ],
      UpdateStep.failed when release != null => [
        Expanded(
          child: primary('Try again', () => controller.start(release), const Key('update.tile.retry')),
        ),
      ],
      _ => const <Widget>[],
    };
    final showLink = progress.step == UpdateStep.idle || progress.step == UpdateStep.failed;

    return Container(
      key: const Key('update.tile'),
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 12),
      decoration: BoxDecoration(
        color: AppColors.accentBg,
        border: Border.all(color: const Color(0xFF2B3D66)),
        borderRadius: BorderRadius.circular(AppRadii.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                switch (progress.step) {
                  UpdateStep.installed => Icons.verified,
                  UpdateStep.failed => Icons.error_outline,
                  UpdateStep.installing => Icons.lock_open,
                  _ => Icons.system_update_alt,
                },
                size: 15,
                color: tone,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textStrong,
                  ),
                ),
              ),
              if (progress.step == UpdateStep.installing)
                const Padding(
                  padding: EdgeInsets.only(right: 6),
                  child: SizedBox.square(dimension: 12, child: CircularProgressIndicator(strokeWidth: 2)),
                )
              else if (!progress.busy)
                SizedBox.square(
                  dimension: 24,
                  child: IconButton(
                    key: const Key('update.tile.dismiss'),
                    tooltip: 'Hide until the next version',
                    padding: EdgeInsets.zero,
                    iconSize: 13,
                    color: AppColors.textFaint,
                    onPressed: () {
                      ref.read(dismissedUpdateProvider.notifier).dismiss(version);
                      if (progress.step == UpdateStep.failed) ref.invalidate(updateControllerProvider);
                    },
                    icon: const Icon(Icons.close),
                  ),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(left: 23, right: 6, top: 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted, height: 1.35),
                ),
                if (showLink) ...[const SizedBox(height: 2), link],
              ],
            ),
          ),
          if (progress.step == UpdateStep.downloading)
            Padding(
              padding: const EdgeInsets.only(top: 8, right: 6),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: progress.progress,
                  minHeight: 5,
                  backgroundColor: AppColors.navActive,
                ),
              ),
            ),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Row(children: actions),
            ),
          ],
        ],
      ),
    );
  }
}
