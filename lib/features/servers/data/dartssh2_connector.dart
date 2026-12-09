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
    this.execIdle = const Duration(minutes: 1),
  }) : _vault = vault,
       _logSessions = logSessions ?? (() => false),
       _logDir = logDir;

  final VaultRepo _vault;
  final bool Function() _logSessions;
  final String? _logDir;
  final Duration keepAlive;
  final Duration timeout;

  /// How long an [exec] connection stays open for the next command (polls
  /// every 15 s reuse one instead of signing in each time).
  final Duration execIdle;
  final _execClients = <String, _ExecClient>{};

  @override
  Future<AppResult<SshExecResult>> exec(
    ServerProfile server,
    String command, {
    Duration timeout = const Duration(seconds: 20),
    List<int>? stdin,
  }) async {
    if (!_vault.isUnlocked) {
      _dropExec(server.id);
      return const Err(VaultFailure('Unlock the vault to reach the host: its SSH key is stored there'));
    }
    final key = _execKey(server);
    final cached = _execClients[server.id];
    if (cached != null && (cached.key != key || cached.client.isClosed)) _dropExec(server.id);
    final reused = _execClients[server.id];
    if (reused != null) {
      final r = await _run(reused, command, timeout, server, stdin);
      // A dropped connection gets one fresh try.
      if (r case Err(error: SshFailure(message: final m)) when m.startsWith(_lostPrefix)) {
        _dropExec(server.id);
      } else {
        return r;
      }
    }
    // Concurrent commands share one login. (A block body: returning the
    // removed future from whenComplete would make it wait for itself.)
    final c = await (_execLogins[server.id] ??= _execLogin(server, key).whenComplete(() {
      _execLogins.remove(server.id);
    }));
    return switch (c) {
      Ok(:final value) => _run(value, command, timeout, server, stdin),
      Err(:final error) => Err(error),
    };
  }

  final _execLogins = <String, Future<AppResult<_ExecClient>>>{};

  Future<AppResult<_ExecClient>> _execLogin(ServerProfile server, String key) async {
    final secret = await _secret(server);
    if (secret case Err(:final error)) return Err(error);
    final login = await _login(server, secret.valueOrNull!, acceptUnpinned: false);
    if (login case Err(:final error)) return Err(error);
    _dropExec(server.id);
    return Ok(_execClients[server.id] = _ExecClient(key, login.valueOrNull!));
  }

  static const _lostPrefix = 'Lost the connection';

  Future<AppResult<SshExecResult>> _run(
    _ExecClient c,
    String command,
    Duration timeout,
    ServerProfile server,
    List<int>? stdin,
  ) async {
    c.idle?.cancel();
    c.busy++;
    try {
      final session = await c.client.execute(command);
      if (stdin != null) {
        // Then end-of-file, so `cat > file` / `tar x` finish.
        session.stdin.add(Uint8List.fromList(stdin));
        unawaited(session.stdin.close());
      }
      final out = BytesBuilder(copy: false), err = BytesBuilder(copy: false);
      final drained = Future.wait([
        session.stdout.listen(out.add).asFuture<void>(),
        session.stderr.listen(err.add).asFuture<void>(),
      ]);
      await Future.wait([session.done, drained]).timeout(timeout);
      if (--c.busy == 0) c.idle = Timer(execIdle, () => _dropExec(server.id, only: c));
      return Ok(
        SshExecResult(
          exitCode: session.exitCode,
          stdout: utf8.decode(out.takeBytes(), allowMalformed: true),
          stderr: utf8.decode(err.takeBytes(), allowMalformed: true),
        ),
      );
    } on TimeoutException {
      _dropExec(server.id, only: c);
      return Err(SshFailure('${server.address} did not answer within ${timeout.inSeconds} s'));
    } on Object catch (e) {
      _dropExec(server.id, only: c);
      return Err(SshFailure('$_lostPrefix to ${server.address}: ${_short(e)}'));
    }
  }

  /// A cached connection is only reused for the same login and pinned key.
  static String _execKey(ServerProfile s) =>
      [s.host, s.port, s.user, s.authKind.name, s.vaultRef, s.hostKeyFingerprint].join('|');

  void _dropExec(String serverId, {_ExecClient? only}) {
    final c = _execClients[serverId];
    if (c == null || (only != null && !identical(c, only))) return;
    _execClients.remove(serverId);
    c.idle?.cancel();
    c.client.close();
  }

  /// Closes the connections kept for [exec].
  void dispose() {
    for (final id in [..._execClients.keys]) {
      _dropExec(id);
    }
  }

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
  Future<AppResult<HostKey>> test(ServerProfile server, String secret) async {
    HostKey? seen;
    final r = await _login(server, secret, acceptUnpinned: true, onHostKey: (k) => seen = k);
    switch (r) {
      case Err(:final error):
        return Err(error);
      case Ok(:final value):
        unawaited(value.close());
        return Ok(seen!);
    }
  }

  @override
  Future<AppResult<TerminalSession>> open(ServerProfile server) async {
    if (!_vault.isUnlocked) {
      return const Err(VaultFailure('Unlock the vault to connect: the key is stored there'));
    }
    final secret = await _secret(server);
    if (secret case Err(:final error)) return Err(error);
    final login = await _login(server, secret.valueOrNull!, acceptUnpinned: false);
    if (login case Err(:final error)) return Err(error);
    final client = login.valueOrNull!;
    try {
      final command = server.startupCommand?.trim() ?? '';
      // `ssh -t host "<command>"`: a pty plus the command instead of a shell.
      final session = command.isEmpty
          ? await client.shell(pty: const SSHPtyConfig())
          : await client.execute(command, pty: const SSHPtyConfig());
      return Ok(SshTerminalSession(client, session, log: _openLog(server)));
    } on Object catch (e) {
      unawaited(client.close());
      return Err(SshFailure("Signed in to ${server.address} but couldn't start the terminal: ${_short(e)}"));
    }
  }

  /// Connects and authenticates. The host key must match the pinned one;
  /// with [acceptUnpinned] (Test connection) any key is accepted while
  /// nothing is pinned yet.
  Future<AppResult<SSHClient>> _login(
    ServerProfile server,
    String secret, {
    required bool acceptUnpinned,
    void Function(HostKey)? onHostKey,
  }) async {
    List<SSHKeyPair>? identities;
    if (server.authKind == SshAuthKind.key) {
      try {
        identities = SSHKeyPair.fromPem(secret);
      } on Object {
        return const Err(
          SshFailure("The stored key isn't a readable private key; edit the server and pick the key again"),
        );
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
      onPasswordRequest: server.authKind == SshAuthKind.password ? () => secret : null,
      onVerifyHostKey: (type, fp) {
        final shown = presented = utf8.decode(fp);
        onHostKey?.call(HostKey(type: type, fingerprint: shown));
        return switch (checkHostKey(server.hostKeyFingerprint, shown)) {
          HostKeyCheck.match => true,
          HostKeyCheck.notPinned => acceptUnpinned,
          HostKeyCheck.mismatch => false,
        };
      },
    );
    try {
      await client.authenticated.timeout(timeout * 2);
      return Ok(client);
    } on Object catch (e) {
      unawaited(client.close());
      final shown = presented;
      if (shown != null) {
        switch (checkHostKey(server.hostKeyFingerprint, shown)) {
          case HostKeyCheck.mismatch:
            return Err(SshFailure(hostKeyChangedMessage(server, shown)));
          case HostKeyCheck.notPinned when !acceptUnpinned:
            return const Err(
              SshFailure('No pinned host key: edit the server and test the connection to pin it'),
            );
          case _:
            break;
        }
      }
      if (e is SSHAuthError) {
        return Err(
          SshFailure(
            server.authKind == SshAuthKind.key
                ? '${server.address} rejected the SSH key (authentication failed). Check the user name and '
                      "that this key is in the server's ~/.ssh/authorized_keys"
                : '${server.address} rejected the password (authentication failed)',
          ),
        );
      }
      if (e is TimeoutException) return Err(SshFailure('Signing in to ${server.address} timed out'));
      return Err(SshFailure('SSH to ${server.address} failed: ${_short(e)}'));
    }
  }

  /// The key or password from the vault. Says what went wrong instead of
  /// guessing: a missing entry, an undecryptable one or an unreachable Sheet
  /// need different fixes.
  Future<AppResult<String>> _secret(ServerProfile server) async {
    // `reveal` needs the row loaded; listing the project loads it.
    final listed = await _vault.list(server.projectId);
    if (listed case Err(:final error)) {
      return Err(VaultFailure("Couldn't read the vault for ${server.projectId}: ${error.message}"));
    }
    if (!listed.valueOrNull!.any((e) => e.id == server.vaultRef)) {
      return Err(
        NotFoundFailure(
          'The ${server.authKind == SshAuthKind.key ? 'SSH key' : 'password'} for ${server.name} is not in '
          'the vault (project ${server.projectId}). Edit the server and pick the key again to store it.',
        ),
      );
    }
    final r = await _vault.reveal(server.vaultRef);
    if (r case Err(:final error)) {
      return Err(VaultFailure("Couldn't open the vault entry for ${server.name}: ${error.message}"));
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

class _ExecClient {
  _ExecClient(this.key, this.client);
  final String key;
  final SSHClient client;
  Timer? idle;

  /// Commands running on it now; it only idles out at 0.
  var busy = 0;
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
