import 'package:material_ui/material_ui.dart';

/// Every screen in the app. Sidebar items are the ones with [inSidebar].
enum AppRoute {
  board('/board', 'Board', Icons.view_week_outlined),
  pulls('/pulls', 'Pull requests', Icons.merge_outlined),
  deployments('/deployments', 'Deployments', Icons.rocket_launch_outlined, needsPipelines: true),
  local('/local', 'Local & Docker', Icons.inventory_2_outlined, needsDocker: true),
  terminal('/terminal', 'Terminal', Icons.terminal),
  vault('/vault', 'Vault', Icons.lock_outline),
  notes('/notes', 'Notes', Icons.sticky_note_2_outlined),
  settings('/settings', 'Settings', Icons.settings_outlined),
  usage('/usage', 'RAM and storage', Icons.memory, inSidebar: false, needsDocker: true),
  notifications('/notifications', 'Notifications', Icons.notifications_none, inSidebar: false),
  update('/update', 'App update', Icons.system_update_alt, inSidebar: false),
  login('/login', 'Sign in', Icons.login, inSidebar: false);

  const AppRoute(
    this.path,
    this.label,
    this.icon, {
    this.inSidebar = true,
    this.needsDocker = false,
    this.needsPipelines = false,
  });

  final String path;
  final String label;
  final IconData icon;
  final bool inSidebar;
  final bool needsDocker;

  /// Only shown (and routable) while the pipelines preview is on.
  final bool needsPipelines;

  static AppRoute? fromLocation(String location) {
    for (final r in values) {
      if (location == r.path || location.startsWith('${r.path}/')) return r;
    }
    return null;
  }
}
