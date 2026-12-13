import 'dart:io';

/// What this platform can do. Android leaves out everything that needs this
/// machine's own tools (Docker, a local shell, local agents and deploys) and
/// the desktop window; the routes, buttons and background work behind a
/// missing capability are hidden or never started.
class Capabilities {
  const Capabilities({
    required this.hasDocker,
    required this.hasPty,
    required this.hasLocalAgents,
    required this.hasLocalDeploy,
    required this.hasWindowControls,
  });

  factory Capabilities.current() => Platform.isLinux || Platform.isMacOS ? linux : android;

  static const linux = Capabilities(
    hasDocker: true,
    hasPty: true,
    hasLocalAgents: true,
    hasLocalDeploy: true,
    hasWindowControls: true,
  );
  static const android = Capabilities(
    hasDocker: false,
    hasPty: false,
    hasLocalAgents: false,
    hasLocalDeploy: false,
    hasWindowControls: false,
  );

  /// Local & Docker, compose, the project switcher and the usage screen.
  final bool hasDocker;

  /// Shells on this machine, and the folders and `~/.ssh` they work in.
  final bool hasPty;

  /// Agent runs on this machine (Agents and Chats).
  final bool hasLocalAgents;

  /// The pipelines preview: deploys from this machine and runner hosts.
  final bool hasLocalDeploy;

  /// A window of our own to minimise, maximise, close and drag.
  final bool hasWindowControls;
}
