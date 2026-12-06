/// Real SSH against a local sshd (the `ssh-integration` CI job sets it up).
///
/// Runs only with `WORKPULSE_SSH_IT=1`. Expects `wptest@127.0.0.1:2222` with
/// password `wp-test-pass-123` and `test/fixtures/ssh/id_ed25519.pub` in its
/// authorized_keys.
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/features/servers/data/dartssh2_connector.dart';
import 'package:workpulse/features/servers/data/ssh_key_scanner.dart';
import 'package:workpulse_core/workpulse_core.dart';

final _enabled = Platform.environment['WORKPULSE_SSH_IT'] == '1';
const _host = '127.0.0.1';
const _port = 2222;
const _password = 'wp-test-pass-123';

void main() {
  if (!_enabled) {
    test('ssh integration (set WORKPULSE_SSH_IT=1)', () {}, skip: 'needs a local sshd');
    return;
  }
  late EncryptedVaultRepo vault;
  late DartSsh2Connector ssh;
  late String pinned;
  late String keyRef, passRef;
  late Directory logs;
  var log = false;

  setUpAll(() async {
    HttpOverrides.global = null;
    logs = await Directory.systemTemp.createTemp('wp-ssh-logs');
    vault = EncryptedVaultRepo(
      MemoryVaultStore(),
      newKdf: () => KdfParams(salt: randomBytes(16), memoryKiB: 64, iterations: 1),
    );
    await vault.create('integration test');
    final pem = SshKeyScanner().readPrivateKey('test/fixtures/ssh/id_ed25519').valueOrNull!;
    keyRef = (await vault.add(
      'it',
      NewSecret(env: VaultEnv.prod, label: 'local SSH key', kind: SecretKind.sshKey, secret: pem),
    )).valueOrNull!.id;
    passRef = (await vault.add(
      'it',
      const NewSecret(
        env: VaultEnv.dev,
        label: 'local password',
        kind: SecretKind.password,
        secret: _password,
      ),
    )).valueOrNull!.id;
    ssh = DartSsh2Connector(vault: vault, logSessions: () => log, logDir: logs.path);
    pinned = (await ssh.probe(_host, _port)).valueOrNull!.fingerprint;
  });

  tearDownAll(() => logs.delete(recursive: true));

  ServerProfile server({
    SshAuthKind auth = SshAuthKind.key,
    String? fp,
    String user = 'wptest',
    String? startup,
    String? vaultRef,
  }) => ServerProfile(
    id: 'it-local',
    projectId: 'it',
    name: 'local',
    env: auth == SshAuthKind.key ? VaultEnv.prod : VaultEnv.dev,
    host: _host,
    port: _port,
    user: user,
    authKind: auth,
    vaultRef: vaultRef ?? (auth == SshAuthKind.key ? keyRef : passRef),
    hostKeyFingerprint: fp ?? pinned,
    startupCommand: startup,
  );

  Future<String> run(TerminalSession s, String command, Pattern until) async {
    final buf = StringBuffer();
    final done = Completer<void>();
    final sub = s.output.listen((b) {
      buf.write(utf8.decode(b, allowMalformed: true));
      if (buf.toString().contains(until) && !done.isCompleted) done.complete();
    });
    s.write(Uint8List.fromList(utf8.encode('$command\n')));
    await done.future.timeout(const Duration(seconds: 15));
    await sub.cancel();
    return buf.toString();
  }

  test('probe returns the server host key as ssh-keygen prints it', () {
    final expected =
        Process.runSync('ssh-keygen', ['-lf', '/etc/ssh/ssh_host_ed25519_key.pub']).stdout as String;
    expect(expected, contains(pinned));
  });

  test('key login: a PTY shell that resizes and exits cleanly', () async {
    final s = (await ssh.open(server())).valueOrNull!;
    expect(await run(s, 'echo user=\$(whoami) tty=\$(tty)', 'tty=/dev/pts'), contains('user=wptest'));
    s.resize(120, 40);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(await run(s, 'stty size', '40 120'), contains('40 120'));
    s.write(Uint8List.fromList(utf8.encode('exit 0\n')));
    expect(await s.exitCode.timeout(const Duration(seconds: 10)), 0);
  });

  test('password login', () async {
    final s = (await ssh.open(server(auth: SshAuthKind.password))).valueOrNull!;
    expect(await run(s, 'echo pw-ok', 'pw-ok'), contains('pw-ok'));
    await s.close();
  });

  test('a changed host key is refused before logging in', () async {
    final r = await ssh.open(server(fp: 'SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'));
    expect(r.errorOrNull, isA<SshFailure>());
    expect(r.errorOrNull!.message, contains('Host key for $_host changed'));
    expect(r.errorOrNull!.message, contains(pinned));
  });

  test('wrong user is an authentication failure', () async {
    final r = await ssh.open(server(user: 'nobody-here'));
    expect(r.errorOrNull?.message, contains('authentication failed'));
  });

  test('a dropped connection exits with kConnectionLost', () async {
    final s = (await ssh.open(server(auth: SshAuthKind.password))).valueOrNull!;
    // Kill this session's sshd process from inside it.
    s.write(
      Uint8List.fromList(
        utf8.encode(
          r'kill -9 $PPID'
          '\n',
        ),
      ),
    );
    expect(await s.exitCode.timeout(const Duration(seconds: 15)), kConnectionLost);
  });

  test('session log: output only, readable only by the owner', () async {
    log = true;
    final s = (await ssh.open(server(auth: SshAuthKind.password))).valueOrNull!;
    log = false;
    await run(s, 'echo logged-line', 'logged-line\r\n');
    s.write(Uint8List.fromList(utf8.encode('exit\n')));
    await s.exitCode.timeout(const Duration(seconds: 10));
    final file = logs.listSync().whereType<File>().single;
    expect(file.readAsStringSync(), contains('logged-line'));
    expect(file.statSync().modeString(), 'rw-------');
  });

  test('Test connection signs in and returns the host key, even before it is pinned', () async {
    final pem = SshKeyScanner().readPrivateKey('test/fixtures/ssh/id_ed25519').valueOrNull!;
    final r = await ssh.test(server(fp: ''), pem);
    expect(r.valueOrNull?.fingerprint, pinned);
  });

  test('Test connection fails when the server rejects the key', () async {
    final other = SshKeyScanner().readPrivateKey('test/fixtures/ssh/legacy_rsa').valueOrNull!;
    final r = await ssh.test(server(fp: ''), other);
    expect(r.errorOrNull?.message, contains('rejected the SSH key'));
  });

  test('Run on connect: the command runs in a pty instead of the login shell', () async {
    final s = (await ssh.open(server(startup: 'cd /tmp && exec bash'))).valueOrNull!;
    expect(await run(s, 'echo dir=\$(pwd) tty=\$(tty)', 'tty=/dev/pts'), contains('dir=/tmp'));
    s.write(Uint8List.fromList(utf8.encode('exit 0\n')));
    expect(await s.exitCode.timeout(const Duration(seconds: 10)), 0);
  });

  test('a missing vault entry says so instead of failing to log in', () async {
    final r = await ssh.open(server(vaultRef: 'it/not-there'));
    expect(r.errorOrNull?.message, contains('is not in the vault (project it)'));
  });

  test('a locked vault refuses to connect', () async {
    vault.lock();
    expect((await ssh.open(server())).errorOrNull, isA<VaultFailure>());
    await vault.unlock('integration test');
  });
}
