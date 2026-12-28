import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/agents/presentation/agents_page.dart';
import '../../features/agents/presentation/chats_page.dart';
import '../../features/agents/presentation/requirement_chat_page.dart';
import '../../features/auth/presentation/login_page.dart';
import '../../features/board/presentation/board_page.dart';
import '../../features/deployments/presentation/deployments_page.dart';
import '../../features/docker/presentation/local_projects_page.dart';
import '../../features/hosted/presentation/hosted_page.dart';
import '../../features/pulls/presentation/pulls_page.dart';
import '../../features/terminal/presentation/terminal_page.dart';
import '../../features/vault/presentation/vault_page.dart';
import '../../features/notes/presentation/notes_page.dart';
import '../../features/settings/presentation/settings_page.dart';
import '../../features/usage/presentation/system_page.dart';
import '../../features/notifications/presentation/notifications_page.dart';
import '../../features/update/presentation/update_page.dart';
import '../../features/servers/presentation/server_ops_page.dart';
import '../../features/servers/presentation/servers_page.dart';
import '../../features/projects/presentation/projects_page.dart';
import '../shell/more_page.dart';
import '../providers.dart';
import '../shell/app_shell.dart';
import 'routes.dart';

GoRoute _route(AppRoute route, Widget Function() page) => GoRoute(
  path: route.path,
  pageBuilder: (context, state) => NoTransitionPage(key: state.pageKey, child: page()),
);

final routerProvider = Provider<GoRouter>((ref) {
  // Re-run the redirect whenever the signed-in account changes.
  final authChanged = ValueNotifier<int>(0);
  ref.listen(accountProvider, (_, _) => authChanged.value++);
  // …and when the pipelines preview is turned off on a pipelines screen.
  ref.listen(pipelinesEnabledProvider, (_, _) => authChanged.value++);
  ref.listen(phoneDeploymentsProvider, (_, _) => authChanged.value++);
  // …and when Agents (beta) is turned off on an agents screen.
  ref.listen(agentsEnabledProvider, (_, _) => authChanged.value++);

  ref.listen(hostedAppsEnabledProvider, (_, _) => authChanged.value++);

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
      final route = AppRoute.fromLocation(state.uri.path);
      if (route != null && route.needsDocker && !ref.read(capabilitiesProvider).hasDocker) {
        return AppRoute.board.path;
      }
      if (route != null && route.needsHosted && !ref.read(hostedAppsEnabledProvider)) {
        return AppRoute.board.path;
      }
      if (route != null && route.needsSystem && !ref.read(capabilitiesProvider).hasSystemMonitor) {
        return AppRoute.board.path;
      }
      if (route != null &&
          route.needsPipelines &&
          !ref.read(pipelinesEnabledProvider) &&
          !(route == AppRoute.deployments && ref.read(phoneDeploymentsProvider))) {
        return AppRoute.board.path;
      }
      if (route != null &&
          route.needsAgents &&
          !ref.read(agentsEnabledProvider) &&
          !(route == AppRoute.chats && ref.read(phoneChatsProvider))) {
        return AppRoute.board.path;
      }
      return null;
    },
    routes: [
      _route(AppRoute.login, LoginPage.new),
      ShellRoute(
        builder: (context, state, child) =>
            AppShell(location: state.uri.path, query: state.uri.queryParameters, child: child),
        routes: [
          _route(AppRoute.board, BoardPage.new),
          _route(AppRoute.requirement, RequirementChatPage.new),
          _route(AppRoute.chats, ChatsPage.new),
          _route(AppRoute.agents, AgentsPage.new),
          _route(AppRoute.pulls, PullsPage.new),
          _route(AppRoute.deployments, DeploymentsPage.new),
          _route(AppRoute.local, LocalProjectsPage.new),
          _route(AppRoute.hosted, HostedPage.new),
          _route(AppRoute.fleet, ServerOpsPage.new),
          _route(AppRoute.terminal, TerminalPage.new),
          _route(AppRoute.vault, VaultPage.new),
          _route(AppRoute.notes, NotesPage.new),
          _route(AppRoute.settings, SettingsPage.new),
          _route(AppRoute.usage, SystemPage.new),
          _route(AppRoute.notifications, NotificationsPage.new),
          _route(AppRoute.update, UpdatePage.new),
          _route(AppRoute.servers, ServersPage.new),
          _route(AppRoute.more, MorePage.new),
          _route(AppRoute.projects, ProjectsPage.new),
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
