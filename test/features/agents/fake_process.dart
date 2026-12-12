import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A [Process] that prints [lines] on stdout, then exits with [code]
/// (or waits for [kill] when [hang] is set).
class FakeProcess implements Process {
  FakeProcess(List<String> lines, {int code = 0, String stderr = '', bool hang = false}) {
    _out = Stream.fromIterable([for (final l in lines) utf8.encode('$l\n')]);
    _err = Stream.value(utf8.encode(stderr));
    if (!hang) {
      _exit.complete(code);
    }
  }

  late final Stream<List<int>> _out;
  late final Stream<List<int>> _err;
  final _exit = Completer<int>();
  final killed = <ProcessSignal>[];

  @override
  Stream<List<int>> get stdout => _out;

  @override
  Stream<List<int>> get stderr => _err;

  @override
  IOSink get stdin => IOSink(StreamController<List<int>>().sink);

  @override
  int get pid => 4242;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed.add(signal);
    if (!_exit.isCompleted) _exit.complete(-15);
    return true;
  }
}

/// Records each start and answers with [next].
class ProcessRecorder {
  ProcessRecorder(this.next);
  FakeProcess Function(String exe, List<String> args) next;
  final calls = <({String exe, List<String> args, String? dir, Map<String, String>? env})>[];

  Future<Process> start(
    String exe,
    List<String> args, {
    String? workingDirectory,
    Map<String, String>? environment,
    bool includeParentEnvironment = true,
  }) async {
    calls.add((exe: exe, args: args, dir: workingDirectory, env: environment));
    return next(exe, args);
  }
}

List<String> fixture(String name) =>
    File('test/fixtures/agents/$name').readAsLinesSync().where((l) => l.isNotEmpty).toList();
