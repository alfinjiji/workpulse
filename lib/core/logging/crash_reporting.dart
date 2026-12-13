import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:workpulse_core/workpulse_core.dart';

import '../github/github_client.dart';
import 'app_logging.dart';

final _log = Logger('crash');

/// One uncaught error, scrubbed, as kept on disk until it is filed.
class CrashReport {
  const CrashReport({
    required this.fingerprint,
    required this.type,
    required this.message,
    required this.stack,
    required this.version,
    required this.channel,
    required this.os,
    required this.dart,
    required this.at,
    this.screen,
    this.logTail = const [],
  });

  /// Same error type and the same top app frames → same fingerprint; repeats
  /// become comments on one issue.
  final String fingerprint;
  final String type;
  final String message;
  final String stack;
  final String version;
  final String channel;
  final String os;
  final String dart;
  final DateTime at;
  final String? screen;
  final List<String> logTail;

  String get title {
    final first = message.split('\n').first.trim();
    final short = first.length > 90 ? '${first.substring(0, 90)}…' : first;
    return 'Crash: $type${short.isEmpty ? '' : ': $short'}';
  }

  static String marker(String fingerprint) => '<!-- workpulse-crash: $fingerprint -->';

  String _details() => [
    '| | |',
    '|---|---|',
    '| Version | `$version` ($channel) |',
    '| When | ${at.toUtc().toIso8601String()} |',
    '| Screen | `${screen ?? 'unknown'}` |',
    '| OS | `$os` |',
    '| Dart | `$dart` |',
  ].join('\n');

  String _fence(String s) => '```\n${s.replaceAll('```', "'''")}\n```';

  String issueBody() => _cap(
    [
      marker(fingerprint),
      'Filed automatically by WorkPulse (Settings → Updates → Send crash reports). '
          'Tokens, e-mail addresses and the home folder are removed.',
      '### Error',
      _fence('$type: $message'),
      '### Details',
      _details(),
      '### Stack trace',
      _fence(stack.isEmpty ? '(none)' : stack),
      if (logTail.isNotEmpty) ...[
        '<details><summary>Last ${logTail.length} log lines</summary>\n',
        _fence(logTail.join('\n')),
        '</details>',
      ],
    ].join('\n\n'),
  );

  /// [note] goes under the heading, e.g. why a closed issue stays closed.
  String commentBody({String? note}) => _cap(
    [
      'Happened again.',
      ?note,
      _details(),
      if (message.isNotEmpty) _fence('$type: $message'),
      '<details><summary>Stack trace</summary>\n',
      _fence(stack.isEmpty ? '(none)' : stack),
      '</details>',
      if (logTail.isNotEmpty) ...[
        '<details><summary>Last ${logTail.length} log lines</summary>\n',
        _fence(logTail.join('\n')),
        '</details>',
      ],
    ].join('\n\n'),
  );

  Map<String, Object?> toJson() => {
    'fingerprint': fingerprint,
    'type': type,
    'message': message,
    'stack': stack,
    'version': version,
    'channel': channel,
    'os': os,
    'dart': dart,
    'at': at.toUtc().toIso8601String(),
    'screen': screen,
    'logTail': logTail,
  };

  static CrashReport? fromJson(Object? j) {
    if (j is! Map) return null;
    String s(String k) => j[k] is String ? j[k] as String : '';
    final at = DateTime.tryParse(s('at'));
    if (at == null || s('fingerprint').isEmpty) return null;
    return CrashReport(
      fingerprint: s('fingerprint'),
      type: s('type'),
      message: s('message'),
      stack: s('stack'),
      version: s('version'),
      channel: s('channel'),
      os: s('os'),
      dart: s('dart'),
      at: at,
      screen: j['screen'] is String ? j['screen'] as String : null,
      logTail: [for (final l in (j['logTail'] as List?) ?? const []) '$l'],
    );
  }
}

/// GitHub caps bodies at 65536 characters.
String _cap(String s) => s.length <= 60000 ? s : '${s.substring(0, 60000)}\n\n…(truncated)';

/// Builds a scrubbed [CrashReport]: tokens, e-mail addresses and [home] are
/// removed from the message, the stack and the log lines.
CrashReport buildCrashReport(
  Object error,
  StackTrace? stack, {
  required String version,
  required String channel,
  required DateTime at,
  String? screen,
  List<String> logTail = const [],
  String? home,
  String? os,
  String? dart,
}) {
  final h = home ?? Platform.environment['HOME'];
  String s(String v) => scrubText(v, home: h);
  final type = error.runtimeType.toString();
  final frames = (stack?.toString() ?? '').split('\n').where((l) => l.trim().isNotEmpty).toList();
  final trace = s(frames.take(80).join('\n'));
  return CrashReport(
    fingerprint: crashFingerprint(type, frames),
    type: type,
    message: s('$error'),
    stack: trace,
    version: version,
    channel: channel,
    os: os ?? Platform.operatingSystemVersion,
    dart: dart ?? Platform.version.split(' ').first,
    at: at,
    screen: screen,
    logTail: [for (final l in logTail) s(l.length > 400 ? '${l.substring(0, 400)}…' : l)],
  );
}

/// The error type plus the first few frames in WorkPulse's own code (or the
/// first frames at all), without line numbers, so small edits elsewhere in a
/// file keep the same fingerprint.
String crashFingerprint(String type, List<String> frames) {
  String norm(String f) =>
      f.replaceFirst(RegExp(r'^#\d+\s+'), '').replaceAll(RegExp(r':\d+(:\d+)?\)'), ')').trim();
  final ours = frames.where((f) => f.contains('package:workpulse')).toList();
  final key = [type, ...(ours.isNotEmpty ? ours : frames).take(4).map(norm)].join('|');
  // FNV-1a, 64 bit.
  var h = 0xcbf29ce484222325;
  for (final b in utf8.encode(key)) {
    h ^= b;
    h *= 0x100000001b3;
  }
  String hex(int v) => v.toRadixString(16).padLeft(8, '0');
  return '${hex(h >>> 32)}${hex(h & 0xffffffff)}';
}

/// Where crash reports go.
abstract interface class CrashFiler {
  /// Files [report] (a new issue, or a comment on the issue with the same
  /// fingerprint) and returns the issue URL.
  Future<AppResult<String>> file(CrashReport report);
}

/// Files crashes as GitHub issues labelled `crash` in [owner]/[repo] and adds
/// new ones to project [projectNumber] in its Backlog column. Repeats of a
/// known crash become comments on its issue, open or closed. A closed issue is
/// reopened only when the crashing version was published after it was closed
/// (the fix did not hold); older builds just lack the fix.
class GitHubCrashFiler implements CrashFiler {
  GitHubCrashFiler(this._api, {required this.owner, required this.repo, this.projectNumber = 10});

  final GitHubClient _api;
  final String owner;
  final String repo;
  final int projectNumber;
  static const label = 'crash';

  @override
  Future<AppResult<String>> file(CrashReport report) async {
    final target = await _api.graphql(
      _targetQuery,
      variables: {'owner': owner, 'name': repo, 'tag': 'v${report.version}'},
    );
    if (target case Err(:final error)) return Err(error);
    final repository = (target as Ok<Map<String, Object?>, AppFailure>).value.obj('repository');
    final repoId = repository?.str('id');
    if (repository == null || repoId == null) return Err(NotFoundFailure('$owner/$repo not found'));

    final marker = CrashReport.marker(report.fingerprint);
    bool same(Map<String, Object?> i) => (i.str('body') ?? '').contains(marker);
    final existing = (repository.obj('issues')?.list('nodes') ?? const []).where(same).firstOrNull;
    if (existing != null) return _comment(existing, report.commentBody());

    final closed = (repository.obj('closed')?.list('nodes') ?? const []).where(same).firstOrNull;
    if (closed != null) {
      final closedAt = DateTime.tryParse(closed.str('closedAt') ?? '');
      final published = DateTime.tryParse(repository.obj('release')?.str('publishedAt') ?? '');
      if (closedAt != null && published != null && published.isAfter(closedAt)) {
        final r = await _api.graphql(_reopenMutation, variables: {'issue': closed.str('id')});
        if (r case Err(:final error)) return Err(error);
        return _comment(
          closed,
          report.commentBody(note: 'Reopened: ${report.version} came out after this was closed.'),
        );
      }
      return _comment(
        closed,
        report.commentBody(note: '${report.version} predates the fix for this issue, so it stays closed.'),
      );
    }

    final labelId = repository.obj('label')?.str('id') ?? await _createLabel();
    final created = await _api.graphql(
      _issueMutation,
      variables: {
        'repo': repoId,
        'title': report.title,
        'body': report.issueBody(),
        'labels': [?labelId],
      },
    );
    if (created case Err(:final error)) return Err(error);
    final issue = (created as Ok<Map<String, Object?>, AppFailure>).value.obj('createIssue')?.obj('issue');
    final issueId = issue?.str('id');
    if (issueId != null) await _addToBacklog(issueId);
    return Ok(issue?.str('url') ?? '');
  }

  Future<AppResult<String>> _comment(Map<String, Object?> issue, String body) async {
    final r = await _api.graphql(_commentMutation, variables: {'subject': issue.str('id'), 'body': body});
    if (r case Err(:final error)) return Err(error);
    return Ok(issue.str('url') ?? '');
  }

  Future<String?> _createLabel() async {
    final r = await _api.post('/repos/$owner/$repo/labels', {
      'name': label,
      'color': 'b60205',
      'description': 'Filed automatically by WorkPulse crash reports',
    });
    if (r case Ok(:final value) when value is Map && value['node_id'] is String) {
      return value['node_id'] as String;
    }
    // Someone else created it meanwhile: look it up.
    final again = await _api.graphql(_labelQuery, variables: {'owner': owner, 'name': repo});
    if (again case Ok(:final value)) return value.obj('repository')?.obj('label')?.str('id');
    _log.warning('could not create the $label label');
    return null;
  }

  /// Best effort: the issue is filed even when the project is out of reach.
  Future<void> _addToBacklog(String issueId) async {
    final r = await _api.graphql(_projectQuery, variables: {'owner': owner, 'number': projectNumber});
    final project = switch (r) {
      Ok(:final value) => value.obj('repositoryOwner')?.obj('projectV2'),
      Err(:final error) => (() {
        _log.warning('crash project $projectNumber: ${error.message}');
        return null;
      })(),
    };
    final projectId = project?.str('id');
    if (project == null || projectId == null) return;
    final added = await _api.graphql(_addItemMutation, variables: {'project': projectId, 'content': issueId});
    final itemId = switch (added) {
      Ok(:final value) => value.obj('addProjectV2ItemById')?.obj('item')?.str('id'),
      Err() => null,
    };
    final field = project.obj('field');
    final backlog = field
        ?.list('options')
        .where((o) => (o.str('name') ?? '').toLowerCase().contains('backlog'))
        .firstOrNull
        ?.str('id');
    if (itemId == null || field?.str('id') == null || backlog == null) return;
    final set = await _api.graphql(
      _statusMutation,
      variables: {'project': projectId, 'item': itemId, 'field': field!.str('id'), 'option': backlog},
    );
    if (set case Err(:final error)) _log.warning('crash issue status: ${error.message}');
  }

  static const _targetQuery = r'''
query CrashTarget($owner: String!, $name: String!, $tag: String!) {
  repository(owner: $owner, name: $name) {
    id
    label(name: "crash") { id }
    issues(labels: ["crash"], states: OPEN, first: 100, orderBy: {field: UPDATED_AT, direction: DESC}) {
      nodes { id url body }
    }
    closed: issues(labels: ["crash"], states: CLOSED, first: 100, orderBy: {field: UPDATED_AT, direction: DESC}) {
      nodes { id url body closedAt }
    }
    release(tagName: $tag) { publishedAt }
  }
}''';

  static const _labelQuery = r'''
query CrashLabel($owner: String!, $name: String!) {
  repository(owner: $owner, name: $name) { label(name: "crash") { id } }
}''';

  static const _projectQuery = r'''
query CrashProject($owner: String!, $number: Int!) {
  repositoryOwner(login: $owner) {
    ... on ProjectV2Owner {
      projectV2(number: $number) {
        id
        field(name: "Status") { ... on ProjectV2SingleSelectField { id options { id name } } }
      }
    }
  }
}''';

  static const _issueMutation = r'''
mutation CrashIssue($repo: ID!, $title: String!, $body: String!, $labels: [ID!]) {
  createIssue(input: {repositoryId: $repo, title: $title, body: $body, labelIds: $labels}) { issue { id url } }
}''';

  static const _commentMutation = r'''
mutation CrashComment($subject: ID!, $body: String!) {
  addComment(input: {subjectId: $subject, body: $body}) { subject { id } }
}''';

  static const _reopenMutation = r'''
mutation CrashReopen($issue: ID!) {
  reopenIssue(input: {issueId: $issue}) { issue { id } }
}''';

  static const _addItemMutation = r'''
mutation CrashToProject($project: ID!, $content: ID!) {
  addProjectV2ItemById(input: {projectId: $project, contentId: $content}) { item { id } }
}''';

  static const _statusMutation = r'''
mutation CrashStatus($project: ID!, $item: ID!, $field: ID!, $option: String!) {
  updateProjectV2ItemFieldValue(
    input: {projectId: $project, itemId: $item, fieldId: $field, value: {singleSelectOptionId: $option}}
  ) { projectV2Item { id } }
}''';
}

/// Opt-in crash reporting. Off until the user turns on Settings → Updates →
/// Send crash reports. Each uncaught error is scrubbed and written to
/// [directory] at once (the app may be about to die), then filed through
/// [filer]; whatever could not be filed goes on the next launch.
class CrashReporter {
  CrashReporter({
    required this.release,
    this.channel = 'dev',
    Directory? directory,
    Directory? logDirectory,
    DateTime Function()? clock,
    this.maxPerSession = 10,
    this.maxPending = 20,
  }) : directory = directory ?? defaultCrashDirectory(logDirectory),
       logDirectory = logDirectory ?? defaultLogDirectory(),
       _clock = clock ?? DateTime.now;

  final String release;
  final String channel;
  final Directory directory;
  final Directory logDirectory;
  final DateTime Function() _clock;
  final int maxPerSession;
  final int maxPending;

  /// Set once GitHub is reachable (signed in, not demo mode).
  CrashFiler? filer;

  /// The current route, for the report.
  String? Function()? screen;

  bool _on = false;
  final _seen = <String>{};
  Future<void>? _flushing;

  bool get enabled => _on;

  Future<void> setEnabled(bool on) async {
    if (on == _on) return;
    _on = on;
    _log.info('Crash reports ${on ? 'on' : 'off'}');
    if (on) await flush();
  }

  /// Records an uncaught error when the user opted in (a no-op otherwise),
  /// then tries to file it.
  void capture(Object error, StackTrace? stack) {
    if (!_on || _seen.length >= maxPerSession) return;
    try {
      String? route;
      try {
        route = screen?.call();
      } on Object {
        route = null;
      }
      final report = buildCrashReport(
        error,
        stack,
        version: release,
        channel: channel,
        at: _clock(),
        screen: route,
        logTail: _logTail(),
      );
      if (!_seen.add(report.fingerprint)) return; // once per session per crash
      directory.createSync(recursive: true);
      final name = '${report.at.toUtc().microsecondsSinceEpoch}-${report.fingerprint}.json';
      File(p.join(directory.path, name)).writeAsStringSync(jsonEncode(report.toJson()), flush: true);
      _prune();
    } on Object catch (e) {
      _log.warning('could not record crash: $e'); // reporting must never crash the app
      return;
    }
    unawaited(flush());
  }

  /// Files every pending report, oldest first. Stops at the first network
  /// or sign-in failure and keeps the rest for later.
  Future<void> flush() => _flushing ??= _flush().whenComplete(() => _flushing = null);

  Future<void> _flush() async {
    final f = filer;
    if (!_on || f == null) return;
    for (final file in _pending()) {
      final report = _read(file);
      if (report == null) {
        _delete(file);
        continue;
      }
      final r = await f.file(report);
      switch (r) {
        case Ok(:final value):
          _log.info('crash filed: $value');
          _delete(file);
        case Err(:final error)
            when error is NetworkFailure || error is AuthFailure || error is RateLimitedFailure:
          _log.info('crash report waits: ${error.message}');
          return;
        case Err(:final error):
          _log.warning('crash report rejected, dropped: ${error.message}');
          _delete(file);
      }
    }
  }

  List<File> _pending() {
    if (!directory.existsSync()) return const [];
    return directory.listSync().whereType<File>().where((f) => f.path.endsWith('.json')).toList()
      ..sort((a, b) => a.path.compareTo(b.path));
  }

  void _prune() {
    final files = _pending();
    for (final f in files.take(files.length - maxPending)) {
      _delete(f);
    }
  }

  CrashReport? _read(File f) {
    try {
      return CrashReport.fromJson(jsonDecode(f.readAsStringSync()));
    } on Object {
      return null;
    }
  }

  void _delete(File f) {
    try {
      f.deleteSync();
    } on FileSystemException {
      // already gone
    }
  }

  List<String> _logTail({int lines = 50}) {
    try {
      final f = File(p.join(logDirectory.path, 'workpulse.log'));
      if (!f.existsSync()) return const [];
      final all = f.readAsLinesSync();
      return all.sublist(all.length > lines ? all.length - lines : 0);
    } on Object {
      return const [];
    }
  }
}

/// Beside the logs: `~/.local/share/workpulse/crashes` on Linux.
Directory defaultCrashDirectory([Directory? logs]) =>
    Directory(p.join((logs ?? defaultLogDirectory()).parent.path, 'crashes'));

/// [maskSecrets], then e-mail addresses and `$HOME` → `~`.
String scrubText(String input, {String? home}) {
  var out = maskSecrets(input).replaceAll(_email, '<email>');
  if (home != null && home.length > 1) out = out.replaceAll(home, '~');
  return out;
}

final _email = RegExp(r'[\w.+-]+@[\w-]+(\.[\w-]+)+');
