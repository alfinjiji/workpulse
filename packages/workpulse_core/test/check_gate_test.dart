import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  const passed = BoardChecks(state: CiState.passed);
  const failed = BoardChecks(state: CiState.failed, failing: 'test');
  const running = BoardChecks(state: CiState.running);
  const unread = BoardChecks(state: CiState.none, unread: true);
  const refused = BoardChecks(state: CiState.none, notStarted: true);

  CheckGate gate(
    BoardChecks checks, {
    VaultEnv env = VaultEnv.prod,
    bool direct = true,
    bool recipe = true,
    bool must = false,
  }) => decideCheckGate(
    environment: env,
    checks: checks,
    direct: direct,
    hasRecipeChecks: recipe,
    mustRunChecks: must,
  );

  test('prod: failed, running and unread checks block every kind of deploy', () {
    for (final direct in [true, false]) {
      for (final must in [true, false]) {
        expect(gate(failed, direct: direct, must: must), CheckGate.failed);
        expect(gate(running, direct: direct, must: must), CheckGate.running);
        expect(gate(unread, direct: direct, must: must), CheckGate.unread);
      }
    }
    for (final g in [CheckGate.failed, CheckGate.running, CheckGate.unread]) {
      expect(g.allows, isFalse);
    }
  });

  test('prod: passed deploys; nothing ran means the recipe checks, or nothing at all', () {
    expect(gate(passed), CheckGate.passed);
    expect(gate(passed, recipe: false), CheckGate.passed);
    for (final none in [refused, BoardChecks.none]) {
      expect(gate(none), CheckGate.runChecks);
      expect(gate(none, recipe: false), CheckGate.nothingToRun);
      expect(gate(none, direct: false), CheckGate.unchecked);
    }
    expect(CheckGate.nothingToRun.allows, isFalse);
    expect(CheckGate.unchecked.allows, isTrue);
  });

  test('checks that must run are never skipped, and only a direct deploy runs them', () {
    expect(gate(passed, must: true), CheckGate.runChecks);
    expect(gate(passed, must: true, recipe: false), CheckGate.nothingToRun);
    expect(gate(passed, must: true, direct: false), CheckGate.needsDirect);
    expect(gate(refused, must: true, direct: false).allows, isFalse);
  });

  test('staging is never blocked, but only skips the checks when all passed', () {
    expect(gate(passed, env: VaultEnv.staging), CheckGate.passed);
    for (final c in [failed, running, unread, refused, BoardChecks.none]) {
      expect(gate(c, env: VaultEnv.staging), CheckGate.runChecks);
      expect(gate(c, env: VaultEnv.staging, direct: false).allows, isTrue);
    }
    const partly = BoardChecks(state: CiState.passed, unread: true);
    expect(gate(partly, env: VaultEnv.staging), CheckGate.runChecks);
  });

  test('a prod recipe without checks is refused when they must run', () {
    final bare = parseDeployRecipe('version: 1\ncommand: make deploy\nenvironments: [staging, prod]\n');
    expect(noProdChecksReason(VaultEnv.prod, bare), contains('no checks'));
    expect(noProdChecksReason(VaultEnv.staging, bare), isNull);
  });
}
