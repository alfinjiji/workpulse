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

  group('Enter in a list', () {
    String enter(String text) => continueListOnEnter(_v(text, text.length))?.text ?? '(plain newline)';

    test('continues bullets, checklists and numbers', () {
      expect(enter('- milk'), '- milk\n- ');
      expect(enter('* milk'), '* milk\n* ');
      expect(enter('- [x] done'), '- [x] done\n- [ ] ');
      expect(enter('1. one'), '1. one\n2. ');
      expect(enter('a\n9) nine'), 'a\n9) nine\n10) ');
      expect(enter('  - nested'), '  - nested\n  - ');
    });

    test('an empty item ends the list', () {
      final r = continueListOnEnter(_v('- a\n- ', 6))!;
      expect(r.text, '- a\n');
      expect(r.selection.baseOffset, 4);
      expect(enter('1. a\n2. '), '1. a\n');
    });

    test('splits an item at the cursor', () {
      final r = continueListOnEnter(_v('- milkbread', 6))!;
      expect(r.text, '- milk\n- bread');
      expect(r.selection.baseOffset, 9);
    });

    test('plain lines and selections get a normal newline', () {
      expect(enter('hello'), '(plain newline)');
      expect(enter('-5 degrees'), '(plain newline)');
      expect(continueListOnEnter(_v('- milk', 2, 6)), isNull);
    });
  });
}
