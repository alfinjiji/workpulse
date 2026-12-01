import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:path/path.dart' as p;
import 'package:workpulse_core/workpulse_core.dart';

/// SSH over `dartssh2`. The host key must match the pinned fingerprint
/// exactly; anything else is refused before authenticating. The key or
/// password comes from the (unlocked) vault and only lives in memory.
class DartSsh2Connector implements SshConnector {
  DartSsh2Connector({
    required VaultRepo vault,
    bool Function()? logSessions,
    String? logDir,
    this.keepAlive = const Duration(seconds: 15),
    this.timeout = const Duration(seconds: 10),
  }) : _vault = vault,
       _logSessions = logSessions ?? (() => false),
       _logDir = logDir;

  final VaultRepo _vault;
  final bool Function() _logSessions;
  final String? _logDir;
  final Duration keepAlive;
  final Duration timeout;

  @override
  Future<AppResult<HostKey>> probe(String host, int port) async {
    final SSHSocket socket;
    try {
      socket = await SSHSocket.connect(host, port, timeout: timeout);
    } on Object catch (e) {
      return Err(SshFailure("Couldn't reach $host:$port (${_short(e)})"));
    }
    final seen = Completer<HostKey>();
    final client = SSHClient(
      socket,
      username: 'workpulse-probe',
      keepAliveInterval: null,
      onVerifyHostKey: (type, fp) {
        if (!seen.isCompleted) seen.complete(HostKey(type: type, fingerprint: utf8.decode(fp)));
        return false; // never log in: we only want the key
      },
    );
    try {
      final key = await Future.any<HostKey?>([
        seen.future,
        client.done.then((_) => null, onError: (_) => null),
      ]).timeout(timeout);
      return key == null ? Err(SshFailure('$host:$port did not offer an SSH host key')) : Ok(key);
    } on TimeoutException {
      return Err(SshFailure('$host:$port did not answer in time'));
    } finally {
      unawaited(client.close());
    }
  }

  @override
  Future<AppResult<TerminalSession>> open(ServerProfile server) async {
    if (!_vault.isUnlocked) {
      return const Err(VaultFailure('Unlock the vault to connect: the key is stored there'));
    }
    final secret = await _secret(server);
    if (secret case Err(:final error)) return Err(error);
    final value = secret.valueOrNull!;

    List<SSHKeyPair>? identities;
    if (server.authKind == SshAuthKind.key) {
      try {
        identities = SSHKeyPair.fromPem(value);
      } on Object {
        return const Err(SshFailure("The stored key can't be read; add the server again"));
      }
    }

    final SSHSocket socket;
    try {
      socket = await SSHSocket.connect(server.host, server.port, timeout: timeout);
    } on Object catch (e) {
      return Err(SshFailure("Couldn't reach ${server.host}:${server.port} (${_short(e)})"));
    }
    String? presented;
    final client = SSHClient(
      socket,
      username: server.user,
      keepAliveInterval: keepAlive,
      authTimeout: timeout,
      identities: identities,
      onPasswordRequest: server.authKind == SshAuthKind.password ? () => value : null,
      onVerifyHostKey: (_, fp) {
        presented = utf8.decode(fp);
        return checkHostKey(server.hostKeyFingerprint, presented!) == HostKeyCheck.match;
      },
    );
    try {
      await client.authenticated.timeout(timeout * 2);
      final session = await client.shell(pty: const SSHPtyConfig());
      return Ok(SshTerminalSession(client, session, log: _openLog(server)));
    } on Object catch (e) {
      unawaited(client.close());
      final shown = presented;
      if (shown != null) {
        switch (checkHostKey(server.hostKeyFingerprint, shown)) {
          case HostKeyCheck.mismatch:
            return Err(SshFailure(hostKeyChangedMessage(server, shown)));
          case HostKeyCheck.notPinned:
            return const Err(SshFailure('No pinned host key: test the connection and save the server again'));
          case HostKeyCheck.match:
            break;
        }
      }
      if (e is SSHAuthError) {
        return Err(
          SshFailure('${server.address} rejected the ${server.authKind.name} (authentication failed)'),
        );
      }
      return Err(SshFailure('SSH to ${server.address} failed: ${_short(e)}'));
    }
  }

  Future<AppResult<String>> _secret(ServerProfile server) async {
    // `reveal` needs the row loaded; listing the project loads it.
    final listed = await _vault.list(server.projectId);
    if (listed case Err(:final error)) return Err(error);
    final r = await _vault.reveal(server.vaultRef);
    if (r is Err) {
      return const Err(NotFoundFailure('The vault entry for this server is gone; add the server again'));
    }
    return r;
  }

  IOSink? _openLog(ServerProfile s) {
    final dir = _logDir;
    if (dir == null || !_logSessions()) return null;
    try {
      Directory(dir).createSync(recursive: true);
      final stamp = DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first;
      final f = File(p.join(dir, '${s.name.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '-')}-$stamp.log'))
        ..createSync();
      Process.runSync('chmod', ['600', f.path]);
      return f.openWrite(mode: FileMode.append);
    } on Object {
      return null;
    }
  }

  static String _short(Object e) => switch (e) {
    SocketException(:final message, :final osError) => osError?.message ?? message,
    TimeoutException() => 'timed out',
    _ => '$e',
  };
}

/// A shell channel on an SSH connection. Exits with [kConnectionLost] when
/// the connection drops instead of the shell ending.
class SshTerminalSession implements TerminalSession {
  SshTerminalSession(this._client, this._session, {IOSink? log}) : _log = log {
    final out = StreamController<Uint8List>.broadcast();
    void add(Uint8List b) {
      out.add(b);
      _log?.add(b);
    }

    var open = 2;
    void done() {
      if (--open == 0) unawaited(out.close());
    }

    _session.stdout.listen(add, onDone: done, onError: (_) => done());
    _session.stderr.listen(add, onDone: done, onError: (_) => done());
    output = out.stream;

    exitCode =
        Future.any<int>([
          _session.done.then((_) => _session.exitCode ?? (_closed ? 0 : kConnectionLost)),
          _client.done.then((_) => _closed ? 0 : kConnectionLost, onError: (_) => kConnectionLost),
        ]).catchError((_) => kConnectionLost).whenComplete(() async {
          await _log?.flush();
          await _log?.close();
        });
  }

  final SSHClient _client;
  final SSHSession _session;
  final IOSink? _log;
  bool _closed = false;

  @override
  late final Stream<Uint8List> output;

  @override
  late final Future<int> exitCode;

  @override
  void write(Uint8List input) {
    if (!_closed) _session.write(input);
  }

  @override
  void resize(int cols, int rows) {
    if (!_closed && cols > 0 && rows > 0) _session.resizeTerminal(cols, rows);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _session.close();
    await _client.close();
  }
}
