import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:workpulse_core/workpulse_core.dart';

/// Runs `docker compose -p <name> -f <file> up -d | down` in each of the
/// project's folders and streams every output line to [output] (the log panel).
class DockerComposeRunner implements ComposeRunner {
  DockerComposeRunner({this.executable = 'docker'});

  final String executable;
  final _out = StreamController<String>.broadcast();

  @override
  Stream<String> get output => _out.stream;

  @override
  Future<AppResult<void>> up(Project project) async {
    if (!project.hasLocalStack) return Err(NotFoundFailure('${project.name} has no compose file'));
    final stacks = project.enabledStacks;
    for (final s in stacks) {
      // Two folders sharing one name would remove each other as orphans.
      final alone = stacks.where((o) => o.name == s.name).length == 1;
      final r = await _run(s, ['up', '-d', if (alone) '--remove-orphans']);
      if (r case Err()) return r;
    }
    return const Ok(null);
  }

  /// Takes every folder down, even after one fails.
  @override
  Future<AppResult<void>> down(Project project) async {
    AppResult<void> result = const Ok(null);
    for (final s in project.enabledStacks) {
      final r = await _run(s, ['down']);
      if (r case Err()) result = r;
    }
    return result;
  }

  Future<AppResult<void>> _run(ComposeStack s, List<String> verb) async {
    final args = ['compose', '-p', s.name, '-f', s.composeFile, ...verb];
    _out.add('\$ docker ${args.join(' ')}');
    final Process proc;
    try {
      proc = await Process.start(executable, args, workingDirectory: s.dir);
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
