import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  const box = ServerProfile(
    id: 'p-box',
    projectId: 'p',
    name: 'box',
    env: VaultEnv.prod,
    host: 'box.example.com',
    port: 2222,
    user: 'deploy',
    authKind: SshAuthKind.key,
    vaultRef: 'ssh-entry',
  );

  test('a server binding round-trips through the stored id', () {
    final b = DeploySecretBinding.server(
      projectId: 'p',
      environment: VaultEnv.prod,
      envVar: 'DEPLOY_SSH_KEY',
      serverId: 'p-box',
      field: ServerSecretField.key,
    );
    expect(b.vaultEntryId, 'server:p-box/key');
    expect(b.server, (serverId: 'p-box', field: ServerSecretField.key));
    expect(checkDeploySecretBinding(b), isNull);
  });

  test('vault bindings and malformed server ids are not server bindings', () {
    expect(DeploySecretBinding.parseServerSource('vault-entry-1'), isNull);
    expect(DeploySecretBinding.parseServerSource('server:p-box/password'), isNull);
    expect(DeploySecretBinding.parseServerSource('server:/host'), isNull);
    const bad = DeploySecretBinding(
      projectId: 'p',
      environment: VaultEnv.prod,
      envVar: 'DEPLOY_HOST',
      vaultEntryId: 'server:p-box',
    );
    expect(checkDeploySecretBinding(bad), isNotNull);
  });

  test('fields are guessed from variable names', () {
    expect(ServerSecretField.guess('DEPLOY_HOST'), ServerSecretField.host);
    expect(ServerSecretField.guess('DEPLOY_USER'), ServerSecretField.user);
    expect(ServerSecretField.guess('DEPLOY_SSH_KEY'), ServerSecretField.key);
    expect(ServerSecretField.guess('SSH_PRIVATE_KEY'), ServerSecretField.key);
    expect(ServerSecretField.guess('SSH_PORT'), ServerSecretField.port);
    expect(ServerSecretField.guess('DATABASE_URL'), isNull);
    expect(ServerSecretField.guess('STRIPE_API_KEY'), isNull);
  });

  test('resolves host, user and port from the profile and the key from its vault entry', () {
    expect(resolveServerBinding('H', box, ServerSecretField.host).valueOrNull, (
      value: 'box.example.com',
      vaultEntryId: null,
    ));
    expect(resolveServerBinding('U', box, ServerSecretField.user).valueOrNull?.value, 'deploy');
    expect(resolveServerBinding('P', box, ServerSecretField.port).valueOrNull?.value, '2222');
    expect(resolveServerBinding('K', box, ServerSecretField.key).valueOrNull, (
      value: null,
      vaultEntryId: 'ssh-entry',
    ));
  });

  test('a deleted server or a password login fails with a reason', () {
    expect(resolveServerBinding('H', null, ServerSecretField.host).errorOrNull?.message, contains('deleted'));
    const pw = ServerProfile(
      id: 'p-pw',
      projectId: 'p',
      name: 'pw',
      env: VaultEnv.prod,
      host: 'h',
      user: 'root',
      authKind: SshAuthKind.password,
      vaultRef: 'pw',
    );
    expect(resolveServerBinding('K', pw, ServerSecretField.key).errorOrNull?.message, contains('password'));
    expect(resolveServerBinding('H', pw, ServerSecretField.host).isOk, isTrue);
  });
}
