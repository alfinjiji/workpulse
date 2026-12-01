/// Real PTY sessions. Needs the native `libflutter_pty.so`, which only a
/// Linux build produces; CI runs this after `flutter build linux` with
/// `LD_LIBRARY_PATH=build/linux/x64/debug/bundle/lib`. Skipped otherwise.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/features/terminal/data/pty_session.dart';

bool _hasPty() {
  try {
    DynamicLibrary.open('libflutter_pty.so');
    return true;
  } on Object {
    return false;
  }
}

void main() {
  final skip = _hasPty() ? null : 'libflutter_pty.so not on LD_LIBRARY_PATH';

  /// Collects output until [pattern] shows up.
  Future<String> until(Stream<Uint8List> out, Pattern pattern) {
    final buf = StringBuffer();
    final done = Completer<String>();
    late StreamSubscription<String> sub;
    sub = out.cast<List<int>>().transform(const Utf8Decoder(allowMalformed: true)).listen((s) {
      buf.write(s);
      if (buf.toString().contains(pattern) && !done.isCompleted) {
        done.complete(buf.toString());
        unawaited(sub.cancel());
      }
    });
    return done.future.timeout(const Duration(seconds: 10));
  }

  Uint8List bytes(String s) => Uint8List.fromList(utf8.encode(s));

  test('spawn, write, resize, exit', () async {
    final s = PtySession.start('/bin/sh', environment: {'PS1': r'$ '});
    expect(s.pid, greaterThan(0));

    // write: the shell runs what we type, on a real TTY
    var seen = until(s.output, 'tty=yes');
    s.write(bytes('test -t 0 && echo tty=yes\n'));
    await seen;

    // resize: the shell sees the new size
    s.resize(132, 40);
    seen = until(s.output, '40 132');
    s.write(bytes('stty size\n'));
    await seen;

    // exit: the exit code comes back
    s.write(bytes('exit 3\n'));
    expect(await s.exitCode.timeout(const Duration(seconds: 10)), 3);
  }, skip: skip);

  test('close hangs up a running program', () async {
    final s = PtySession.start('/bin/sh', arguments: ['-c', 'sleep 30']);
    await s.close();
    await s.close(); // idempotent
    expect(await s.exitCode.timeout(const Duration(seconds: 5)), isNot(0));
  }, skip: skip);

  test('host shell starts in the project folder', () async {
    final launcher = PtyTerminalLauncher(env: {'HOME': '/tmp', 'SHELL': '/bin/sh'});
    final r = await launcher.hostShell(workingDirectory: '/usr');
    final s = r.valueOrNull!;
    final seen = until(s.output, 'cwd=/usr');
    s.write(
      bytes(
        r'echo cwd=$(pwd)'
        '\n',
      ),
    );
    await seen;
    await s.close();
  }, skip: skip);
}
