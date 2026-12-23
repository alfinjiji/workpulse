import 'dart:async';

import '../background/background_check.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/docker/presentation/autostart_toast.dart';
import '../../features/notes/presentation/sticky_panel.dart';
import '../../features/notes/presentation/todo_panel.dart';
import '../../features/notifications/data/desktop_notifier.dart';
import '../../features/notifications/presentation/notification_actions.dart';
import '../../features/terminal/presentation/close_sessions_dialog.dart';
import '../../features/update/presentation/update_banner.dart';
import '../providers.dart';
import '../router/routes.dart';
import 'window_controls.dart';

import '../theme/app_theme.dart';
import '../layout/phone_scope.dart';
import 'phone_shell.dart';
import 'sidebar.dart';
import 'title_bar.dart';

/// Title bar on top, sidebar on the left, the current screen on the right.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.location, required this.child, this.query = const {}});

  final String location;

  /// The URL's query (`?view=` picks the Notes, Todos or Stickies title).
  final Map<String, String> query;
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
        // Back on screen (a phone mostly sits in the background): take in
        // what other devices synced meanwhile.
        unawaited(ref.read(notesSyncSchedulerProvider).value?.syncNow());
        unawaited(ref.read(configSyncSchedulerProvider).value?.syncNow());
        if (ref.read(vaultExistsProvider).value == false) ref.invalidate(vaultExistsProvider);
      },
      // Hidden or minimised: pollers slow down (an unfocused window is still shown).
      onStateChange: (s) => ref
          .read(appForegroundProvider.notifier)
          .set(s == AppLifecycleState.resumed || s == AppLifecycleState.inactive),
    );
    ref.read(autostartSyncProvider);
    ref.read(notificationSourcesProvider);
    ref.read(autoCleanProvider);
    // Sparklines and energy start counting when the app starts.
    if (ref.read(capabilitiesProvider).hasSystemMonitor) ref.listenManual(resourceHistoryProvider, (_, _) {});
    ref.read(pipelineNotificationsProvider);
    ref.read(crashReportingSyncProvider);
    // Stickies and todos can be edited from any screen, so sync starts here.
    ref.listenManual(notesSyncSchedulerProvider, (_, _) {});
    ref.listenManual(configSyncSchedulerProvider, (_, _) {});
    // Phone: PR and board checks every 15 minutes with the app closed.
    ref.read(backgroundScheduleProvider);
    // Marks deploys from this machine that a previous session left running as failed.
    if (ref.read(pipelinesEnabledProvider)) ref.read(localDeployerProvider);
    // The agent run loop starts once Agents (beta) is on (it idles while off).
    ref.listenManual(agentsEnabledProvider, (_, on) {
      if (on) ref.read(agentLoopProvider);
    }, fireImmediately: true);
    // The screen a crash happened on goes into its report.
    ref.read(crashReporterProvider).screen = () => mounted ? GoRouter.maybeOf(context)?.state.uri.path : null;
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

  static const _digits = [
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
    LogicalKeyboardKey.digit5,
    LogicalKeyboardKey.digit6,
    LogicalKeyboardKey.digit7,
    LogicalKeyboardKey.digit8,
    LogicalKeyboardKey.digit9,
  ];

  /// App-wide keys: Ctrl+1…9 the sidebar screens, Ctrl+, Settings,
  /// Ctrl+Shift+N notifications, Ctrl+Shift+S stickies, Ctrl+Shift+D todos,
  /// F5 / Ctrl+R refresh GitHub data.
  Map<ShortcutActivator, VoidCallback> _shortcuts() {
    final items = sidebarRoutes(
      ref.read(capabilitiesProvider),
      // Watched: turning the preview on or off renumbers the keys.
      pipelines: ref.watch(pipelinesEnabledProvider),
      agents: ref.watch(agentsEnabledProvider),
      hosted: ref.watch(hostedAppsEnabledProvider),
    );
    void refresh() {
      final id = ref.read(selectedProjectProvider);
      if (id.isNotEmpty) unawaited(ref.read(boardRepoProvider).refresh(id));
      ref.invalidate(pullsProvider);
    }

    return {
      for (final (i, r) in items.take(_digits.length).indexed)
        SingleActivator(_digits[i], control: true): () => context.go(r.path),
      const SingleActivator(LogicalKeyboardKey.comma, control: true): () =>
          context.go(AppRoute.settings.path),
      const SingleActivator(LogicalKeyboardKey.keyN, control: true, shift: true): () =>
          context.go(AppRoute.notifications.path),
      const SingleActivator(LogicalKeyboardKey.keyS, control: true, shift: true): () =>
          unawaited(showStickyPanel(context)),
      const SingleActivator(LogicalKeyboardKey.keyD, control: true, shift: true): () =>
          unawaited(showTodoPanel(context)),
      const SingleActivator(LogicalKeyboardKey.f5): refresh,
      const SingleActivator(LogicalKeyboardKey.keyR, control: true): refresh,
    };
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: _shortcuts(),
      child: Focus(autofocus: true, child: _scaffold()),
    );
  }

  Widget _scaffold() {
    if (MediaQuery.sizeOf(context).width < kPhoneBreakpoint) {
      return PhoneShell(location: location, query: widget.query, child: child);
    }
    return Scaffold(
      backgroundColor: AppColors.background,
      // Keeps clear of a phone's status and navigation bars; no insets on desktop.
      body: SafeArea(
        child: Column(
          children: [
            TitleBar(location: location),
            const UpdateBanner(),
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
      ),
    );
  }
}
