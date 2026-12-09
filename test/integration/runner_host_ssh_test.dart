/// Runner hosts over real SSH against a local sshd (the `ssh-integration`
/// CI job sets it up; see ssh_connect_test.dart for what it expects).
///
/// Runs only with `WORKPULSE_SSH_IT=1`. Writes a fake agent status.json to
/// wptest's ~/.local/state/workpulse-agent/ (over SSH, as wptest), reads and
/// parses it through [SshRunnerHostRepo], and probes nproc / meminfo / df.
@Timeout(Duration(minutes: 1))
library;

import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/db/database.dart';
import 'package:workpulse/features/deployments/data/ssh_runner_host_repo.dart';
import 'package:workpulse/features/servers/data/dartssh2_connector.dart';
import 'package:workpulse/features/servers/data/db_server_repo.dart';
import 'package:workpulse/features/servers/data/ssh_key_scanner.dart';
import 'package:workpulse_core/workpulse_core.dart';

final _enabled = Platform.environment['WORKPULSE_SSH_IT'] == '1';
const _host = '127.0.0.1';
const _port = 2222;

void main() {
  if (!_enabled) {
    test('runner host ssh integration (set WORKPULSE_SSH_IT=1)', () {}, skip: 'needs a local sshd');
    return;
  }
  late DartSsh2Connector ssh;
  late ServerProfile server;
  late AppDatabase db;
  late SshRunnerHostRepo repo;

  setUpAll(() async {
    HttpOverrides.global = null;
    final vault = EncryptedVaultRepo(
      MemoryVaultStore(),
      newKdf: () => KdfParams(salt: randomBytes(16), memoryKiB: 64, iterations: 1),
    );
    await vault.create('integration test');
    final pem = SshKeyScanner().readPrivateKey('test/fixtures/ssh/id_ed25519').valueOrNull!;
    final keyRef = (await vault.add(
      'it',
      NewSecret(env: VaultEnv.staging, label: 'local SSH key', kind: SecretKind.sshKey, secret: pem),
    )).valueOrNull!.id;
    ssh = DartSsh2Connector(vault: vault);
    final fp = (await ssh.probe(_host, _port)).valueOrNull!.fingerprint;
    server = ServerProfile(
      id: 'it-home',
      projectId: 'it',
      name: 'home',
      env: VaultEnv.staging,
      host: _host,
      port: _port,
      user: 'wptest',
      authKind: SshAuthKind.key,
      vaultRef: keyRef,
      hostKeyFingerprint: fp,
    );
    db = AppDatabase(NativeDatabase.memory());
    final servers = DbServerRepo(db, SshKeyScanner());
    await servers.save(server);
    repo = SshRunnerHostRepo(db: db, servers: servers, ssh: ssh);
  });

  tearDownAll(() async {
    await ssh.exec(server, 'rm -rf ~/.local/state/workpulse-agent');
    await repo.dispose();
    await db.close();
    ssh.dispose();
  });

  test('exec: output, stderr and exit code without a PTY; the connection is reused', () async {
    final r = (await ssh.exec(server, 'echo out; echo err >&2; tty; exit 3')).valueOrNull!;
    expect(r.exitCode, 3);
    expect(r.stdout, contains('out'));
    expect(r.stdout, contains('not a tty'));
    expect(r.stderr.trim(), 'err');
    final again = (await ssh.exec(server, 'whoami')).valueOrNull!;
    expect((again.exitCode, again.stdout.trim()), (0, 'wptest'));
  });

  test('exec refuses a changed host key', () async {
    final r = await ssh.exec(
      server.copyWith(hostKeyFingerprint: 'SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'),
      'true',
    );
    expect(r.errorOrNull?.message, contains('Host key for'));
  });

  test('probe: nproc, meminfo and df on the host', () async {
    final p = (await repo.probe(server.id)).valueOrNull!;
    final nproc = int.parse((Process.runSync('nproc', const []).stdout as String).trim());
    expect(p.source, ProbeSource.system);
    expect(p.cpus, nproc);
    expect(p.memoryMb, greaterThan(256));
    expect(p.diskTotalGb, greaterThan(0));
    expect(p.diskFreeGb, greaterThan(0));
    expect(p.suggestedSlots, autoSlots(cores: p.cpus, ramGb: p.memoryMb / 1024));
  });

  test('add, then status.json is read and parsed over SSH', () async {
    await ssh.exec(server, 'rm -rf ~/.local/state/workpulse-agent');
    expect((await repo.add(serverId: server.id, name: 'Home server')).isOk, isTrue);
    await repo.refresh();
    var host = (await repo.watchHosts().first).single;
    expect(host.status, isNull);
    expect(host.readError, contains('not installed'));

    final now = DateTime.now().toUtc();
    final status = jsonEncode({
      'schemaVersion': 1,
      'hostId': 'it-home',
      'hostName': 'IT home',
      'agentVersion': '9.9.9',
      'updatedAt': now.toIso8601String(),
      'capability': {
        'cpus': 4,
        'memoryMb': 8000,
        'classes': ['wp-ci'],
      },
      'load': {'load1': 0.5},
      'slots': {'wp-ci': 2},
      'runners': [
        {'name': 'r1', 'slotId': 's1', 'repo': 'o/a', 'class': 'wp-ci', 'state': 'busy'},
      ],
    });
    final write = await ssh.exec(
      server,
      shScript(
        'mkdir -p "\$HOME/.local/state/workpulse-agent" && '
        "printf '%s' '$status' > \"\$HOME/$kAgentStatusPath\"",
      ),
    );
    expect(write.valueOrNull?.exitCode, 0, reason: write.valueOrNull?.stderr);

    await repo.refresh();
    host = (await repo.watchHosts().first).single;
    expect(host.readError, isNull);
    expect(host.status!.hostName, 'IT home');
    expect(host.status!.agentVersion, '9.9.9');
    expect(host.status!.busySlots('wp-ci'), 1);
    expect(host.health(DateTime.now()), HostHealth.online);
    expect((await db.select(db.runnerHosts).getSingle()).agentVersion, '9.9.9');
  });
}
