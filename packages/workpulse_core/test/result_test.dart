import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  test('Ok exposes its value and maps', () {
    const AppResult<int> r = Ok(2);
    expect(r.isOk, isTrue);
    expect(r.valueOrNull, 2);
    expect(r.errorOrNull, isNull);
    expect(r.map((v) => v * 3), const Ok<int, AppFailure>(6));
    expect(r.when(ok: (v) => 'ok $v', err: (e) => 'err'), 'ok 2');
  });

  test('Err exposes its failure and skips map', () {
    const AppResult<int> r = Err(NetworkFailure());
    expect(r.isErr, isTrue);
    expect(r.valueOrNull, isNull);
    expect(r.errorOrNull, isA<NetworkFailure>());
    expect(r.map((v) => v * 3).isErr, isTrue);
    expect(r.when(ok: (v) => 'ok', err: (e) => e.message), 'Network unavailable');
  });

  test('AppFailure is exhaustive in a switch', () {
    String label(AppFailure f) => switch (f) {
      NetworkFailure() => 'network',
      AuthFailure() => 'auth',
      RateLimitedFailure() => 'rate',
      NotFoundFailure() => 'missing',
      ConflictFailure() => 'conflict',
      DockerFailure() => 'docker',
      SshFailure() => 'ssh',
      VaultFailure() => 'vault',
      UnknownFailure() => 'unknown',
    };
    expect(label(const SshFailure()), 'ssh');
  });
}
