import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/features/agents/data/claude_cli_runtime.dart';
import 'package:workpulse/features/agents/data/resource_governor.dart';
import 'package:workpulse_core/workpulse_core.dart';

import 'fake_process.dart';

AgentInvocation inv({
  String? resume,
  List<String> tools = const ['Read', 'Grep', 'Edit', 'Bash'],
  String? dir = '/work/repo',
  String prompt = 'Fix #62',
}) => AgentInvocation(
  runId: 'run-62',
  step: WorkflowStep.code,
  roleId: 'dev',
  model: ModelTier.sonnet,
  systemPrefix: 'You are the senior full-stack engineer.',
  prompt: prompt,
  allowedTools: tools,
  maxTurns: 30,
  workingDirectory: dir,
  resumeSessionId: resume,
);

List<RunEvent> parse(String name) {
  final p = StreamJsonParser();
  return [for (final l in fixture(name)) ...p.add(l)];
}

void main() {
  group('stream-json contract (recorded fixtures)', () {
    test('a real run: tool use, text, running usage and the result', () {
      final events = parse('stream_tool_use.jsonl');
      final tool = events.whereType<RunToolUse>().single;
      expect((tool.tool, tool.summary), ('Read', 'note.txt'));
      expect(events.whereType<RunText>().map((e) => e.text), ['42']);
      expect(events.whereType<RunUsage>(), hasLength(2));
      final result = events.last as RunResult;
      expect(result.text, '42');
      expect(result.isError, isFalse);
      expect(result.sessionId, '11111111-2222-3333-4444-555555555555');
      expect(
        (result.usage.input, result.usage.output, result.usage.cacheRead, result.usage.cacheWrite),
        (4, 110, 65431, 11705),
      );
      expect(result.usage.costUsd, closeTo(0.00305, 0.00001));
      // Cache reads count at 10%.
      expect(result.usage.weighted, 4 + 110 + 11705 + 6543);
    });

    test('lines after the result (summaries) are ignored', () {
      final p = StreamJsonParser();
      for (final l in fixture('stream_tool_use.jsonl')) {
        p.add(l);
      }
      expect(p.finished, isTrue);
      expect(p.add('{"type":"assistant","message":{"content":[{"type":"text","text":"late"}]}}'), isEmpty);
      expect(p.end(0, ''), isNull);
    });

    test('hitting the turn limit is a failed result with the tokens used', () {
      final events = parse('stream_max_turns.jsonl');
      expect(events.whereType<RunToolUse>().single.summary, 'Run the board tests');
      final r = events.last as RunResult;
      expect((r.isError, r.text), (true, 'Stopped: hit the turn limit'));
      expect(r.usage.costUsd, 0.0123);
    });

    test('a 429 is a rate-limited error, not a failed step', () {
      final e = parse('stream_rate_limited.jsonl').single as RunError;
      expect(e.rateLimited, isTrue);
    });

    test('garbage lines are skipped; exiting without a result is an error', () {
      final p = StreamJsonParser();
      final events = [for (final l in fixture('stream_crash.jsonl')) ...p.add(l)];
      expect(events.whereType<RunText>().single.text, 'Half');
      final err = p.end(1, 'Error: connection reset\n')!;
      expect(err.message, 'Claude Code exited with code 1: Error: connection reset');
      expect(err.rateLimited, isFalse);
    });
  });

  group('arguments', () {
    test('headless stream-json in the worktree, role tools without a blanket Bash', () {
      final args = claudeArgs(inv(), CliFeatures.assumed);
      expect(args.take(5), ['-p', 'Fix #62', '--output-format', 'stream-json', '--verbose']);
      expect(args, containsAllInOrder(['--model', 'sonnet']));
      expect(args, containsAllInOrder(['--append-system-prompt', 'You are the senior full-stack engineer.']));
      expect(args, containsAllInOrder(['--allowedTools', 'Read,Grep,Edit']));
      expect(args, containsAllInOrder(['--permission-mode', 'acceptEdits']));
      expect(args, isNot(contains('--resume')));
      // This CLI version has no --max-turns in --help: left out.
      expect(args, isNot(contains('--max-turns')));
    });

    test('flags follow --help; a retry resumes its session', () {
      final f = CliFeatures.fromHelp('  --max-turns <n>\n  --allowedTools\n  --permission-mode\n');
      final args = claudeArgs(inv(resume: 'sess-1'), f);
      expect(args, containsAllInOrder(['--max-turns', '30']));
      expect(args, containsAllInOrder(['--resume', 'sess-1']));
      expect(args, isNot(contains('--append-system-prompt')));
    });

    test('a role that only reads cannot edit or run commands', () {
      final args = claudeArgs(inv(tools: const ['Read', 'Grep', 'Glob']), CliFeatures.assumed);
      expect(args[args.indexOf('--disallowedTools') + 1], 'Edit,Write,MultiEdit,NotebookEdit,Bash');
      expect(args, containsAllInOrder(['--permission-mode', 'dontAsk']));
      final older = CliFeatures.fromHelp('  --permission-mode\n  --allowedTools\n');
      expect(claudeArgs(inv(tools: const ['Read']), older), isNot(contains('--permission-mode')));
      expect(claudeArgs(inv(), CliFeatures.assumed), isNot(contains('--disallowedTools')));
    });

    test('a text-only call denies the tools that act', () {
      final args = claudeArgs(inv(tools: const []), CliFeatures.assumed);
      expect(args, isNot(contains('--allowedTools')));
      expect(args[args.indexOf('--disallowedTools') + 1], contains('Bash'));
    });

    test('secrets in the prompt are masked', () {
      final args = claudeArgs(
        inv(prompt: 'use token ghp_abcdefghijklmnopqrstuvwxyz0123456789'),
        CliFeatures.assumed,
      );
      expect(args[1], isNot(contains('ghp_abcdefghijklmnopqrstuvwxyz0123456789')));
    });

    test('low priority and its own process group where installed', () {
      const w = CommandWrapper(nice: true, ionice: true, setsid: true);
      final (exe, args) = w.wrap('claude', ['-p']);
      expect(exe, 'setsid');
      expect(args, ['nice', '-n', '10', 'ionice', '-c3', 'claude', '-p']);
      expect(CommandWrapper.none.wrap('claude', ['-p']).$1, 'claude');
    });
  });

  group('ClaudeCliRuntime', () {
    late Directory bin;
    late Map<String, String> env;
    setUp(() {
      bin = Directory.systemTemp.createTempSync('wp-cli-');
      File('${bin.path}/claude').writeAsStringSync('#!/bin/sh\n');
      env = {'PATH': bin.path, 'HOME': bin.path, 'GH_TOKEN': 'x', 'SSH_AUTH_SOCK': '/s', 'LANG': 'C'};
    });
    tearDown(() => bin.deleteSync(recursive: true));

    ClaudeCliRuntime runtime(ProcessRecorder rec, {Map<String, ProcessResult>? answers}) => ClaudeCliRuntime(
      start: rec.start,
      environment: env,
      scratchDir: '${bin.path}/scratch',
      run: (exe, args) async =>
          answers?[args.join(' ')] ?? ProcessResult(1, exe == 'kill' ? 0 : 1, '', 'unknown'),
    );

    test('detect: path, version, signed in and the flags it supports', () async {
      final rt = runtime(
        ProcessRecorder((_, _) => FakeProcess(const [])),
        answers: {
          '--version': ProcessResult(1, 0, '2.1.346 (Claude Code)\n', ''),
          '--help': ProcessResult(1, 0, '--max-turns <n>\n--allowedTools\n', ''),
          'auth status': ProcessResult(1, 0, '{"loggedIn": false}', ''),
        },
      );
      final info = (await rt.detect() as Ok<CliInfo, AppFailure>).value;
      expect(
        (info.path, info.version, info.signedIn),
        ('${bin.path}/claude', '2.1.346 (Claude Code)', false),
      );
      expect(rt.features.maxTurns, isTrue);
    });

    test('detect: not installed', () async {
      env['PATH'] = '/nowhere';
      env['HOME'] = '/nowhere';
      final r = await runtime(ProcessRecorder((_, _) => FakeProcess(const []))).detect();
      expect((r as Err<Object?, Object?>).error, isA<NotFoundFailure>());
    });

    test('run streams events and ends with the result, without GitHub tokens or the SSH agent', () async {
      final rec = ProcessRecorder((_, _) => FakeProcess(fixture('stream_tool_use.jsonl')));
      final events = await runtime(rec).run(inv()).toList();
      expect(events.last, isA<RunResult>());
      expect(events.whereType<RunToolUse>(), hasLength(1));
      final call = rec.calls.single;
      expect(call.exe, '${bin.path}/claude');
      expect(call.dir, '/work/repo');
      expect(call.env, isNot(contains('GH_TOKEN')));
      expect(call.env, isNot(contains('SSH_AUTH_SOCK')));
      expect(call.env!['LANG'], 'C');
    });

    test('a step without a worktree runs in the scratch folder', () async {
      final rec = ProcessRecorder((_, _) => FakeProcess(fixture('stream_tool_use.jsonl')));
      await runtime(rec).run(inv(dir: null)).toList();
      expect(rec.calls.single.dir, '${bin.path}/scratch');
    });

    test('a crash is reported with the last stderr line', () async {
      final rec = ProcessRecorder(
        (_, _) => FakeProcess(fixture('stream_crash.jsonl'), code: 2, stderr: 'boom\n'),
      );
      final events = await runtime(rec).run(inv()).toList();
      expect((events.last as RunError).message, 'Claude Code exited with code 2: boom');
    });

    test('cancel stops the process', () async {
      final proc = FakeProcess(const [], hang: true);
      final rt = runtime(ProcessRecorder((_, _) => proc));
      final events = <RunEvent>[];
      final done = rt.run(inv()).listen(events.add).asFuture<void>();
      await pumpEventQueue();
      await rt.cancel('run-62');
      await done;
      expect(proc.killed, isNotEmpty);
      expect(events.last, isA<RunError>());
    });

    test('a second run of the same task is refused while the first runs', () async {
      final rt = runtime(ProcessRecorder((_, _) => FakeProcess(const [], hang: true)));
      final first = rt.run(inv()).listen((_) {});
      await pumpEventQueue();
      final second = await rt.run(inv()).toList();
      expect((second.single as RunError).message, contains('already running'));
      await rt.cancel('run-62');
      await first.cancel();
    });
  });
}
