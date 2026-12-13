import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:workpulse_core/workpulse_core.dart';

import 'resource_governor.dart';

/// Starts a process; [Process.start] outside tests.
typedef ProcessStarter = Future<Process> Function(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
  Map<String, String>? environment,
  bool includeParentEnvironment,
});

/// Runs a short command to completion; [Process.run] outside tests.
typedef ProcessRunner = Future<ProcessResult> Function(String executable, List<String> arguments);

/// Environment variables an agent never gets: GitHub tokens (the app pushes,
/// not the agent) and the SSH agent (no server access).
const kAgentEnvDenylist = {
  'GH_TOKEN',
  'GITHUB_TOKEN',
  'GH_ENTERPRISE_TOKEN',
  'SSH_AUTH_SOCK',
  'SSH_AGENT_PID',
};

/// Tools denied to a text-only call.
const kEditTools = ['Edit', 'Write', 'MultiEdit', 'NotebookEdit'];

/// Denied to roles that only read the repo. Bash can write files too.
const kReadOnlyDenied = [...kEditTools, 'Bash'];

/// Denied to a text-only call.
const kTextOnlyDenied = [
  'Bash',
  'Edit',
  'Write',
  'MultiEdit',
  'NotebookEdit',
  'WebFetch',
  'WebSearch',
  'Task',
];

/// Which optional flags the installed `claude` accepts, read from `--help`.
/// Flags missing from a CLI version are left out rather than failing the run.
class CliFeatures {
  const CliFeatures({
    this.maxTurns = false,
    this.appendSystemPrompt = true,
    this.permissionMode = true,
    this.allowedTools = true,
    this.dontAsk = true,
  });

  /// What a CLI new enough for `stream-json` is assumed to support.
  static const assumed = CliFeatures();

  factory CliFeatures.fromHelp(String help) => CliFeatures(
    maxTurns: help.contains('--max-turns'),
    appendSystemPrompt: help.contains('--append-system-prompt'),
    permissionMode: help.contains('--permission-mode'),
    allowedTools: help.contains('--allowedTools') || help.contains('--allowed-tools'),
    dontAsk: help.contains('dontAsk'),
  );

  final bool maxTurns;
  final bool appendSystemPrompt;
  final bool permissionMode;
  final bool allowedTools;
  final bool dontAsk;
}

/// The `claude` arguments for one step. The system prefix (role prompt +
/// project rules) goes in `--append-system-prompt` so it stays identical
/// across a role's tasks and caches; the task part is the prompt. Both are
/// masked for secrets. There is never a blanket `Bash` tool: only what the
/// role allows.
List<String> claudeArgs(AgentInvocation inv, CliFeatures features) {
  // An allow list only pre-approves tools. A role that may not edit is also
  // denied the tools that change files, whatever the user's own settings say.
  final canEdit = inv.allowedTools.any(kEditTools.contains);
  return [
    '-p',
    maskSecrets(inv.prompt),
    '--output-format',
    'stream-json',
    '--verbose',
    if (inv.model.cliName case final m?) ...['--model', m],
    if (features.maxTurns) ...['--max-turns', '${inv.maxTurns}'],
    if (features.appendSystemPrompt && inv.systemPrefix.isNotEmpty) ...[
      '--append-system-prompt',
      maskSecrets(inv.systemPrefix),
    ],
    if (features.allowedTools && inv.allowedTools.isNotEmpty) ...[
      '--allowedTools',
      inv.allowedTools.where((t) => t != 'Bash').join(','),
    ],
    // No tools listed: a text-only call (the local-model fallback). Deny the
    // ones that act, since an empty allow list means the defaults.
    if (inv.allowedTools.isEmpty) ...[
      '--disallowedTools',
      kTextOnlyDenied.join(','),
    ] else if (!canEdit) ...[
      '--disallowedTools',
      kReadOnlyDenied.join(','),
    ],
    // `dontAsk` refuses whatever the allow list does not name.
    if (features.permissionMode && (canEdit || features.dontAsk)) ...[
      '--permission-mode',
      canEdit ? 'acceptEdits' : 'dontAsk',
    ],
    if (inv.resumeSessionId case final s?) ...['--resume', s],
  ];
}

/// Turns `claude --output-format stream-json` lines into [RunEvent]s.
///
/// Assistant text and tool use stream as [RunText] / [RunToolUse], with a
/// running [RunUsage] after each assistant message. The `result` line ends
/// the run: a [RunResult], or a [RunError] when the API refused for rate
/// limits. Everything else (`stream_event` deltas, `system` status lines,
/// summaries after the result) is ignored, so newer CLI versions that add
/// line types keep working.
class StreamJsonParser {
  String? sessionId;
  var usage = TokenUsage.zero;
  var rateLimited = false;

  /// True once the `result` line was seen; later lines are ignored.
  var finished = false;
  var _sawJson = false;

  List<RunEvent> add(String line) {
    if (finished || line.trim().isEmpty) return const [];
    final Object? decoded;
    try {
      decoded = jsonDecode(line);
    } on FormatException {
      return const [];
    }
    if (decoded is! Map<String, Object?>) return const [];
    _sawJson = true;
    if (decoded['session_id'] case final String s) sessionId = s;
    return switch (decoded['type']) {
      'assistant' => _assistant(decoded),
      'rate_limit_event' => _rateLimit(decoded),
      'result' => _result(decoded),
      _ => const [],
    };
  }

  List<RunEvent> _assistant(Map<String, Object?> d) {
    final message = d['message'];
    if (message is! Map<String, Object?>) return const [];
    final out = <RunEvent>[];
    for (final c in (message['content'] as List?) ?? const []) {
      if (c is! Map<String, Object?>) continue;
      switch (c['type']) {
        case 'text' when c['text'] is String && (c['text']! as String).trim().isNotEmpty:
          out.add(RunText(c['text']! as String));
        case 'tool_use' when c['name'] is String:
          out.add(RunToolUse(c['name']! as String, summary: toolSummary(c['input'])));
      }
    }
    if (message['usage'] case final Map<String, Object?> u) {
      usage = usage + parseUsage(u);
      out.add(RunUsage(usage));
    }
    return out;
  }

  List<RunEvent> _rateLimit(Map<String, Object?> d) {
    final info = d['rate_limit_info'];
    if (info is Map && info['status'] == 'rejected') rateLimited = true;
    return const [];
  }

  List<RunEvent> _result(Map<String, Object?> d) {
    finished = true;
    final isError = d['is_error'] == true;
    final text = d['result'] is String ? d['result']! as String : '';
    final total = d['usage'] is Map<String, Object?>
        ? parseUsage(d['usage']! as Map<String, Object?>, costUsd: d['total_cost_usd'])
        : usage;
    if (isError && (rateLimited || d['api_error_status'] == 429 || _rateLimitText.hasMatch(text))) {
      return [RunError(text.isEmpty ? 'Claude is rate limited' : text, rateLimited: true)];
    }
    final subtype = d['subtype'];
    return [
      RunResult(
        text: text.isNotEmpty
            ? text
            : subtype == 'error_max_turns'
            ? 'Stopped: hit the turn limit'
            : subtype is String && subtype != 'success'
            ? 'Stopped: $subtype'
            : '',
        sessionId: sessionId ?? '',
        usage: total,
        isError: isError,
      ),
    ];
  }

  /// What to report when the process exits; null after a `result` line.
  RunError? end(int exitCode, String stderr) {
    if (finished) return null;
    final last = stderr.trim().split('\n').where((l) => l.trim().isNotEmpty).lastOrNull;
    final why = last ?? (_sawJson ? 'it stopped before finishing' : 'no output');
    return RunError(
      'Claude Code exited with code $exitCode: ${maskSecrets(why)}',
      rateLimited: rateLimited || _rateLimitText.hasMatch(stderr),
    );
  }

  static final _rateLimitText = RegExp(r'rate.?limit|\b429\b|usage limit', caseSensitive: false);
}

/// Token counts from a stream-json `usage` object.
TokenUsage parseUsage(Map<String, Object?> u, {Object? costUsd}) {
  int n(String k) => u[k] is num ? (u[k]! as num).toInt() : 0;
  return TokenUsage(
    input: n('input_tokens'),
    output: n('output_tokens'),
    cacheRead: n('cache_read_input_tokens'),
    cacheWrite: n('cache_creation_input_tokens'),
    costUsd: costUsd is num ? costUsd.toDouble() : 0,
  );
}

/// One short line for a tool call: the file, pattern or command it used.
String toolSummary(Object? input) {
  if (input is! Map) return '';
  for (final k in ['description', 'file_path', 'path', 'pattern', 'command', 'url', 'query']) {
    final v = input[k];
    if (v is! String || v.isEmpty) continue;
    final s = k.endsWith('path') ? p.basename(v) : v.replaceAll(RegExp(r'\s+'), ' ');
    return maskSecrets(s.length > 80 ? '${s.substring(0, 79)}…' : s);
  }
  return '';
}

/// [AgentRuntime] over the user's installed, signed-in Claude Code CLI, run
/// headless (`claude -p --output-format stream-json`) in the task's worktree,
/// at low CPU and IO priority. No API key is stored in WorkPulse.
class ClaudeCliRuntime implements AgentRuntime {
  ClaudeCliRuntime({
    ProcessStarter? start,
    ProcessRunner? run,
    Map<String, String>? environment,
    CommandWrapper? wrap,
    String? scratchDir,
    this.executable = 'claude',
    this.detectTimeout = const Duration(seconds: 15),
  }) : scratchDir =
           scratchDir ?? p.join(Platform.environment['HOME'] ?? '', '.workpulse', 'agents', 'scratch'),
       _start = start ?? Process.start,
       _run = run ?? ((exe, args) => Process.run(exe, args)),
       _env = environment ?? Platform.environment,
       _wrap = wrap ?? CommandWrapper.none;

  final ProcessStarter _start;
  final ProcessRunner _run;
  final Map<String, String> _env;
  final CommandWrapper _wrap;
  final String executable;
  final Duration detectTimeout;

  /// Where steps without a worktree (requirement chat, the local-model
  /// fallback) run, so they never see the app's own directory.
  final String scratchDir;

  static final _log = Logger('agents.cli');

  CliInfo? _info;
  var _features = CliFeatures.assumed;
  final _running = <String, Process>{};

  /// The flags [run] uses, known after [detect].
  CliFeatures get features => _features;

  /// The parent environment without [kAgentEnvDenylist].
  Map<String, String> get agentEnvironment => {
    for (final e in _env.entries)
      if (!kAgentEnvDenylist.contains(e.key)) e.key: e.value,
  };

  @override
  Future<AppResult<CliInfo>> detect() async {
    final path = findOnPath(executable, _env);
    if (path == null) {
      return const Err(
        NotFoundFailure('Claude Code is not installed: install it, then run `claude` once to sign in'),
      );
    }
    try {
      final version = await _run(path, ['--version']).timeout(detectTimeout);
      if (version.exitCode != 0) return Err(UnknownFailure('`claude --version` failed: ${version.stderr}'));
      final help = await _run(path, ['--help']).timeout(detectTimeout);
      _features = help.exitCode == 0 ? CliFeatures.fromHelp('${help.stdout}') : CliFeatures.assumed;
      final info = CliInfo(
        path: path,
        version: '${version.stdout}'.trim().split('\n').first,
        signedIn: await _signedIn(path),
      );
      _info = info;
      return Ok(info);
    } on TimeoutException {
      return const Err(UnknownFailure("Claude Code didn't answer in time"));
    } on ProcessException catch (e) {
      return Err(UnknownFailure("Couldn't run Claude Code: ${e.message}"));
    }
  }

  /// `claude auth status` prints JSON with `loggedIn`; older versions have no
  /// such command, so a failure there counts as signed in (the run will say).
  Future<bool> _signedIn(String path) async {
    try {
      final r = await _run(path, ['auth', 'status']).timeout(detectTimeout);
      if (r.exitCode != 0) return true;
      final j = jsonDecode('${r.stdout}');
      return j is! Map || j['loggedIn'] != false;
    } on Object {
      return true;
    }
  }

  @override
  Stream<RunEvent> run(AgentInvocation invocation) {
    late final StreamController<RunEvent> out;
    Process? proc;
    out = StreamController<RunEvent>(
      onListen: () => unawaited(_go(invocation, out, (p) => proc = p)),
      // The listener stopped early (not the done event after a result): stop
      // the CLI. After a result it is left to save its session and exit.
      onCancel: () {
        if (proc case final p? when !out.isClosed) {
          _running.remove(invocation.runId);
          _kill(p);
        }
      },
    );
    return out.stream;
  }

  Future<void> _go(
    AgentInvocation inv,
    StreamController<RunEvent> out,
    void Function(Process) started,
  ) async {
    void emit(RunEvent e) {
      if (!out.isClosed) out.add(e);
    }

    if (_running.containsKey(inv.runId)) {
      emit(RunError('Run ${inv.runId} is already running'));
      return out.close();
    }
    final path = _info?.path ?? findOnPath(executable, _env);
    if (path == null) {
      emit(const RunError('Claude Code is not installed'));
      return out.close();
    }
    final (exe, args) = _wrap.wrap(path, claudeArgs(inv, _features));
    final Process proc;
    try {
      proc = await _start(
        exe,
        args,
        workingDirectory: inv.workingDirectory ?? (await Directory(scratchDir).create(recursive: true)).path,
        environment: agentEnvironment,
        includeParentEnvironment: false,
      );
    } on ProcessException catch (e) {
      emit(RunError("Couldn't start Claude Code: ${e.message}"));
      return out.close();
    } on FileSystemException catch (e) {
      emit(RunError("Couldn't create $scratchDir: ${e.message}"));
      return out.close();
    }
    _running[inv.runId] = proc;
    started(proc);
    _log.info('run ${inv.runId} (${inv.step.name}, ${inv.model.name}) pid ${proc.pid}');

    final parser = StreamJsonParser();
    final stderr = StringBuffer();
    final errDone = proc.stderr.transform(utf8.decoder).forEach((s) {
      if (stderr.length < 8000) stderr.write(s);
    });
    try {
      await for (final line in proc.stdout.transform(utf8.decoder).transform(const LineSplitter())) {
        for (final e in parser.add(line)) {
          emit(e);
        }
        if (parser.finished) {
          await out.close();
          // The CLI may print summaries after the result; let it exit on its own.
        }
      }
    } on Object catch (e) {
      emit(RunError('Lost Claude Code output: $e'));
    }
    final code = await proc.exitCode;
    await errDone.catchError((Object _) {});
    _running.remove(inv.runId);
    if (parser.end(code, stderr.toString()) case final err?) emit(err);
    if (!out.isClosed) await out.close();
  }

  @override
  Future<void> cancel(String runId) async {
    if (_running.remove(runId) case final p?) _kill(p);
  }

  /// Kills the process group when the command was started in its own session
  /// (`setsid`), so tools the CLI started die with it.
  void _kill(Process p) {
    if (_wrap.ownSession) {
      unawaited(
        _run('kill', ['-TERM', '--', '-${p.pid}']).then((r) {
          if (r.exitCode != 0) p.kill();
        }, onError: (Object _) => p.kill()),
      );
    } else {
      p.kill();
    }
  }
}
