import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../providers.dart';
import '../router/routes.dart';
import '../theme/app_theme.dart';
import '../widgets/status_dot.dart';
import 'window_controls.dart';

/// The app's own title bar: drag area, running-project pill, bell and
/// window controls (the window is frameless).
class TitleBar extends ConsumerWidget {
  const TitleBar({super.key, required this.location});

  final String location;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controls = ref.watch(windowControlsProvider);
    final unread = ref.watch(unreadCountProvider);
    final hasDocker = ref.watch(capabilitiesProvider).hasDocker;
    final bellActive = location.startsWith(AppRoute.notifications.path);

    return Container(
      height: 44,
      padding: const EdgeInsets.only(right: 8),
      decoration: const BoxDecoration(
        color: AppColors.titleBar,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          // Only the empty area drags the window, so buttons react instantly.
          Expanded(
            child: GestureDetector(
              key: const Key('titlebar.dragArea'),
              behavior: HitTestBehavior.opaque,
              onPanStart: (_) => controls.startDrag(),
              onDoubleTap: controls.toggleMaximize,
              child: const Padding(
                padding: EdgeInsets.only(left: 14),
                child: Row(
                  children: [
                    Icon(Icons.monitor_heart_outlined, size: 16, color: AppColors.accent),
                    SizedBox(width: 10),
                    Text(
                      'WorkPulse',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textBody),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (hasDocker) const RunningProjectPill(),
          const SizedBox(width: 6),
          Tooltip(
            message: unread == 1 ? '1 unread notification' : '$unread unread notifications',
            child: _BarButton(
              key: const Key('titlebar.bell'),
              semanticLabel: '$unread unread notifications',
              active: bellActive,
              onPressed: () => context.go(AppRoute.notifications.path),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  const Icon(Icons.notifications_none, size: 19),
                  if (unread > 0)
                    Positioned(
                      top: -1,
                      right: -1,
                      child: Container(
                        key: const Key('titlebar.unreadDot'),
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: AppColors.danger,
                          shape: BoxShape.circle,
                          border: Border.all(color: AppColors.titleBar, width: 2),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Container(
            width: 1,
            height: 20,
            margin: const EdgeInsets.symmetric(horizontal: 4),
            color: AppColors.borderStrong,
          ),
          _BarButton(
            semanticLabel: 'Minimise',
            onPressed: controls.minimize,
            child: const Icon(Icons.remove, size: 16),
          ),
          _BarButton(
            semanticLabel: 'Maximise',
            onPressed: controls.toggleMaximize,
            child: const Icon(Icons.crop_square, size: 14),
          ),
          _BarButton(
            semanticLabel: 'Close',
            onPressed: controls.close,
            child: const Icon(Icons.close, size: 16),
          ),
        ],
      ),
    );
  }
}

/// Green pill with the running project, or "No project running".
class RunningProjectPill extends ConsumerWidget {
  const RunningProjectPill({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(switchStateProvider).value ?? const SwitchIdle();
    final (label, detail, dot, fg, bg, border, tooltip) = switch (state) {
      SwitchActive(:final project, :final since) => _activeLook(ref, state.stack, project, since),
      SwitchStarting(:final project, :final running, :final total) => (
        project.groupName,
        'starting $running/$total',
        AppColors.warning,
        AppColors.text,
        AppColors.surface,
        AppColors.borderInput,
        'Starting ${project.name}…',
      ),
      SwitchStopping(:final from) => (
        from.name,
        'stopping',
        AppColors.warning,
        AppColors.text,
        AppColors.surface,
        AppColors.borderInput,
        'Stopping ${from.name}…',
      ),
      SwitchFailed(:final project, :final failure) => (
        project.name,
        'failed',
        AppColors.danger,
        AppColors.dangerText,
        AppColors.surface,
        AppColors.dangerBorder,
        failure.message,
      ),
      SwitchIdle() => (
        'No project running',
        null,
        AppColors.idle,
        AppColors.textMuted,
        Colors.transparent,
        AppColors.borderInput,
        'Start a project from Local & Docker',
      ),
    };

    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: detail == null ? label : 'Local project: $label, $detail',
        child: InkWell(
          key: const Key('titlebar.pill'),
          borderRadius: BorderRadius.circular(999),
          onTap: () => context.go(AppRoute.local.path),
          child: Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                StatusDot(dot, size: 9, glow: state is SwitchActive),
                const SizedBox(width: 8),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: detail == null ? FontWeight.w400 : FontWeight.w600,
                    color: fg,
                  ),
                ),
                if (detail != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    detail,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: state is SwitchActive ? const Color(0xFF7FE0B0) : AppColors.textMuted,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  (String, String?, Color, Color, Color, Color, String) _activeLook(
    WidgetRef ref,
    List<Project> stack,
    Project project,
    DateTime since,
  ) {
    final containers = [for (final p in stack) ...?ref.watch(containersProvider(p.composeProject)).value];
    final running = containers.where((c) => c.isRunning).length;
    final all = running == containers.length;
    return (
      project.groupName,
      '$running/${containers.length} running',
      all ? AppColors.success : AppColors.warning,
      const Color(0xFFDDF5EA),
      AppColors.successBg,
      AppColors.successBorder,
      'Running locally · up ${formatUptime(DateTime.now().difference(since))} · click for Docker details',
    );
  }
}

String formatUptime(Duration d) {
  if (d.inDays > 0) return '${d.inDays}d ${d.inHours % 24}h';
  if (d.inHours > 0) return '${d.inHours}h ${d.inMinutes % 60}m';
  return '${d.inMinutes}m';
}

class _BarButton extends StatelessWidget {
  const _BarButton({
    super.key,
    required this.semanticLabel,
    required this.onPressed,
    required this.child,
    this.active = false,
  });

  final String semanticLabel;
  final VoidCallback onPressed;
  final Widget child;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        hoverColor: const Color(0xFF1A2130),
        onTap: onPressed,
        child: Container(
          width: 36,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? AppColors.navActive : null,
            borderRadius: BorderRadius.circular(7),
          ),
          child: IconTheme(
            data: IconThemeData(color: active ? AppColors.textStrong : AppColors.textNav),
            child: child,
          ),
        ),
      ),
    );
  }
}
