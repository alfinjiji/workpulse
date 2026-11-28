import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:workpulse/core/logging/app_logging.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('wp-logs'));
  tearDown(() => dir.deleteSync(recursive: true));

  LogRecord rec(String msg) => LogRecord(Level.INFO, msg, 'test');

  test('masks secrets before they reach the file', () {
    final sink = RotatingLogSink(dir)..write(rec('token=ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ012345 ok'));
    final text = sink.current.readAsStringSync();
    expect(text, isNot(contains('ghp_ABCDEFGHIJ')));
    expect(text, contains('ok'));
  });

  test('rotates and keeps a bounded number of files', () {
    final sink = RotatingLogSink(dir, maxBytes: 200, keep: 2);
    for (var i = 0; i < 40; i++) {
      sink.write(rec('line $i ${'x' * 40}'));
    }
    final names = dir.listSync().map((f) => f.uri.pathSegments.last).toSet();
    expect(names, containsAll(['workpulse.log', 'workpulse.log.1', 'workpulse.log.2']));
    expect(names.length, lessThanOrEqualTo(3));
  });
}
