import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/features/notes/presentation/list_format.dart';

TextEditingValue _v(String text, int start, [int? end]) => TextEditingValue(
  text: text,
  selection: TextSelection(baseOffset: start, extentOffset: end ?? start),
);

void main() {
  test('bullets the line under the cursor', () {
    final r = toggleList(_v('a\nmilk\nb', 4), ListKind.bullet);
    expect(r.text, 'a\n- milk\nb');
    expect(r.selection.baseOffset, 6);
  });

  test('numbers every selected line, skipping blanks', () {
    final r = toggleList(_v('one\n\ntwo\nthree', 0, 14), ListKind.numbered);
    expect(r.text, '1. one\n\n2. two\n3. three');
  });

  test('toggles an existing list off, keeping indentation', () {
    final r = toggleList(_v('- a\n  - b', 0, 9), ListKind.bullet);
    expect(r.text, 'a\n  b');
  });

  test('converts bullets and checklists to numbers', () {
    final r = toggleList(_v('- a\n- [ ] b', 0, 11), ListKind.numbered);
    expect(r.text, '1. a\n2. b');
  });

  test('an empty note starts a list', () {
    final r = toggleList(_v('', 0), ListKind.bullet);
    expect(r.text, '- ');
    expect(r.selection.baseOffset, 2);
  });

  test('a cursor at 0 on an empty first line stays on that line', () {
    expect(toggleList(_v('\nx', 0), ListKind.bullet).text, '- \nx');
  });
}
