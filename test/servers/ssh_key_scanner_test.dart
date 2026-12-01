import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/features/servers/data/ssh_key_scanner.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  const dir = 'test/fixtures/ssh';
  final scanner = SshKeyScanner(sshDir: dir);

  test('lists private keys with type, fingerprint (as ssh-keygen -l) and passphrase flag', () async {
    final keys = await scanner.scan();
    expect(keys.map((k) => k.path), ['$dir/deploy_enc', '$dir/id_ed25519', '$dir/legacy_rsa']);
    final byName = {for (final k in keys) k.path.split('/').last: k};

    expect(byName['id_ed25519']!.type, 'ED25519');
    expect(byName['id_ed25519']!.fingerprint, 'SHA256:OyytULL12shqKX0XaQe4hIeDCMLTF8iJ3/nX6uLStAk');
    expect(byName['id_ed25519']!.hasPassphrase, isFalse);

    // Encrypted: the fingerprint comes from deploy_enc.pub.
    expect(byName['deploy_enc']!.fingerprint, 'SHA256:XHPHlJ6I97lf0kSwLVve+BetpqO/K7Zozt4QmHjFOGs');
    expect(byName['deploy_enc']!.hasPassphrase, isTrue);

    // Legacy PEM RSA without a .pub file.
    expect(byName['legacy_rsa']!.type, 'RSA');
    expect(byName['legacy_rsa']!.fingerprint, 'SHA256:JN/wJbhqKcwTVkglLWywVZUQW602AOMb3osdxjhL9qc');
  });

  test('a missing ~/.ssh is just empty', () async {
    expect(await SshKeyScanner(sshDir: '$dir/nope').scan(), isEmpty);
  });

  test('reading a key: decrypted with its passphrase, refused without or with a wrong one', () {
    final plain = scanner.readPrivateKey('$dir/id_ed25519').valueOrNull!;
    expect(SSHKeyPair.isEncryptedPem(plain), isFalse);

    expect(scanner.readPrivateKey('$dir/deploy_enc').errorOrNull?.message, contains('passphrase'));
    expect(scanner.readPrivateKey('$dir/deploy_enc', passphrase: 'wrong').errorOrNull, isA<SshFailure>());
    final opened = scanner.readPrivateKey('$dir/deploy_enc', passphrase: 'fixture-pass').valueOrNull!;
    expect(SSHKeyPair.isEncryptedPem(opened), isFalse);
    // Same key: same public fingerprint as the .pub file.
    final blob = SSHKeyPair.fromPem(opened).first.toPublicKey().encode();
    expect(SshKeyScanner.fingerprintOf(blob), 'SHA256:XHPHlJ6I97lf0kSwLVve+BetpqO/K7Zozt4QmHjFOGs');

    expect(scanner.readPrivateKey('$dir/missing').errorOrNull, isA<SshFailure>());
  });
}
