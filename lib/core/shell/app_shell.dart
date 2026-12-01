import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/docker/presentation/autostart_toast.dart';
import '../../features/notifications/data/desktop_notifier.dart';
import '../../features/notifications/presentation/notification_actions.dart';
import '../../features/terminal/presentation/close_sessions_dialog.dart';
import '../providers.dart';
import 'window_controls.dart';

import '../theme/app_theme.dart';
import 'sidebar.dart';
import 'title_bar.dart';

/// Title bar on top, sidebar on the left, the current screen on the right.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.location, required this.child});

  final String location;
  final Widget child;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Refresh GitHub data when the window regains focus.
    _lifecycle = AppLifecycleListener(
      onResume: () {
        final id = ref.read(selectedProjectProvider);
        if (id.isNotEmpty) ref.read(boardRepoProvider).refresh(id);
      },
    );
    ref.read(autostartSyncProvider);
    ref.read(notificationSourcesProvider);
    _taps = ref.read(desktopNotifierProvider)?.taps.listen(_onDesktopTap);
    _window = ref.read(windowControlsProvider)..closeGuard = () => confirmEndSessions(context, ref);
    ref.listenManual(autostartProjectProvider, (_, next) {
      final project = next.value;
      if (project != null && mounted) showAutostartToast(context, ref, project);
    });
  }

  late final WindowControls _window;
  StreamSubscription<Object?>? _taps;

  /// A desktop pop-up (or one of its buttons) was clicked.
  Future<void> _onDesktopTap(NotificationTap tap) async {
    unawaited(_window.focus());
    final list = await ref.read(notificationCenterProvider).watch().first;
    final n = list.where((n) => n.id == tap.notificationId).firstOrNull;
    if (n == null || !mounted) return;
    await runNotificationAction(context, ref, n, tap.actionId);
  }

  @override
  void dispose() {
    unawaited(_taps?.cancel());
    _window.closeGuard = null;
    _lifecycle.dispose();
    super.dispose();
  }

  String get location => widget.location;
  Widget get child => widget.child;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Column(
        children: [
          TitleBar(location: location),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Sidebar(location: location),
                Expanded(child: child),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
