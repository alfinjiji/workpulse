import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The UI talks to providers only: nothing under a `presentation/` folder may
/// import from a `data/` folder.
void main() {
  test('presentation never imports data', () {
    final offenders = <String>[];
    final lib = Directory('lib');
    for (final f in lib.listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart') || !f.path.contains('${Platform.pathSeparator}presentation')) continue;
      for (final line in f.readAsLinesSync()) {
        if (line.startsWith('import') && RegExp(r'''['"/]data/''').hasMatch(line)) {
          offenders.add('${f.path}: $line');
        }
      }
    }
    expect(offenders, isEmpty);
  });
}
