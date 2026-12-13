import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/features/agents/data/checks_runner.dart';
import 'package:workpulse/features/agents/data/git_workspace.dart';
import 'package:workpulse/features/agents/data/resource_governor.dart';
import 'package:workpulse_core/workpulse_core.dart';

ResourceGovernor governor() =>
    ResourceGovernor(concurrency: () => 1, pauseLowRam: () => false, pauseOnBattery: () => false);

void git(List<String> args, String dir) {
  final r = Process.runSync('git', [
    '-c',
    'user.name=t',
    '-c',
    'user.email=t@example.com',
    '-c',
    'init.defaultBranch=main',
    ...args,
  ], workingDirectory: dir);
  if (r.exitCode != 0) throw StateError('git ${args.join(' ')}: ${r.stderr}');
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('wp-agents-'));
  tearDown(() => tmp.deleteSync(recursive: true));

  group('check commands', () {
    test('from the Checks block of this repo\'s CLAUDE.md', () {
      final cmds = checkCommands(Directory.current.path);
      expect(cmds.first, startsWith('dart format --set-exit-if-changed'));
      expect(cmds, contains('flutter build linux --debug'));
      expect(cmds, hasLength(5));
    });

    test('from CI workflows, without deploy, upload or runner set-up steps', () {
      const yaml = '''
jobs:
  test:
    steps:
      - uses: actions/checkout@v4
      - run: sudo apt-get install -y ninja-build
      - run: flutter analyze
      - name: Tests
        run: |
          echo starting
          flutter test --timeout 30s
          dart test
      - run: ./deploy.sh prod
      - run: echo \${{ secrets.TOKEN }}
''';
      expect(commandsFromWorkflow(yaml), ['flutter analyze', 'flutter test --timeout 30s', 'dart test']);
    });

    test('a Checks heading without a code block has no commands', () {
      expect(commandsFromMarkdown('## Checks\nRun the tests.\n## Other\n```\nrm -rf /\n```\n'), isEmpty);
    });
  });

  group('ChecksRunner', () {
    test('a noisy failing flutter test log is trimmed to at most 60 lines', () async {
      final log = StringBuffer();
      for (var i = 0; i < 400; i++) {
        log.write('00:0${i % 10} +$i: loading test/board_test.dart\r');
      }
      for (var i = 0; i < 80; i++) {
        log
          ..writeln('Expected: <$i>')
          ..writeln('  Actual: <0>')
          ..writeln('package:test_api/src/expect.dart 120:31  fail')
          ..writeln('test/board_test.dart:${100 + i}:7  main.<fn>')
          ..writeln('#$i      main (file:///x.dart:1)');
      }
      log.writeln('00:09 +399 -80: Some tests failed.');
      File('${tmp.path}/out.txt').writeAsStringSync(log.toString());
      final report = (await ChecksRunner(governor: governor()).run(
        tmp.path,
        commands: ['true', 'cat out.txt | tail -c 100000; exit 1'],
      ) as Ok<CheckReport, AppFailure>).value;
      expect(report.passed, isFalse);
      expect(report.failures.length, lessThanOrEqualTo(kMaxFailureLines));
      expect(report.failures.first, r'$ cat out.txt | tail -c 100000; exit 1');
      expect(report.failures, contains('test/board_test.dart:100:7  main.<fn>'));
      expect(report.failures.where((l) => l.contains('package:test_api')), isEmpty);
      expect(report.failures.toSet(), hasLength(report.failures.length), reason: 'no duplicates');
    });

    test('a failing command in a pipe fails (pipefail); passing checks pass', () async {
      final runner = ChecksRunner(governor: governor());
      final fail =
          (await runner.run(tmp.path, commands: ['false | tail -1']) as Ok<CheckReport, AppFailure>).value;
      expect(fail.passed, isFalse);
      final pass =
          (await runner.run(tmp.path, commands: ['true', 'echo ok']) as Ok<CheckReport, AppFailure>).value;
      expect(pass.passed, isTrue);
    });

    test('no checks found is an error', () async {
      expect(await ChecksRunner(governor: governor()).run(tmp.path), isA<Err<Object?, Object?>>());
    });

    test('checks never get the GitHub tokens', () async {
      final runner = ChecksRunner(
        governor: governor(),
        environment: {'PATH': Platform.environment['PATH']!, 'GH_TOKEN': 'secret'},
      );
      final r = (await runner.run(
        tmp.path,
        commands: [r'test -z "$GH_TOKEN"'],
      ) as Ok<CheckReport, AppFailure>).value;
      expect(r.passed, isTrue);
    });
  });

  group('GitAgentWorkspace', () {
    late String clone;
    late GitAgentWorkspace ws;
    const repo = RepoRef('alfinjiji', 'nestofar');
    setUp(() {
      clone = '${tmp.path}/clone';
      Directory(clone).createSync();
      git(['init', '-q'], clone);
      File('$clone/CLAUDE.md').writeAsStringSync('# Notes\n## Checks\n```\ntest -f CLAUDE.md\n```\n');
      git(['add', '.'], clone);
      git(['commit', '-q', '-m', 'init'], clone);
      ws = GitAgentWorkspace(
        clonePath: (r) async => r.fullName == repo.fullName ? clone : null,
        checks: ChecksRunner(governor: governor()),
        root: '${tmp.path}/worktrees',
      );
    });

    test(
      'opens a worktree per task on its agent branch, reuses it, runs its checks and removes it',
      () async {
        final branch = agentBranch(62, 'Face-grouping job queue!');
        expect(branch, 'agent/62-face-grouping-job-queue');
        final wt = (await ws.open(repo, branch) as Ok<Worktree, AppFailure>).value;
        expect(wt.path, '${tmp.path}/worktrees/nestofar/agent-62-face-grouping-job-queue');
        expect(ws.exists(wt.path), isTrue);
        expect(File('${wt.path}/CLAUDE.md').existsSync(), isTrue);
        final head = Process.runSync('git', ['branch', '--show-current'], workingDirectory: wt.path);
        expect('${head.stdout}'.trim(), branch);
        // Opening again (a resumed run) reuses it.
        expect((await ws.open(repo, branch) as Ok<Worktree, AppFailure>).value.path, wt.path);

        final report = (await ws.runChecks(wt) as Ok<CheckReport, AppFailure>).value;
        expect(report.passed, isTrue);

        Directory('${wt.path}/.dart_tool').createSync();
        expect(await ws.remove(wt), isA<Ok<Object?, Object?>>());
        expect(Directory(wt.path).existsSync(), isFalse);
        final list = Process.runSync('git', ['worktree', 'list'], workingDirectory: clone);
        expect('${list.stdout}', isNot(contains('agent-62')));
        // The branch stays: the app pushes it and a PR may point at it.
        final again = (await ws.open(repo, branch) as Ok<Worktree, AppFailure>).value;
        expect(ws.exists(again.path), isTrue);
      },
    );

    test('a branch with no work of its own catches up with the default branch', () async {
      final origin = '${tmp.path}/origin.git';
      git(['clone', '-q', '--bare', clone, origin], tmp.path);
      git(['remote', 'add', 'origin', origin], clone);
      git(['fetch', '-q', 'origin'], clone);
      git(['remote', 'set-head', 'origin', 'main'], clone);
      Future<Worktree> open(String b) async => (await ws.open(repo, b) as Ok<Worktree, AppFailure>).value;
      final idle = await open('agent/1-planned');
      final busy = await open('agent/2-started');
      File('${busy.path}/wip.txt').writeAsStringSync('half done\n');

      // main moves on while the plans wait for approval.
      File('$clone/new.txt').writeAsStringSync('later\n');
      git(['add', '.'], clone);
      git(['commit', '-q', '-m', 'later'], clone);
      git(['push', '-q', 'origin', 'main'], clone);

      await open('agent/1-planned');
      await open('agent/2-started');
      expect(File('${idle.path}/new.txt').existsSync(), isTrue);
      expect(File('${busy.path}/new.txt').existsSync(), isFalse, reason: 'work in progress is left alone');
    });

    test('only agent/* branches; a repo without a local clone says so', () async {
      expect(await ws.open(repo, 'main'), isA<Err<Object?, Object?>>());
      expect(await ws.open(repo, 'agent/../main'), isA<Err<Object?, Object?>>());
      final r = await ws.open(const RepoRef('x', 'y'), 'agent/1-a');
      expect((r as Err<Object?, Object?>).error, isA<NotFoundFailure>());
    });

    test('checks on a deleted worktree fail cleanly', () async {
      final r = await ws.runChecks(const Worktree(repo: repo, path: '/nope', branch: 'agent/1'));
      expect((r as Err<Object?, Object?>).error, isA<NotFoundFailure>());
    });
  });
}
