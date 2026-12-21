import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/dart.dart';
import 'package:cryptography/cryptography.dart';
import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

Uint8List hex(String s) =>
    Uint8List.fromList([for (var i = 0; i < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)]);

String toHex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

void main() {
  group('known answers', () {
    test('Argon2id: reference implementation vector (password/somesalt, m=64 MiB, t=2, p=1)', () async {
      final key = await VaultKey.deriveBytes(
        'password',
        KdfParams(salt: Uint8List.fromList(utf8.encode('somesalt')), iterations: 2),
      );
      expect(toHex(key), '09316115d5cf24ed5a15a31a3ba326e5cf32edc24702987c02b6566f61913cf7');
    });

    test('Argon2id: RFC 9106 §5.3 vector', () async {
      final key = await const DartArgon2id(parallelism: 4, memory: 32, iterations: 3, hashLength: 32)
          .deriveKey(
            secretKey: SecretKey(List.filled(32, 1)),
            nonce: List.filled(16, 2),
            optionalSecret: List.filled(8, 3),
            associatedData: List.filled(12, 4),
          );
      expect(
        toHex(await key.extractBytes()),
        '0d640df58d78766c08c037a34a8b53c9d01ef0452d75b65eb52520e96b01e659',
      );
    });

    test('AES-256-GCM: GCM spec test cases 13 and 14', () async {
      final zero = VaultKey(List.filled(32, 0));
      final empty = await zero.seal('', const [], nonce: List.filled(12, 0));
      expect(toHex(empty.cipherText), '530f8afbc74536b9a963b4f1c4cb738b');
      final block = await zero.seal(
        String.fromCharCodes(List.filled(16, 0)),
        const [],
        nonce: List.filled(12, 0),
      );
      expect(
        toHex(block.cipherText),
        'cea7403d4d606b6e074ec5d3baf39d18'
        'd0d1c8a799996bf0265b98b5d48ab919',
      );
    });
  });

  group('seal / open', () {
    final key = VaultKey(List.generate(32, (i) => i));
    final aad = VaultKey.aad('shop', 'prod', 'Stripe');

    test('round trip with a fresh nonce each time', () async {
      final a = await key.seal('sk_live_123', aad);
      final b = await key.seal('sk_live_123', aad);
      expect(a.nonce, hasLength(12));
      expect(a.nonce, isNot(b.nonce));
      expect(await key.open(a, aad), 'sk_live_123');
    });

    Future<void> expectTamperFails(Sealed s, List<int> aad) =>
        expectLater(key.open(s, aad), throwsA(isA<DecryptFailure>()));

    test('a changed ciphertext, tag, nonce or AAD fails', () async {
      final s = await key.seal('sk_live_123', aad);
      Uint8List flip(Uint8List b, int i) => Uint8List.fromList(b)..[i] ^= 1;
      await expectTamperFails(Sealed(flip(s.cipherText, 0), s.nonce), aad);
      await expectTamperFails(Sealed(flip(s.cipherText, s.cipherText.length - 1), s.nonce), aad);
      await expectTamperFails(Sealed(s.cipherText, flip(s.nonce, 0)), aad);
      await expectTamperFails(s, VaultKey.aad('shop', 'dev', 'Stripe'));
      await expectTamperFails(s, VaultKey.aad('blog', 'prod', 'Stripe'));
      await expectTamperFails(s, VaultKey.aad('shop', 'prod', 'Stripe2'));
      await expectTamperFails(Sealed(Uint8List(3), s.nonce), aad);
    });

    test('another key fails', () async {
      final s = await key.seal('x', aad);
      await expectLater(VaultKey(List.filled(32, 9)).open(s, aad), throwsA(isA<DecryptFailure>()));
    });
  });

  test('verifier accepts the right key only', () async {
    final params = KdfParams(salt: Uint8List(16), memoryKiB: 64, iterations: 1);
    final right = await VaultKey.derive('correct horse', params);
    final verifier = await right.makeVerifier();
    expect(await right.verifies(verifier), isTrue);
    expect(await (await VaultKey.derive('wrong horse', params)).verifies(verifier), isFalse);
  });

  test('recovery key round trip', () {
    final key = VaultKey(List.generate(32, (i) => 255 - i));
    final text = key.recoveryKey;
    expect(text, startsWith('WPRK1-'));
    expect(VaultKey.fromRecoveryKey(' $text\n')!.recoveryKey, text);
    expect(VaultKey.fromRecoveryKey('WPRK1-short'), isNull);
    expect(VaultKey.fromRecoveryKey('nope'), isNull);
  });

  test('kdf params survive JSON', () {
    final p = KdfParams.generate();
    final back = KdfParams.fromJson(jsonDecode(jsonEncode(p.toJson())) as Map<String, Object?>);
    expect(back.salt, p.salt);
    expect((back.memoryKiB, back.iterations, back.parallelism), (65536, 3, 1));
  });

  test('kdf params from synced storage are bounded', () {
    Map<String, Object?> j({Object? salt, Object? m = 65536, Object? t = 3, Object? p = 1}) => {
      'alg': 'argon2id',
      'salt': salt ?? base64.encode(Uint8List(16)),
      'm': m,
      't': t,
      'p': p,
    };
    expect(KdfParams.fromJson(j()).memoryKiB, 65536);
    expect(KdfParams.fromJson(j(m: 64, t: 1)).iterations, 1); // fast test settings
    for (final bad in [
      j(m: 4 * 1024 * 1024), // 4 GiB: would exhaust memory on unlock
      j(t: 100000),
      j(p: 0),
      j(p: 64),
      j(m: 4),
      j(salt: base64.encode(Uint8List(4))),
      j(m: '65536'),
      {...j(), 'alg': 'scrypt'},
    ]) {
      expect(() => KdfParams.fromJson(bad), throwsFormatException, reason: '$bad');
    }
  });
}
