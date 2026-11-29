import 'dart:math';

import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  test('24 characters with every class, no look-alikes', () {
    for (var i = 0; i < 200; i++) {
      final p = generatePassword();
      expect(p, hasLength(24));
      expect(p, matches(RegExp('[a-z]')));
      expect(p, matches(RegExp('[A-Z]')));
      expect(p, matches(RegExp('[0-9]')));
      expect(p, matches(RegExp(r'[^A-Za-z0-9]')));
      expect(p, isNot(matches(RegExp('[0O1lI]'))));
    }
  });

  test('is random', () {
    expect(List.generate(50, (_) => generatePassword()).toSet(), hasLength(50));
  });

  test('deterministic with a seeded Random, and rejects short lengths', () {
    expect(generatePassword(random: Random(1)), generatePassword(random: Random(1)));
    expect(() => generatePassword(length: 6), throwsArgumentError);
  });
}
