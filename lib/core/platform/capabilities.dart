import 'dart:io';

/// What this platform can do. Android leaves out Docker, compose, the
/// project switcher and the local PTY; their routes and buttons are hidden.
class Capabilities {
  const Capabilities({required this.hasDocker, required this.hasPty});

  factory Capabilities.current() {
    final desktop = Platform.isLinux || Platform.isMacOS;
    return Capabilities(hasDocker: desktop, hasPty: desktop);
  }

  static const linux = Capabilities(hasDocker: true, hasPty: true);
  static const android = Capabilities(hasDocker: false, hasPty: false);

  final bool hasDocker;
  final bool hasPty;
}
