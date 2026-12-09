import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_pty/flutter_pty.dart';
import 'package:workpulse_core/workpulse_core.dart';

/// A [TerminalSession] on a real pseudo-terminal (`flutter_pty`), so
/// full-screen programs (vim, htop) get a TTY with the right size.
class PtySession implements TerminalSession {
  PtySession._(this._pty) : output = _pty.output.asBroadcastStream();

  /// Spawns [executable] on a new PTY. Throws [StateError] when it can't.
  factory PtySession.start(
    String executable, {
    List<String> arguments = const [],
    String? workingDirectory,
    Map<String, String>? environment,
    int columns = 80,
    int rows = 24,
  }) => PtySession._(
    Pty.start(
      executable,
      arguments: arguments,
      workingDirectory: workingDirectory,
      environment: {'COLORTERM': 'truecolor', ...?environment},
      columns: columns,
      rows: rows,
    ),
  );

  final Pty _pty;
  bool _closed = false;

  @override
  final Stream<Uint8List> output;

  @override
  Future<int> get exitCode => _pty.exitCode;

  int get pid => _pty.pid;

  @override
  void write(Uint8List input) {
    if (!_closed) _pty.write(input);
  }

  @override
  void resize(int cols, int rows) {
    if (!_closed && cols > 0 && rows > 0) _pty.resize(rows, cols);
  }

  /// Hangs up the session (SIGHUP, like closing a terminal window), then
  /// kills it if it is still there after a second.
  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _pty.kill(ProcessSignal.sighup);
    try {
      await _pty.exitCode.timeout(const Duration(seconds: 1));
    } on TimeoutException {
      _pty.kill(ProcessSignal.sigkill);
    }
  }
}

/// Host shells in the project folder and `docker exec` shells in containers.
class PtyTerminalLauncher implements TerminalLauncher {
  PtyTerminalLauncher({Map<String, String>? env, this.docker = 'docker'})
    : _env = env ?? Platform.environment;

  final Map<String, String> _env;
  final String docker;

  /// bash when the image has it, else sh.
  static const containerCommand = 'if command -v bash >/dev/null 2>&1; then exec bash; else exec sh; fi';

  String get _home => _env['HOME'] ?? '/';

  String _expand(String path) => path == '~' || path.startsWith('~/') ? _home + path.substring(1) : path;

  @override
  Future<AppResult<TerminalSession>> hostShell({String? workingDirectory}) async {
    final dir = workingDirectory == null ? _home : _expand(workingDirectory);
    final shell = _env['SHELL'] ?? '/bin/bash';
    return _start(
      () => PtySession.start(
        shell,
        workingDirectory: Directory(dir).existsSync() ? dir : _home,
        environment: {if (_env['SHELL'] != null) 'SHELL': shell},
      ),
    );
  }

  @override
  Future<AppResult<TerminalSession>> command(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String> environment = const {},
  }) async => _start(
    () => PtySession.start(
      executable,
      arguments: arguments,
      workingDirectory: workingDirectory == null ? _home : _expand(workingDirectory),
      environment: environment,
    ),
  );

  @override
  Future<AppResult<TerminalSession>> containerShell(String containerId) async => _start(
    () => PtySession.start(
      docker,
      arguments: ['exec', '-it', '-e', 'TERM=xterm-256color', containerId, 'sh', '-c', containerCommand],
    ),
  );

  AppResult<TerminalSession> _start(PtySession Function() start) {
    try {
      return Ok(start());
    } on Object catch (e) {
      return Err(UnknownFailure("Couldn't start the terminal: $e"));
    }
  }
}
