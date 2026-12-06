import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/router/routes.dart';
import 'update_controller.dart';

/// Checks GitHub for a newer release right now and says what it found:
/// up to date, a new version (with Update), or why the check failed.
Future<void> checkForUpdates(WidgetRef ref, BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  final router = GoRouter.of(context);
  final updater = ref.read(updaterProvider);
  final current = updater.currentVersion;
  String message;
  SnackBarAction? action;
  try {
    final release = await ref.refresh(latestReleaseProvider.future);
    if (release == null) {
      message = "You're up to date. WorkPulse $current is the latest version.";
    } else {
      message = 'WorkPulse ${release.version} is available. You have $current.';
      // A dismissed version comes back when asked for by hand.
      ref.read(dismissedUpdateProvider.notifier).undismiss();
      action = updater.installKind == InstallKind.deb
          ? SnackBarAction(
              label: 'Update now',
              onPressed: () => ref.read(updateControllerProvider.notifier).start(release),
            )
          : SnackBarAction(label: "What's new", onPressed: () => router.go(AppRoute.update.path));
    }
  } catch (e) {
    message = "Couldn't check for updates: ${e is AppFailure ? e.message : e}";
  }
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(key: const Key('update.checkResult'), content: Text(message), action: action, persist: false),
    );
}

/// "Checked 14:02" / "Checked 3 Dec, 14:02".
String formatCheckedAt(DateTime at, {DateTime? now}) {
  final n = now ?? DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  final time = '${two(at.hour)}:${two(at.minute)}';
  if (at.year == n.year && at.month == n.month && at.day == n.day) return 'checked $time';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return 'checked ${at.day} ${months[at.month - 1]}, $time';
}
