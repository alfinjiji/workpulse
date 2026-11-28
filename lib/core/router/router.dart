import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/auth/presentation/login_page.dart';
import '../../features/board/presentation/board_page.dart';
import '../../features/docker/presentation/local_projects_page.dart';
import '../../features/pulls/presentation/pulls_page.dart';
import '../../features/terminal/presentation/terminal_page.dart';
import '../../features/vault/presentation/vault_page.dart';
import '../providers.dart';
import '../shell/app_shell.dart';
import '../widgets/placeholder_page.dart';
import 'routes.dart';

GoRoute _route(AppRoute route, Widget Function() page) => GoRoute(
  path: route.path,
  pageBuilder: (context, state) => NoTransitionPage(key: state.pageKey, child: page()),
);

GoRoute _placeholder(AppRoute route, String task) =>
    _route(route, () => PlaceholderPage(route: route, task: task));

final routerProvider = Provider<GoRouter>((ref) {
  // Re-run the redirect whenever the signed-in account changes.
  final authChanged = ValueNotifier<int>(0);
  ref.listen(accountProvider, (_, _) => authChanged.value++);

  final router = GoRouter(
    initialLocation: AppRoute.board.path,
    refreshListenable: authChanged,
    redirect: (context, state) {
      final account = ref.read(accountProvider);
      if (account.isLoading && !account.hasValue) return null;
      final signedIn = account.value != null;
      final atLogin = state.uri.path == AppRoute.login.path;
      if (!signedIn && !atLogin) return AppRoute.login.path;
      if (signedIn && atLogin) return AppRoute.board.path;
      return null;
    },
    routes: [
      _route(AppRoute.login, LoginPage.new),
      ShellRoute(
        builder: (context, state, child) => AppShell(location: state.uri.path, child: child),
        routes: [
          _route(AppRoute.board, BoardPage.new),
          _route(AppRoute.pulls, PullsPage.new),
          _route(AppRoute.local, LocalProjectsPage.new),
          _route(AppRoute.terminal, TerminalPage.new),
          _route(AppRoute.vault, VaultPage.new),
          _placeholder(AppRoute.notes, '06 · #6'),
          _placeholder(AppRoute.settings, '06 · #6'),
          _placeholder(AppRoute.usage, '06 · #6'),
          _placeholder(AppRoute.notifications, '06 · #6'),
          _placeholder(AppRoute.update, '06 · #6'),
        ],
      ),
    ],
  );
  ref.onDispose(() {
    router.dispose();
    authChanged.dispose();
  });
  return router;
});
