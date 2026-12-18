import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../features/update/presentation/update_banner.dart';
import '../layout/phone_scope.dart';
import '../project_colors.dart';
import '../providers.dart';
import '../router/routes.dart';
import '../theme/app_theme.dart';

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

  static const _projectScreens = {AppRoute.board, AppRoute.vault};

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(unreadCountProvider);
    final r = route;
    final title = switch (r) {
      null => 'WorkPulse',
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
              onPressed: () => context.go(phoneParent(r).path),
            ),
          Expanded(
            child: _projectScreens.contains(r)
                ? _ProjectTitle(title: title)
                : Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                  ),
          ),
          if (r == AppRoute.board || r == AppRoute.pulls) const _RefreshButton(),
          IconButton(
            key: const Key('phone.bell'),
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

/// "Board" with the selected project under it; tap to switch project.
class _ProjectTitle extends ConsumerWidget {
  const _ProjectTitle({required this.title});

  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final projects = ref.watch(projectsProvider).value ?? const <Project>[];
    final groups = ProjectGroup.of(projects);
    final selected = ref.watch(selectedProjectProvider);
    final current = groups.where((g) => g.contains(selected)).firstOrNull ?? groups.firstOrNull;

    final text = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          maxLines: 1,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, height: 1.1),
        ),
        if (current != null)
          Row(
            children: [
              ProjectSwatch(current.members.first.id),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  current.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
              ),
              if (groups.length > 1) const Icon(Icons.arrow_drop_down, size: 18, color: AppColors.textMuted),
            ],
          ),
      ],
    );
    if (groups.length < 2) return text;
    return InkWell(
      key: const Key('phone.project'),
      borderRadius: BorderRadius.circular(AppRadii.lg),
      onTap: () => unawaited(_pick(context, ref, groups, selected)),
      child: Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: text),
    );
  }

  Future<void> _pick(BuildContext context, WidgetRef ref, List<ProjectGroup> groups, String selected) async {
    final picked = await showModalBottomSheet<ProjectGroup>(
      context: context,
      backgroundColor: AppColors.surface,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('Project', style: AppText.dialogTitle),
            ),
            for (final g in groups)
              ListTile(
                key: Key('phone.project.${g.members.first.id}'),
                minTileHeight: 52,
                leading: ProjectSwatch(g.members.first.id),
                title: Text(g.name),
                trailing: g.contains(selected) ? const Icon(Icons.check, color: AppColors.accentSoft) : null,
                onTap: () => Navigator.pop(context, g),
              ),
          ],
        ),
      ),
    );
    if (picked != null && !picked.contains(selected)) {
      ref.read(selectedProjectProvider.notifier).select(picked.primary.id);
    }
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
    onPressed: _busy ? null : _refresh,
    icon: _busy
        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
        : const Icon(Icons.refresh, color: AppColors.textSecondary),
  );
}
