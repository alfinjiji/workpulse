import 'package:material_ui/material_ui.dart';

/// Every screen in the app. Sidebar items are the ones with [inSidebar].
enum AppRoute {
  board('/board', 'Board', Icons.view_week_outlined),
  // Before [chats] so `/chats/new` is matched here, not as a chat.
  requirement('/chats/new', 'New requirement', Icons.edit_note, inSidebar: false, needsAgents: true),
  chats('/chats', 'Chats', Icons.forum_outlined, needsAgents: true),
  agents('/agents', 'Agents', Icons.smart_toy_outlined, needsAgents: true),
  pulls('/pulls', 'Pull requests', Icons.merge_outlined),
  deployments('/deployments', 'Deployments', Icons.rocket_launch_outlined, needsPipelines: true),
  local('/local', 'Local & Docker', Icons.inventory_2_outlined, needsDocker: true),
  hosted('/hosted', 'Hosted apps', Icons.cloud_outlined, needsDocker: true, needsHosted: true),
  // Desktop: health and cleanup of linked servers (the phone's `servers` lists them).
  fleet('/fleet', 'Servers', Icons.dns_outlined),
  terminal('/terminal', 'Terminal', Icons.terminal),
  vault('/vault', 'Vault', Icons.lock_outline),
  notes('/notes', 'Notes', Icons.sticky_note_2_outlined),
  settings('/settings', 'Settings', Icons.settings_outlined),
  usage('/usage', 'System', Icons.monitor_heart_outlined, inSidebar: false, needsSystem: true),
  notifications('/notifications', 'Notifications', Icons.notifications_none, inSidebar: false),
  update('/update', 'App update', Icons.system_update_alt, inSidebar: false),
  // The phone's bottom bar: server profiles, and everything not on the bar.
  servers('/servers', 'Servers', Icons.dns_outlined, inSidebar: false),
  more('/more', 'More', Icons.menu, inSidebar: false),
  projects('/projects', 'Projects', Icons.folder_outlined, inSidebar: false),
  login('/login', 'Sign in', Icons.login, inSidebar: false);

  const AppRoute(
    this.path,
    this.label,
    this.icon, {
    this.inSidebar = true,
    this.needsDocker = false,
    this.needsSystem = false,
    this.needsPipelines = false,
    this.needsAgents = false,
    this.needsHosted = false,
  });

  final String path;
  final String label;
  final IconData icon;
  final bool inSidebar;
  final bool needsDocker;

  /// Only on machines that can read their own CPU, battery and disks.
  final bool needsSystem;

  /// Only shown (and routable) while the pipelines preview is on.
  final bool needsPipelines;

  /// Only shown (and routable) while Agents (beta) is on.
  final bool needsAgents;

  /// Only shown (and routable) while the Hosted apps preview is on.
  final bool needsHosted;

  static AppRoute? fromLocation(String location) {
    for (final r in values) {
      if (location == r.path || location.startsWith('${r.path}/')) return r;
    }
    return null;
  }
}
