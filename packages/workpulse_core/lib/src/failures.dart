import 'result.dart';

/// Every failure a port can report. The UI maps each case to a message and,
/// where it makes sense, an action (Retry, Sign in again, Open logs …).
sealed class AppFailure {
  const AppFailure(this.message);
  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

final class NetworkFailure extends AppFailure {
  const NetworkFailure([super.message = 'Network unavailable']);
}

final class AuthFailure extends AppFailure {
  const AuthFailure([super.message = 'Not signed in']);
}

final class RateLimitedFailure extends AppFailure {
  const RateLimitedFailure(this.resetAt, [super.message = 'Rate limited']);
  final DateTime resetAt;
}

final class NotFoundFailure extends AppFailure {
  const NotFoundFailure([super.message = 'Not found']);
}

final class ConflictFailure extends AppFailure {
  const ConflictFailure([super.message = 'Changed elsewhere']);
}

final class DockerFailure extends AppFailure {
  const DockerFailure([super.message = 'Docker error']);
}

final class SshFailure extends AppFailure {
  const SshFailure([super.message = 'SSH error']);
}

final class VaultFailure extends AppFailure {
  const VaultFailure([super.message = 'Vault error']);
}

final class UnknownFailure extends AppFailure {
  const UnknownFailure([super.message = 'Something went wrong']);
}

/// Shorthand for the result type every port returns.
typedef AppResult<T> = Result<T, AppFailure>;
