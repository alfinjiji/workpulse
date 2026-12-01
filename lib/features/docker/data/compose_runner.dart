import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:workpulse_core/workpulse_core.dart';

/// Runs `docker compose -p <name> -f <file> up -d | down` in the project
/// folder and streams every output line to [output] (the log panel).
class DockerComposeRunner implements ComposeRunner {
  DockerComposeRunner({this.executable = 'docker'});

  final String executable;
  final _out = StreamController<String>.broadcast();

  @override
  Stream<String> get output => _out.stream;

  @override
  Future<AppResult<void>> up(Project project) => _run(project, ['up', '-d', '--remove-orphans']);

  @override
  Future<AppResult<void>> down(Project project) => _run(project, ['down']);

  Future<AppResult<void>> _run(Project p, List<String> verb) async {
    if (!p.hasLocalStack) return Err(NotFoundFailure('${p.name} has no compose file'));
    final args = ['compose', '-p', p.composeProject, '-f', p.composeFile!, ...verb];
    _out.add('\$ docker ${args.join(' ')}');
    final Process proc;
    try {
      proc = await Process.start(executable, args, workingDirectory: p.localPath);
    } on ProcessException catch (e) {
      _out.add(e.message);
      return const Err(DockerFailure('The docker CLI was not found'));
    }
    var last = '';
    void line(String l) {
      if (l.trim().isEmpty) return;
      last = l;
      _out.add(l);
    }

    // Compose writes its progress to stderr.
    await Future.wait([
      proc.stdout.transform(utf8.decoder).transform(const LineSplitter()).forEach(line),
      proc.stderr.transform(utf8.decoder).transform(const LineSplitter()).forEach(line),
    ]);
    final code = await proc.exitCode;
    if (code == 0) return const Ok(null);
    return Err(DockerFailure(last.isEmpty ? 'docker compose ${verb.first} exited with $code' : last));
  }
}
