import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../features/notes/presentation/notes_controller.dart';
import '../../features/settings/presentation/settings_page.dart'
    show settingsDetailOpenProvider, settingsTabProvider;
import '../../features/update/presentation/update_banner.dart';
import '../layout/phone_scope.dart';
import '../providers.dart';
import '../router/routes.dart';
import '../theme/app_theme.dart';
import 'phone_project_switcher.dart';

/// The bottom bar's tabs, in order.
enum PhoneTab {
  board(AppRoute.board, 'Board', Icons.view_week_outlined, Icons.view_week),
  pulls(AppRoute.pulls, 'PRs', Icons.merge_outlined, Icons.merge),
  servers(AppRoute.servers, 'Servers', Icons.dns_outlined, Icons.dns),
  vault(AppRoute.vault, 'Vault', Icons.lock_outline, Icons.lock),
  more(AppRoute.more, 'More', Icons.menu, Icons.menu);

  const PhoneTab(this.route, this.label, this.icon, this.selectedIcon);
  final AppRoute route;
  final String label;
  final IconData icon;
  final IconData selectedIcon;

  /// The tab a screen belongs to: everything not on the bar lives under More.
  static PhoneTab of(AppRoute? route) => switch (route) {
    AppRoute.board => board,
    AppRoute.pulls => pulls,
    AppRoute.servers || AppRoute.terminal => servers,
    AppRoute.vault => vault,
    _ => more,
  };
}

/// Screens reached from More go back to More; the tabs go back to the board.
AppRoute phoneParent(AppRoute? route) => switch (route) {
  AppRoute.board || null => AppRoute.board,
  AppRoute.terminal => AppRoute.servers,
  AppRoute.pulls || AppRoute.servers || AppRoute.vault || AppRoute.more => AppRoute.board,
  _ => AppRoute.more,
};

/// Lets a screen take the phone's back button first (close an open note, a
/// run's detail) before the shell walks up to the parent screen.
class PhoneBackHandler extends StatefulWidget {
  const PhoneBackHandler({super.key, required this.active, required this.onBack, required this.child});

  /// Whether back should go to [onBack] right now.
  final bool active;
  final VoidCallback onBack;
  final Widget child;

  static final _stack = <_PhoneBackHandlerState>[];

  /// Gives back to the innermost active handler; false when none took it.
  static bool handle() {
    for (final h in _stack.reversed) {
      if (h.widget.active) {
        h.widget.onBack();
        return true;
      }
    }
    return false;
  }

  @override
  State<PhoneBackHandler> createState() => _PhoneBackHandlerState();
}

class _PhoneBackHandlerState extends State<PhoneBackHandler> {
  @override
  void initState() {
    super.initState();
    PhoneBackHandler._stack.add(this);
  }

  @override
  void dispose() {
    PhoneBackHandler._stack.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Phone layout (below [kPhoneBreakpoint]): app bar, the screen at full
/// width, and a bottom bar. The terminal goes full screen without the bar.
class PhoneShell extends ConsumerWidget {
  const PhoneShell({super.key, required this.location, required this.child, this.query = const {}});

  final String location;
  final Map<String, String> query;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final route = AppRoute.fromLocation(location);
    final tab = PhoneTab.of(route);
    final fullScreen = route == AppRoute.terminal;
    final updateWaiting = ref.watch(latestReleaseProvider).value != null;

    return PopScope(
      // Back walks up to the board before it leaves the app.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || PhoneBackHandler.handle()) return;
        if (route == AppRoute.board) {
          unawaited(SystemNavigator.pop());
        } else {
          context.go(phoneParent(route).path);
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              if (!fullScreen) PhoneAppBar(route: route, view: query['view']),
              const UpdateBanner(),
              Expanded(
                child: PhoneScope(
                  phone: true,
                  child: MediaQuery.removePadding(context: context, removeTop: true, child: child),
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: fullScreen
            ? null
            : NavigationBar(
                key: const Key('phone.nav'),
                height: 64,
                backgroundColor: AppColors.sidebar,
                indicatorColor: AppColors.accentBg,
                surfaceTintColor: Colors.transparent,
                labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                selectedIndex: tab.index,
                onDestinationSelected: (i) => context.go(PhoneTab.values[i].route.path),
                destinations: [
                  for (final t in PhoneTab.values)
                    NavigationDestination(
                      key: Key('phone.nav.${t.name}'),
                      icon: t == PhoneTab.more && updateWaiting
                          ? Badge(smallSize: 7, backgroundColor: AppColors.accent, child: Icon(t.icon))
                          : Icon(t.icon),
                      selectedIcon: Icon(t.selectedIcon, color: AppColors.accentSoft),
                      label: t.label,
                    ),
                ],
              ),
      ),
    );
  }
}

/// Title (with the project under it on project screens), refresh and the bell.
class PhoneAppBar extends ConsumerWidget {
  const PhoneAppBar({super.key, required this.route, this.view});

  final AppRoute? route;

  /// The Notes screen's `?view=`.
  final String? view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(unreadCountProvider);
    final r = route;
    final settingsSection = r == AppRoute.settings && ref.watch(settingsDetailOpenProvider)
        ? ref.watch(settingsTabProvider)
        : null;
    final title = switch (r) {
      null => 'WorkPulse',
      AppRoute.settings when settingsSection != null => settingsSection.shortLabel,
      AppRoute.notes => switch (view) {
        'todos' => 'Todos',
        'sticky' => 'Stickies',
        _ => 'Notes',
      },
      _ when PhoneTab.of(r).route == r => PhoneTab.of(r).label,
      _ => r.label,
    };
    final showBack = r != null && !PhoneTab.values.any((t) => t.route == r);

    return Container(
      key: const Key('phone.appBar'),
      height: 60,
      padding: EdgeInsets.only(left: showBack ? 4 : 16, right: 4),
      decoration: const BoxDecoration(
        color: AppColors.background,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          if (showBack)
            IconButton(
              key: const Key('phone.back'),
              tooltip: 'Back',
              icon: const Icon(Icons.arrow_back),
              // Same as the system back: an open section or note closes first.
              onPressed: () {
                if (!PhoneBackHandler.handle()) context.go(phoneParent(r).path);
              },
            ),
          Expanded(
            child: switch (PhoneProjectScope.of(r)) {
              final scope? => PhoneProjectTitle(title: title, scope: scope),
              null => Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
            },
          ),
          if (r == AppRoute.board || r == AppRoute.pulls) const _RefreshButton(),
          _NotesShortcuts(current: r == AppRoute.notes ? (view ?? 'notes') : null),
          IconButton(
            key: const Key('phone.bell'),
            visualDensity: VisualDensity.compact,
            tooltip: unread == 1 ? '1 unread notification' : '$unread unread notifications',
            onPressed: () => context.go(AppRoute.notifications.path),
            icon: Badge(
              isLabelVisible: unread > 0,
              label: Text(unread > 99 ? '99+' : '$unread'),
              backgroundColor: AppColors.danger,
              child: Icon(
                r == AppRoute.notifications ? Icons.notifications : Icons.notifications_none,
                color: AppColors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Stickies, notes and todos from any screen, like the desktop title bar:
/// each opens its page, the open one is lit, and counts ride as badges.
class _NotesShortcuts extends ConsumerWidget {
  const _NotesShortcuts({required this.current});

  /// The Notes screen's view when it is the one showing, else null.
  final String? current;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stickies = ref.watch(stickiesProvider.select((s) => s.value?.length ?? 0));
    final todos = ref.watch(todosProvider.select((t) => t.value?.where((x) => !x.done).length ?? 0));

    Widget item(String view, String label, IconData icon, IconData selectedIcon, int count, String tooltip) {
      final on = current == view;
      return IconButton(
        key: Key('phone.shortcut.$view'),
        tooltip: tooltip,
        visualDensity: VisualDensity.compact,
        isSelected: on,
        style: IconButton.styleFrom(backgroundColor: on ? AppColors.accentBg : null),
        onPressed: on ? null : () => context.go('${AppRoute.notes.path}?view=$view'),
        icon: Badge(
          isLabelVisible: count > 0,
          label: Text(count > 99 ? '99+' : '$count'),
          backgroundColor: AppColors.avatar,
          textColor: AppColors.text,
          child: Icon(on ? selectedIcon : icon, color: on ? AppColors.accent : AppColors.textSecondary),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        item(
          'sticky',
          'Stickies',
          Icons.sticky_note_2_outlined,
          Icons.sticky_note_2,
          stickies,
          stickies == 1 ? 'Sticky notes, 1' : 'Sticky notes, $stickies',
        ),
        item('notes', 'Notes', Icons.description_outlined, Icons.description, 0, 'Notes'),
        item(
          'todos',
          'Todos',
          Icons.check_circle_outline,
          Icons.check_circle,
          todos,
          todos == 1 ? 'Todos, 1 open' : 'Todos, $todos open',
        ),
      ],
    );
  }
}

/// Fetches the selected project's board and the pull requests now.
class _RefreshButton extends ConsumerStatefulWidget {
  const _RefreshButton();

  @override
  ConsumerState<_RefreshButton> createState() => _RefreshButtonState();
}

class _RefreshButtonState extends ConsumerState<_RefreshButton> {
  bool _busy = false;

  Future<void> _refresh() async {
    final projects = ref.read(projectsProvider).value ?? const <Project>[];
    final selected = ref.read(selectedProjectProvider);
    final id = ProjectGroup.find(projects, selected)?.primary.id ?? selected;
    setState(() => _busy = true);
    final results = await Future.wait([
      if (id.isNotEmpty) ref.read(boardRepoProvider).refresh(id),
      ref.read(pullRepoProvider).refresh(),
    ]);
    if (!mounted) return;
    setState(() => _busy = false);
    final failure = results.map((r) => r.errorOrNull).nonNulls.firstOrNull;
    if (failure != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(failure.message)));
    }
  }

  @override
  Widget build(BuildContext context) => IconButton(
    key: const Key('phone.refresh'),
    tooltip: 'Refresh from GitHub',
    visualDensity: VisualDensity.compact,
    onPressed: _busy ? null : _refresh,
    icon: _busy
        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
        : const Icon(Icons.refresh, color: AppColors.textSecondary),
  );
}
