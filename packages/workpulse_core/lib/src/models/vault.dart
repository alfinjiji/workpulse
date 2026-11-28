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
  });
  final String id;
  final String projectId;
  final VaultEnv env;
  final String label;
  final SecretKind kind;
  final String? username;
  final String? notes;
  final DateTime updatedAt;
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
  });
  final VaultEnv env;
  final String label;
  final SecretKind kind;
  final String secret;
  final String? username;
  final String? notes;

  @override
  String toString() => 'NewSecret($env, $label, $kind, secret: ***)';
}
