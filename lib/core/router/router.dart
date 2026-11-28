import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../shell/app_shell.dart';
import '../widgets/placeholder_page.dart';
import 'routes.dart';

GoRoute _page(AppRoute route, String task) => GoRoute(
  path: route.path,
  pageBuilder: (context, state) => NoTransitionPage(
    key: state.pageKey,
    child: PlaceholderPage(route: route, task: task),
  ),
);

final routerProvider = Provider<GoRouter>((ref) {
  final router = GoRouter(
    initialLocation: AppRoute.board.path,
    routes: [
      _page(AppRoute.login, '03 · #3'),
      ShellRoute(
        builder: (context, state, child) => AppShell(location: state.uri.path, child: child),
        routes: [
          _page(AppRoute.board, '03 · #3'),
          _page(AppRoute.pulls, '03 · #3'),
          _page(AppRoute.local, '04 · #4'),
          _page(AppRoute.terminal, '04 · #4'),
          _page(AppRoute.vault, '05 · #5'),
          _page(AppRoute.notes, '06 · #6'),
          _page(AppRoute.settings, '06 · #6'),
          _page(AppRoute.usage, '06 · #6'),
          _page(AppRoute.notifications, '06 · #6'),
          _page(AppRoute.update, '06 · #6'),
        ],
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
