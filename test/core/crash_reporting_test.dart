import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workpulse/core/github/github_client.dart';
import 'package:workpulse/core/logging/crash_reporting.dart';
import 'package:workpulse_core/workpulse_core.dart';

class RecordingFiler implements CrashFiler {
  final filed = <CrashReport>[];
  AppFailure? fail;

  @override
  Future<AppResult<String>> file(CrashReport report) async {
    if (fail case final f?) return Err(f);
    filed.add(report);
    return const Ok('https://github.com/o/r/issues/1');
  }
}

/// GitHub's GraphQL + REST for one repo with project 10, in memory.
class FakeGitHub {
  final issues = <Map<String, Object?>>[];
  final comments = <String>[];
  final calls = <String>[];

  /// Tag → publishedAt.
  final releases = <String, String>{};
  String? labelId;
  String? status;

  late final client = MockClient((req) async {
    if (req.url.path == '/repos/o/r/labels') {
      calls.add('createLabel');
      labelId = 'L1';
      return http.Response(jsonEncode({'node_id': 'L1'}), 201);
    }
    final j = jsonDecode(req.body) as Map<String, Object?>;
    final q = j['query']! as String;
    final v = (j['variables'] as Map).cast<String, Object?>();
    final name = RegExp(r'(query|mutation) (\w+)').firstMatch(q)!.group(2)!;
    calls.add(name);
    Map<String, Object?> data = switch (name) {
      'CrashTarget' => {
        'repository': {
          'id': 'R1',
          'label': labelId == null ? null : {'id': labelId},
          'issues': {
            'nodes': [
              for (final i in issues)
                if (i['closedAt'] == null) i,
            ],
          },
          'closed': {
            'nodes': [
              for (final i in issues)
                if (i['closedAt'] != null) i,
            ],
          },
          'release': releases[v['tag']] == null ? null : {'publishedAt': releases[v['tag']]},
        },
      },
      'CrashReopen' => () {
        issues.firstWhere((i) => i['id'] == v['issue']).remove('closedAt');
        return <String, Object?>{
          'reopenIssue': {
            'issue': {'id': v['issue']},
          },
        };
      }(),
      'CrashIssue' => () {
        final issue = {
          'id': 'I${issues.length + 1}',
          'url': 'https://x/${issues.length + 1}',
          'body': v['body'],
        };
        expect(v['labels'], ['L1']);
        issues.add(issue);
        return {
          'createIssue': {'issue': issue},
        };
      }(),
      'CrashComment' => () {
        comments.add(v['body']! as String);
        return <String, Object?>{
          'addComment': {
            'subject': {'id': v['subject']},
          },
        };
      }(),
      'CrashProject' => {
        'repositoryOwner': {
          'projectV2': {
            'id': 'P10',
            'field': {
              'id': 'F1',
              'options': [
                {'id': 'o-todo', 'name': 'Todo'},
                {'id': 'o-backlog', 'name': 'Backlog'},
              ],
            },
          },
        },
      },
      'CrashToProject' => {
        'addProjectV2ItemById': {
          'item': {'id': 'PI1'},
        },
      },
      'CrashStatus' => () {
        status = v['option'] as String?;
        return <String, Object?>{'updateProjectV2ItemFieldValue': <String, Object?>{}};
      }(),
      _ => throw StateError(name),
    };
    return http.Response.bytes(utf8.encode(jsonEncode({'data': data})), 200);
  });
}

StackTrace _trace() => StackTrace.fromString(
  '#0      Foo.bar (package:workpulse/features/notes/a.dart:10:5)\n'
  '#1      main (package:workpulse/main.dart:3:1)\n',
);

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('crash-test-'));
  tearDown(() => tmp.deleteSync(recursive: true));

  CrashReporter reporter({RecordingFiler? filer}) {
    final logs = Directory('${tmp.path}/logs')..createSync();
    File('${logs.path}/workpulse.log').writeAsStringSync(
      [for (var i = 0; i < 80; i++) 'line $i from /home/alice/x by me@example.com'].join('\n'),
    );
    return CrashReporter(
      release: '0.3.0',
      directory: Directory('${tmp.path}/crashes'),
      logDirectory: logs,
      clock: () => DateTime.utc(2026, 12, 6, 16, 44),
    )..filer = filer;
  }

  test('scrubText masks tokens, e-mail addresses and the home path', () {
    expect(
      scrubText(
        'push by dev@example.com with ghp_abcdefghijklmnopqrstuvwxyz0123456789 in /home/alice/x',
        home: '/home/alice',
      ),
      allOf(isNot(contains('ghp_')), contains('<email>'), contains('~/x'), isNot(contains('alice'))),
    );
  });

  test('a report is scrubbed and fingerprinted by type and app frames, not line numbers', () {
    final a = buildCrashReport(
      StateError('bad /home/alice/f'),
      _trace(),
      version: '0.3.0',
      channel: 'deb',
      at: DateTime.utc(2026),
      home: '/home/alice',
      logTail: const ['token ghp_abcdefghijklmnopqrstuvwxyz0123456789'],
    );
    final moved = buildCrashReport(
      StateError('other'),
      StackTrace.fromString(
        '#0      Foo.bar (package:workpulse/features/notes/a.dart:99:1)\n#1      main (package:workpulse/main.dart:4:1)',
      ),
      version: '0.3.1',
      channel: 'deb',
      at: DateTime.utc(2026),
    );
    expect(a.message, 'Bad state: bad ~/f');
    expect(a.title, 'Crash: StateError: Bad state: bad ~/f');
    expect(a.logTail.single, isNot(contains('ghp_')));
    expect(a.fingerprint, moved.fingerprint);
    expect(a.issueBody(), contains(CrashReport.marker(a.fingerprint)));
    expect(a.issueBody(), contains('package:workpulse/features/notes/a.dart'));
  });

  test('off: nothing is recorded or sent', () {
    final filer = RecordingFiler();
    reporter(filer: filer).capture(StateError('x'), _trace());
    expect(Directory('${tmp.path}/crashes').existsSync(), isFalse);
    expect(filer.filed, isEmpty);
  });

  test('on: a crash is written to disk first, filed once per session, and kept while offline', () async {
    final filer = RecordingFiler()..fail = const NetworkFailure('offline');
    final r = reporter(filer: filer);
    await r.setEnabled(true);
    r
      ..capture(StateError('x'), _trace())
      ..capture(StateError('x'), _trace()); // same crash again this session
    await r.flush();
    final pending = Directory('${tmp.path}/crashes').listSync();
    expect(pending, hasLength(1));
    final saved = CrashReport.fromJson(jsonDecode(File(pending.single.path).readAsStringSync()))!;
    expect(saved.logTail, hasLength(50));
    expect(saved.logTail.last, allOf(startsWith('line 79 from'), endsWith('by <email>')));

    // Next launch, back online.
    filer.fail = null;
    final next = reporter(filer: filer);
    await next.setEnabled(true);
    expect(filer.filed.single.type, 'StateError');
    expect(Directory('${tmp.path}/crashes').listSync(), isEmpty);
  });

  test('GitHub: a new crash becomes a labelled issue in Backlog; a repeat becomes a comment', () async {
    final gh = FakeGitHub();
    final filer = GitHubCrashFiler(
      GitHubClient(http: gh.client, token: () async => 't'),
      owner: 'o',
      repo: 'r',
    );
    final report = buildCrashReport(
      StateError('x'),
      _trace(),
      version: '0.3.0',
      channel: 'deb',
      at: DateTime.utc(2026),
    );

    final first = await filer.file(report);
    expect(first, isA<Ok<String, AppFailure>>());
    expect(gh.calls, [
      'CrashTarget',
      'createLabel',
      'CrashIssue',
      'CrashProject',
      'CrashToProject',
      'CrashStatus',
    ]);
    expect(gh.status, 'o-backlog');

    gh.calls.clear();
    await filer.file(report);
    expect(gh.calls, ['CrashTarget', 'CrashComment']);
    expect(gh.issues, hasLength(1));
    expect(gh.comments.single, contains('Happened again'));
  });

  test(
    'GitHub: a repeat of a closed crash comments there; reopens only from a build released after the close',
    () async {
      final gh = FakeGitHub()
        ..labelId = 'L1'
        ..releases.addAll({'v0.6.0': '2026-12-06T14:33:19Z', 'v0.6.2': '2026-12-07T09:00:00Z'});
      final filer = GitHubCrashFiler(
        GitHubClient(http: gh.client, token: () async => 't'),
        owner: 'o',
        repo: 'r',
      );
      CrashReport report(String version) => buildCrashReport(
        StateError('x'),
        _trace(),
        version: version,
        channel: 'deb',
        at: DateTime.utc(2026),
      );
      await filer.file(report('0.5.0'));
      gh.issues.single['closedAt'] = '2026-12-06T15:06:00Z'; // fixed in 0.6.1

      // 0.6.0 was out before the fix: comment, stay closed, no new issue.
      gh.calls.clear();
      final old = await filer.file(report('0.6.0'));
      expect(old, const Ok<String, AppFailure>('https://x/1'));
      expect(gh.calls, ['CrashTarget', 'CrashComment']);
      expect(gh.issues, hasLength(1));
      expect(gh.issues.single['closedAt'], isNotNull);
      expect(gh.comments.last, contains('0.6.0 predates the fix'));

      // A dev build with no release: same.
      gh.calls.clear();
      await filer.file(report('0.7.0-dev'));
      expect(gh.calls, ['CrashTarget', 'CrashComment']);

      // 0.6.2 came out after the close: the fix did not hold, so reopen.
      gh.calls.clear();
      await filer.file(report('0.6.2'));
      expect(gh.calls, ['CrashTarget', 'CrashReopen', 'CrashComment']);
      expect(gh.issues.single['closedAt'], isNull);
      expect(gh.comments.last, contains('Reopened'));
    },
  );
}
