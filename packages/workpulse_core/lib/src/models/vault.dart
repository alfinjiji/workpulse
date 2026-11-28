import 'dart:math';

import 'package:meta/meta.dart';

enum VaultEnv { dev, staging, prod }

enum SecretKind { password, apiKey, sshKey, url, note }

/// A vault row's metadata. The secret itself is only returned by `reveal`.
@immutable
class VaultEntry {
  const VaultEntry({
    required this.id,
    required this.projectId,
    required this.env,
    required this.label,
    required this.kind,
    required this.updatedAt,
    this.username,
    this.notes,
    this.hint,
  });
  final String id;
  final String projectId;
  final VaultEnv env;
  final String label;
  final SecretKind kind;
  final String? username;
  final String? notes;
  final DateTime updatedAt;

  /// A non-secret preview shown in place of the dots: a key prefix
  /// (`sk_live_`), an SSH public-key fingerprint, or a URL. Stored in plain
  /// text, so it must never contain any part of the secret itself.
  final String? hint;
}

@immutable
class NewSecret {
  const NewSecret({
    required this.env,
    required this.label,
    required this.kind,
    required this.secret,
    this.username,
    this.notes,
    this.hint,
  });
  final VaultEnv env;
  final String label;
  final SecretKind kind;
  final String secret;
  final String? username;
  final String? notes;
  final String? hint;

  @override
  String toString() => 'NewSecret($env, $label, $kind, secret: ***)';
}

const _lower = 'abcdefghijkmnopqrstuvwxyz';
const _upper = 'ABCDEFGHJKLMNPQRSTUVWXYZ';
const _digits = '23456789';
const _symbols = r'!#$%&*+-=?@^_~';

/// A strong random password with at least one lower, upper, digit and symbol.
/// Look-alike characters (0/O, 1/l/I) are left out.
String generatePassword({int length = 24, Random? random}) {
  if (length < 8) throw ArgumentError.value(length, 'length', 'must be at least 8');
  final rnd = random ?? Random.secure();
  const all = _lower + _upper + _digits + _symbols;
  String pick(String from) => from[rnd.nextInt(from.length)];
  final chars = [pick(_lower), pick(_upper), pick(_digits), pick(_symbols)];
  while (chars.length < length) {
    chars.add(pick(all));
  }
  chars.shuffle(rnd);
  return chars.join();
}
