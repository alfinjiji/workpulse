import 'package:meta/meta.dart';

/// Where an app runs. Only this machine for now; SSH hosts come later.
enum HostedHostKind { local }

/// What WorkPulse remembers about an installed app. It holds vault entry ids,
/// never secret values, and stays on this machine.
@immutable
class HostedInstall {
  const HostedInstall({
    required this.appId,
    required this.composeProject,
    required this.folder,
    this.host = HostedHostKind.local,
    this.settings = const {},
    this.secretEntries = const {},
  });

  factory HostedInstall.fromJson(Map<String, dynamic> j) => HostedInstall(
    appId: j['appId'] as String,
    composeProject: j['composeProject'] as String,
    folder: j['folder'] as String,
    host: HostedHostKind.values.byName(j['host'] as String),
    settings: (j['settings'] as Map).cast<String, String>(),
    secretEntries: (j['secretEntries'] as Map).cast<String, String>(),
  );

  final String appId;
  final String composeProject;
  final String folder;
  final HostedHostKind host;
  final Map<String, String> settings;

  /// Secret file name → vault entry id.
  final Map<String, String> secretEntries;

  Map<String, dynamic> toJson() => {
    'appId': appId,
    'composeProject': composeProject,
    'folder': folder,
    'host': host.name,
    'settings': settings,
    'secretEntries': secretEntries,
  };
}

enum HostedCheckLevel { ok, warning, blocked }

/// One pre-install check, such as free disk.
@immutable
class HostedCheck {
  const HostedCheck(this.label, this.value, [this.level = HostedCheckLevel.ok]);
  final String label;
  final String value;
  final HostedCheckLevel level;
}

enum HostedState { stopped, starting, running, degraded }

@immutable
class HostedStatus {
  const HostedStatus({
    required this.state,
    this.publicReachable,
    this.pendingApprovals,
    this.account,
    this.problem,
  });

  /// Judged on this machine, from the containers and the local status route.
  final HostedState state;

  /// Whether the public address answers; null when it was not checked.
  final bool? publicReachable;
  final int? pendingApprovals;
  final String? account;
  final String? problem;
}

/// What a folder already holds, so installing over a hand-made setup keeps it.
@immutable
class HostedExisting {
  const HostedExisting({this.settings = const {}, this.secretFiles = const {}});

  /// Values already in `.env`.
  final Map<String, String> settings;

  /// Names of the files in `secrets/` that are not empty. Never their content.
  final Set<String> secretFiles;
}
