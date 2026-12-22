import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/dart.dart';
import 'package:cryptography/cryptography.dart';
import 'package:meta/meta.dart';

/// Argon2id settings, stored next to the salt so any machine derives the
/// same key.
@immutable
class KdfParams {
  const KdfParams({required this.salt, this.memoryKiB = 65536, this.iterations = 3, this.parallelism = 1});

  /// A fresh random 16-byte salt with the default cost (64 MiB, t = 3, p = 1).
  factory KdfParams.generate({Random? random}) => KdfParams(salt: randomBytes(16, random: random));

  final Uint8List salt;
  final int memoryKiB;
  final int iterations;
  final int parallelism;

  Map<String, Object?> toJson() => {
    'alg': 'argon2id',
    'salt': base64.encode(salt),
    'm': memoryKiB,
    't': iterations,
    'p': parallelism,
  };

  /// Highest cost accepted from stored settings. The settings sit in synced
  /// storage (the vault Sheet, the sync repo), so a tampered copy must not be
  /// able to make unlocking allocate gigabytes or run for hours.
  static const maxMemoryKiB = 1024 * 1024; // 1 GiB
  static const maxIterations = 32;
  static const maxParallelism = 16;
  static const minSaltBytes = 16;

  /// Reads stored settings; throws [FormatException] for anything outside
  /// the bounds above.
  static KdfParams fromJson(Map<String, Object?> j) {
    if (j['alg'] != 'argon2id') throw const FormatException('Unknown KDF');
    final salt = j['salt'];
    final m = j['m'];
    final t = j['t'];
    final p = j['p'];
    if (salt is! String || m is! int || t is! int || p is! int) {
      throw const FormatException('Malformed KDF settings');
    }
    final bytes = base64.decode(salt);
    if (bytes.length < minSaltBytes) throw const FormatException('KDF salt is too short');
    if (p < 1 || p > maxParallelism) throw const FormatException('KDF parallelism out of range');
    if (t < 1 || t > maxIterations) throw const FormatException('KDF iterations out of range');
    if (m < 8 * p || m > maxMemoryKiB) throw const FormatException('KDF memory out of range');
    return KdfParams(salt: bytes, memoryKiB: m, iterations: t, parallelism: p);
  }
}

/// AES-256-GCM output: ciphertext followed by the 16-byte tag, and the nonce.
@immutable
class Sealed {
  const Sealed(this.cipherText, this.nonce);
  final Uint8List cipherText;
  final Uint8List nonce;
}

/// [Sealed] bytes and the fingerprint of the key that sealed them.
@immutable
class SealedBlob {
  const SealedBlob(this.sealed, this.keyFingerprint);
  final Sealed sealed;

  /// [VaultKey.fingerprint]: says which key this is without revealing it.
  final String keyFingerprint;
}

/// Thrown when a ciphertext, nonce or AAD was changed, or the key is wrong.
class DecryptFailure implements Exception {
  const DecryptFailure();
  @override
  String toString() => 'DecryptFailure: authentication failed';
}

Uint8List randomBytes(int n, {Random? random}) {
  final r = random ?? Random.secure();
  return Uint8List.fromList(List.generate(n, (_) => r.nextInt(256)));
}

/// A 256-bit vault key. Every secret is sealed with AES-256-GCM, a fresh
/// 12-byte nonce and AAD = `project|env|label`, so a ciphertext moved to
/// another row no longer opens.
class VaultKey {
  VaultKey(List<int> bytes) : _bytes = Uint8List.fromList(bytes) {
    if (_bytes.length != 32) throw ArgumentError('A vault key is 32 bytes');
  }

  final Uint8List _bytes;
  static final _aes = AesGcm.with256bits();

  /// Argon2id(passphrase, salt). Runs in a background isolate: at the
  /// default cost it takes seconds in pure Dart.
  static Future<VaultKey> derive(String passphrase, KdfParams p) async {
    final bytes = await Isolate.run(() => deriveBytes(passphrase, p));
    return VaultKey(bytes);
  }

  /// The derivation itself (on the calling isolate).
  static Future<Uint8List> deriveBytes(String passphrase, KdfParams p) async {
    final kdf = DartArgon2id(
      parallelism: p.parallelism,
      memory: p.memoryKiB,
      iterations: p.iterations,
      hashLength: 32,
    );
    final key = await kdf.deriveKey(secretKey: SecretKey(utf8.encode(passphrase)), nonce: p.salt);
    return Uint8List.fromList(await key.extractBytes());
  }

  /// `WPRK1-` + base64url of the key: unlocks the vault without the passphrase.
  String get recoveryKey => 'WPRK1-${base64Url.encode(_bytes).replaceAll('=', '')}';

  static VaultKey? fromRecoveryKey(String text) {
    final t = text.trim().replaceAll(RegExp(r'\s'), '');
    if (!t.startsWith('WPRK1-')) return null;
    try {
      return VaultKey(base64Url.decode(base64Url.normalize(t.substring(6))));
    } on Object {
      return null;
    }
  }

  static List<int> aad(String project, String env, String label) => utf8.encode('$project|$env|$label');

  /// AAD for a whole file sealed with the vault key, e.g. synced settings.
  static List<int> blobAad(String context) => utf8.encode('_blob|$context');

  /// The key synced notes and settings are sealed with: derived from this
  /// one (so every device that unlocks the vault gets the same), yet it
  /// opens none of the vault's secrets. Kept on each device after one unlock.
  Future<VaultKey> syncKey() async {
    final mac = await Hmac.sha256().calculateMac(
      utf8.encode('workpulse-sync-key-v1'),
      secretKey: SecretKey(_bytes),
    );
    return VaultKey(mac.bytes);
  }

  /// A labelled HMAC of the key, safe to write in clear beside a sealed file.
  Future<String> fingerprint() async {
    final mac = await Hmac.sha256().calculateMac(
      utf8.encode('workpulse-key-fingerprint-v1'),
      secretKey: SecretKey(_bytes),
    );
    return mac.bytes.take(8).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<Sealed> seal(String plaintext, List<int> aad, {List<int>? nonce}) async {
    final box = await _aes.encrypt(
      utf8.encode(plaintext),
      secretKey: SecretKey(_bytes),
      nonce: nonce ?? randomBytes(12),
      aad: aad,
    );
    return Sealed(Uint8List.fromList([...box.cipherText, ...box.mac.bytes]), Uint8List.fromList(box.nonce));
  }

  Future<String> open(Sealed sealed, List<int> aad) async {
    final ct = sealed.cipherText;
    if (ct.length < 16 || sealed.nonce.length != 12) throw const DecryptFailure();
    try {
      final clear = await _aes.decrypt(
        SecretBox(ct.sublist(0, ct.length - 16), nonce: sealed.nonce, mac: Mac(ct.sublist(ct.length - 16))),
        secretKey: SecretKey(_bytes),
        aad: aad,
      );
      return utf8.decode(clear);
    } on SecretBoxAuthenticationError {
      throw const DecryptFailure();
    } on FormatException {
      throw const DecryptFailure();
    }
  }

  static const _verifierText = 'workpulse-vault-verifier-v1';
  static final _verifierAad = utf8.encode('_meta|verifier');

  /// A known string sealed with this key, stored in `_meta`.
  Future<Sealed> makeVerifier() => seal(_verifierText, _verifierAad);

  /// True when this key opens [verifier], so a wrong passphrase is rejected
  /// before any row is touched.
  Future<bool> verifies(Sealed verifier) async {
    try {
      return await open(verifier, _verifierAad) == _verifierText;
    } on DecryptFailure {
      return false;
    }
  }
}
