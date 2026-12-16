import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/router/routes.dart';

/// Runs a notification's button ([actionId]) or, with null, a click on the
/// notification itself. Used by the bell and by desktop pop-ups. Marks it read.
Future<void> runNotificationAction(
  BuildContext context,
  WidgetRef ref,
  AppNotification n,
  String? actionId,
) async {
  await ref.read(notificationCenterProvider).markRead(n.id);
  if (!context.mounted) return;
  final router = GoRouter.of(context);
  final messenger = ScaffoldMessenger.maybeOf(context);
  void selectProject() {
    if (n.projectId != null) ref.read(selectedProjectProvider.notifier).select(n.projectId!);
  }

  void say(AppResult<void> r, String ok) => messenger?.showSnackBar(
    SnackBar(
      content: Text(switch (r) {
        Ok() => ok,
        Err(:final error) => error.message,
      }),
    ),
  );

  switch (actionId) {
    case 'open-pr':
      router.go(AppRoute.pulls.path);
    case 'logs':
      router.go(AppRoute.local.path);
    case 'restart':
      router.go(AppRoute.local.path);
      final id = n.subject;
      if (id != null) say(await ref.read(dockerEngineProvider).restart(id), 'Restarting…');
    case 'retry':
      selectProject();
      router.go(AppRoute.board.path);
      final item = n.subject;
      if (n.projectId != null && item != null) {
        say(await ref.read(boardRepoProvider).retrySync(n.projectId!, item), 'Sent again');
      }
    case 'usage':
      router.go(AppRoute.usage.path);
    case 'notes':
      router.go(AppRoute.notes.path);
    case 'update':
      router.go(AppRoute.update.path);
    case 'deployments':
      selectProject();
      router.go(AppRoute.deployments.path);
    default:
      switch (n.category) {
        case NotificationCategory.pullRequests:
          router.go(AppRoute.pulls.path);
        case NotificationCategory.containers:
          router.go(n.actions.any((a) => a.id == 'usage') ? AppRoute.usage.path : AppRoute.local.path);
        case NotificationCategory.board:
          selectProject();
          router.go(AppRoute.board.path);
        case NotificationCategory.syncVault:
          router.go(AppRoute.notifications.path);
        case NotificationCategory.updates:
          router.go(AppRoute.update.path);
        case NotificationCategory.pipelines:
          selectProject();
          router.go(AppRoute.deployments.path);
        case NotificationCategory.system:
          router.go(AppRoute.usage.path);
      }
  }
}
