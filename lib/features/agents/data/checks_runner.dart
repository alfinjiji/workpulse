import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:workpulse_core/workpulse_core.dart';

import 'claude_cli_runtime.dart';
import 'resource_governor.dart';

/// Most check commands run per attempt.
const kMaxCheckCommands = 10;

/// Words that mark a CI step as something agents must never run.
final _unsafe = RegExp(
  r'\b(deploy|release|publish|docker\s+push|gh\s+release|upload|scp|rsync|ssh)\b|actions/',
  caseSensitive: false,
);

/// The repo's check commands: the first code block under a "Checks" heading
/// of `CLAUDE.md` (or `AGENTS.md`), else the `run:` steps of its CI
/// workflows. Deploy, release and upload steps are left out.
List<String> checkCommands(String repoDir) {
  for (final name in ['CLAUDE.md', 'AGENTS.md']) {
    final f = File(p.join(repoDir, name));
    if (f.existsSync()) {
      final cmds = commandsFromMarkdown(f.readAsStringSync());
      if (cmds.isNotEmpty) return cmds;
    }
  }
  final wf = Directory(p.join(repoDir, '.github', 'workflows'));
  if (!wf.existsSync()) return const [];
  final files =
      wf
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.yml') || f.path.endsWith('.yaml'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  return {for (final f in files) ...commandsFromWorkflow(f.readAsStringSync())}
      .take(kMaxCheckCommands)
      .toList();
}

/// Lines of the first fenced block after a `#… Checks` heading.
List<String> commandsFromMarkdown(String md) {
  final lines = const LineSplitter().convert(md);
  final heading = lines.indexWhere((l) => RegExp(r'^#{1,6}\s*Checks\b', caseSensitive: false).hasMatch(l));
  if (heading < 0) return const [];
  final open = lines.indexWhere((l) => l.trimLeft().startsWith('```'), heading + 1);
  if (open < 0) return const [];
  // Another heading before the block: the section has no commands.
  if (lines.sublist(heading + 1, open).any((l) => l.startsWith('#'))) return const [];
  final out = <String>[];
  for (final l in lines.skip(open + 1)) {
    if (l.trimLeft().startsWith('```')) break;
    final c = l.trim();
    if (c.isEmpty || c.startsWith('#') || _unsafe.hasMatch(c)) continue;
    out.add(c);
  }
  return out.take(kMaxCheckCommands).toList();
}

/// The `run:` commands of a GitHub Actions workflow (one per line of a
/// `run: |` block). Lines that set up the runner rather than check the code
/// (`apt-get`, `sudo`, `echo`, exports) are skipped.
List<String> commandsFromWorkflow(String yaml) {
  final lines = const LineSplitter().convert(yaml);
  final out = <String>[];
  final skip = RegExp(r'^(sudo|apt|apt-get|echo|export|cd\s|mkdir|curl|wget|if |fi$|then$|else$|done$)');
  void add(String c) {
    final t = c.trim();
    if (t.isEmpty || t.startsWith('#') || skip.hasMatch(t) || t.contains(r'${{') || _unsafe.hasMatch(t)) {
      return;
    }
    out.add(t);
  }

  for (var i = 0; i < lines.length; i++) {
    final m = RegExp(r'^(\s*)-?\s*run:\s*(.*)$').firstMatch(lines[i]);
    if (m == null) continue;
    final rest = m.group(2)!.trim();
    if (rest != '|' && rest != '>' && rest != '|-' && rest != '>-') {
      add(rest);
      continue;
    }
    final indent = m.group(1)!.length;
    while (i + 1 < lines.length) {
      final next = lines[i + 1];
      final ni = next.length - next.trimLeft().length;
      if (next.trim().isNotEmpty && ni <= indent + 1) break;
      i++;
      add(next);
    }
  }
  return out;
}

/// Runs a worktree's checks one after another (stopping at the first that
/// fails) through the governor's heavy slot, at low priority, without the
/// GitHub tokens or SSH agent. A failure keeps at most `kMaxFailureLines`
/// de-duplicated error lines.
class ChecksRunner {
  ChecksRunner({
    required ResourceGovernor governor,
    ProcessStarter? start,
    CommandWrapper wrap = CommandWrapper.none,
    Map<String, String>? environment,
    this.timeout = const Duration(minutes: 15),
    this.git = 'git',
  }) : _governor = governor,
       _start = start ?? Process.start,
       _wrap = wrap,
       _env = environment ?? Platform.environment;

  final ResourceGovernor _governor;
  final ProcessStarter _start;
  final CommandWrapper _wrap;
  final Map<String, String> _env;
  final Duration timeout;
  final String git;

  /// Output kept per command (the tail matters most).
  static const _maxOutput = 2 * 1024 * 1024;

  Future<AppResult<CheckReport>> run(String dir, {List<String>? commands}) async {
    final cmds = commands ?? checkCommands(dir);
    if (cmds.isEmpty) {
      return const Err(NotFoundFailure('No checks found: add a "Checks" code block to CLAUDE.md'));
    }
    return _governor.heavy(() async {
      for (final cmd in cmds) {
        final r = await _exec('bash', ['-o', 'pipefail', '-c', cmd], dir);
        if (r.code != 0) {
          final output = r.out.replaceAll('\r', '\n');
          final lines = trimFailures(output, maxLines: kMaxFailureLines - 1);
          return Ok(
            CheckReport(
              passed: false,
              failures: [
                '\$ $cmd${r.code == -1 ? '  (timed out)' : ''}',
                ...(lines.isEmpty ? _tail(output, kMaxFailureLines - 1) : lines).map(maskSecrets),
              ],
              diffLines: await diffLines(dir),
            ),
          );
        }
      }
      return Ok(CheckReport(passed: true, diffLines: await diffLines(dir)));
    });
  }

  /// Lines changed on the branch since it left the default branch.
  Future<int> diffLines(String dir) async {
    final base = await _exec(git, ['merge-base', 'HEAD', 'origin/HEAD'], dir, wrapped: false);
    final r = await _exec(
      git,
      ['diff', '--shortstat', if (base.code == 0) base.out.trim() else 'HEAD'],
      dir,
      wrapped: false,
    );
    var n = 0;
    for (final m in RegExp(r'(\d+) (insertion|deletion)').allMatches(r.out)) {
      n += int.parse(m.group(1)!);
    }
    return n;
  }

  Future<({int code, String out})> _exec(
    String exe,
    List<String> args,
    String dir, {
    bool wrapped = true,
  }) async {
    final (e, a) = wrapped ? _wrap.wrap(exe, args) : (exe, args);
    final Process proc;
    try {
      proc = await _start(
        e,
        a,
        workingDirectory: dir,
        environment: {
          for (final kv in _env.entries)
            if (!kAgentEnvDenylist.contains(kv.key)) kv.key: kv.value,
          'GIT_TERMINAL_PROMPT': '0',
          'CI': 'true',
        },
        includeParentEnvironment: false,
      );
    } on ProcessException catch (x) {
      return (code: 127, out: x.message);
    }
    final buf = StringBuffer();
    void keep(String s) {
      buf.write(s);
      if (buf.length > _maxOutput) {
        final tail = buf.toString().substring(buf.length - _maxOutput ~/ 2);
        buf
          ..clear()
          ..write(tail);
      }
    }

    final done = Future.wait([
      proc.stdout.transform(const Utf8Decoder(allowMalformed: true)).forEach(keep),
      proc.stderr.transform(const Utf8Decoder(allowMalformed: true)).forEach(keep),
    ]);
    final code = await proc.exitCode.timeout(
      timeout,
      onTimeout: () {
        proc.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
    await done.timeout(const Duration(seconds: 5), onTimeout: () => const []);
    return (code: code, out: buf.toString());
  }

  static List<String> _tail(String output, int n) {
    final lines = output.split('\n').where((l) => l.trim().isNotEmpty).toList();
    return lines.sublist(lines.length > n ? lines.length - n : 0);
  }
}
