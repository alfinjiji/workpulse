import 'package:meta/meta.dart';

import 'vault.dart';

enum SshAuthKind { key, password }

@immutable
class ServerProfile {
  const ServerProfile({
    required this.id,
    required this.projectId,
    required this.name,
    required this.env,
    required this.host,
    required this.user,
    required this.authKind,
    required this.vaultRef,
    this.port = 22,
    this.hostKeyFingerprint,
    this.startupCommand,
  });
  final String id;
  final String projectId;
  final String name;
  final VaultEnv env;
  final String host;
  final int port;
  final String user;
  final SshAuthKind authKind;

  /// Id of the vault entry holding the key or password. Never the secret.
  final String vaultRef;

  /// Pinned SHA256 fingerprint; null until first saved.
  final String? hostKeyFingerprint;

  /// Runs instead of the login shell (like `ssh -t host "<command>"`), e.g.
  /// `cd /srv/app/current && exec bash`. Null or blank → the login shell.
  final String? startupCommand;

  ServerProfile copyWith({
    String? projectId,
    String? name,
    VaultEnv? env,
    String? host,
    int? port,
    String? user,
    SshAuthKind? authKind,
    String? vaultRef,
    String? hostKeyFingerprint,
    String? startupCommand,
  }) => ServerProfile(
    id: id,
    projectId: projectId ?? this.projectId,
    name: name ?? this.name,
    env: env ?? this.env,
    host: host ?? this.host,
    port: port ?? this.port,
    user: user ?? this.user,
    authKind: authKind ?? this.authKind,
    vaultRef: vaultRef ?? this.vaultRef,
    hostKeyFingerprint: hostKeyFingerprint ?? this.hostKeyFingerprint,
    startupCommand: startupCommand ?? this.startupCommand,
  );

  bool get isProd => env == VaultEnv.prod;
  String get address => port == 22 ? '$user@$host' : '$user@$host:$port';
}

@immutable
class HostKey {
  const HostKey({required this.type, required this.fingerprint});
  final String type;

  /// `SHA256:…`
  final String fingerprint;
}

/// What a command run over SSH (no PTY) printed, and how it exited.
@immutable
class SshExecResult {
  const SshExecResult({required this.exitCode, this.stdout = '', this.stderr = ''});

  /// Null when the server didn't report one (e.g. killed by a signal).
  final int? exitCode;
  final String stdout;
  final String stderr;

  bool get ok => exitCode == 0;
}

/// A private key file found in ~/.ssh.
@immutable
class LocalSshKey {
  const LocalSshKey({
    required this.path,
    required this.type,
    required this.fingerprint,
    required this.hasPassphrase,
  });
  final String path;
  final String type;
  final String fingerprint;
  final bool hasPassphrase;
}

enum HostKeyCheck { match, mismatch, notPinned }

/// Compares the key a server presents with the pinned one. Only an exact
/// match may connect.
HostKeyCheck checkHostKey(String? pinned, String presented) {
  if (pinned == null || pinned.isEmpty) return HostKeyCheck.notPinned;
  return pinned == presented ? HostKeyCheck.match : HostKeyCheck.mismatch;
}

/// The message shown when a server's host key is not the pinned one.
String hostKeyChangedMessage(ServerProfile s, String presented) =>
    'Host key for ${s.host} changed. Pinned ${s.hostKeyFingerprint}, the server sent $presented. '
    'This can mean someone is intercepting the connection, so WorkPulse refused to connect. '
    'If the server was rebuilt, test the connection and save it again to re-pin.';
