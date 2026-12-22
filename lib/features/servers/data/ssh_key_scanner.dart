import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:path/path.dart' as p;
import 'package:pointycastle/digests/sha256.dart';
import 'package:workpulse_core/workpulse_core.dart';

/// Private keys in `~/.ssh`, with type, SHA256 fingerprint and whether a
/// passphrase protects them.
class SshKeyScanner {
  SshKeyScanner({String? sshDir}) : dir = sshDir ?? _homeSshDir(Platform.environment['HOME']);

  /// Empty without a home folder (Android): then there are no local keys.
  final String dir;

  static String _homeSshDir(String? home) => (home == null || home.isEmpty) ? '' : p.join(home, '.ssh');

  static const _skip = {'known_hosts', 'known_hosts.old', 'authorized_keys', 'config', 'environment'};

  Future<List<LocalSshKey>> scan() async {
    final d = Directory(dir);
    if (dir.isEmpty || !d.existsSync()) return const [];
    final keys = <LocalSshKey>[];
    for (final f in d.listSync().whereType<File>()) {
      final name = p.basename(f.path);
      if (name.endsWith('.pub') || _skip.contains(name)) continue;
      final String pem;
      try {
        if (f.lengthSync() > 64 * 1024) continue;
        pem = f.readAsStringSync();
      } on Object {
        continue;
      }
      if (!pem.contains('PRIVATE KEY-----')) continue;
      final key = describe(f.path, pem);
      if (key != null) keys.add(key);
    }
    keys.sort((a, b) => a.path.compareTo(b.path));
    return keys;
  }

  /// Type and fingerprint from the private key, or from `<key>.pub` when the
  /// private key is encrypted. Null for anything we can't use.
  LocalSshKey? describe(String path, String pem) {
    try {
      final encrypted = SSHKeyPair.isEncryptedPem(pem);
      Uint8List? blob;
      if (!encrypted) {
        blob = SSHKeyPair.fromPem(pem).first.toPublicKey().encode();
      } else {
        final pub = File('$path.pub');
        if (pub.existsSync()) blob = publicKeyBlob(pub.readAsStringSync());
      }
      return LocalSshKey(
        path: path,
        type: blob == null ? 'encrypted' : displayType(SSHHostKey.getType(blob)),
        fingerprint: blob == null ? 'no .pub file' : fingerprintOf(blob),
        hasPassphrase: encrypted,
      );
    } on Object {
      return null; // unsupported or corrupt
    }
  }

  /// Unencrypted PEM of the key at [path] (opened with [passphrase]).
  AppResult<String> readPrivateKey(String path, {String? passphrase}) {
    final String pem;
    try {
      pem = File(path).readAsStringSync();
    } on FileSystemException catch (e) {
      return Err(SshFailure("Couldn't read the key: ${e.message}"));
    }
    return openPrivateKey(pem, passphrase: passphrase);
  }

  /// Unencrypted PEM of a pasted or picked key (opened with [passphrase]).
  AppResult<String> openPrivateKey(String pem, {String? passphrase}) {
    if (!pem.contains('PRIVATE KEY-----')) {
      return const Err(
        SshFailure('That is not a private key: paste the whole file, BEGIN and END lines included'),
      );
    }
    try {
      final encrypted = SSHKeyPair.isEncryptedPem(pem);
      if (encrypted && (passphrase == null || passphrase.isEmpty)) {
        return const Err(SshFailure('This key needs its passphrase'));
      }
      return Ok(SSHKeyPair.fromPem(pem.trim(), encrypted ? passphrase : null).first.toPem());
    } on Object {
      return const Err(SshFailure('Wrong key passphrase, or a key type WorkPulse cannot use'));
    }
  }

  /// `ssh-ed25519 AAAA… comment` → the decoded key blob.
  static Uint8List? publicKeyBlob(String line) {
    final parts = line.trim().split(RegExp(r'\s+'));
    if (parts.length < 2) return null;
    try {
      return base64.decode(parts[1]);
    } on FormatException {
      return null;
    }
  }

  /// `SHA256:<base64, no padding>`, as `ssh-keygen -l` prints it.
  static String fingerprintOf(Uint8List blob) =>
      'SHA256:${base64.encode(SHA256Digest().process(blob)).replaceAll('=', '')}';

  static String displayType(String sshType) => switch (sshType) {
    'ssh-ed25519' => 'ED25519',
    'ssh-rsa' => 'RSA',
    final t when t.startsWith('ecdsa-') => 'ECDSA',
    final t => t,
  };
}
