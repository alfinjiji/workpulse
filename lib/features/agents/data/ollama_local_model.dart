import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:workpulse_core/workpulse_core.dart';

import 'resource_governor.dart';

/// Ollama's default address.
final kOllamaBase = Uri.parse('http://localhost:11434');

/// The optional small local model over Ollama's HTTP API. Small context,
/// 4 threads and a 60 s keep-alive keep it light on an 8 GB laptop; each
/// call takes the governor's heavy slot so it never overlaps the checks.
class OllamaLocalModel implements LocalModel {
  OllamaLocalModel({
    required String Function() model,
    http.Client? client,
    Uri? base,
    ResourceGovernor? governor,
    this.timeout = const Duration(seconds: 90),
  }) : _model = model,
       _client = client ?? http.Client(),
       _base = base ?? kOllamaBase,
       _governor = governor;

  final String Function() _model;
  final http.Client _client;
  final Uri _base;
  final ResourceGovernor? _governor;
  final Duration timeout;

  /// The models Ollama has pulled; null when it isn't running.
  Future<List<String>?> models() async {
    try {
      final r = await _client.get(_base.resolve('/api/tags')).timeout(const Duration(seconds: 2));
      if (r.statusCode != 200) return null;
      final j = jsonDecode(r.body);
      final list = j is Map ? j['models'] : null;
      return [
        if (list is List)
          for (final m in list)
            if (m is Map && m['name'] is String) m['name'] as String,
      ];
    } on Object {
      return null;
    }
  }

  /// Ollama is running and has the chosen model.
  @override
  Future<bool> available() async {
    final have = await models();
    if (have == null) return false;
    final want = _model();
    return have.any((m) => m == want || m == '$want:latest' || m.split(':').first == want);
  }

  @override
  Future<AppResult<Map<String, Object?>>> json(LocalPrompt prompt) async {
    Future<AppResult<Map<String, Object?>>> call() async {
      try {
        final r = await _client
            .post(
              _base.resolve('/api/chat'),
              headers: {'content-type': 'application/json'},
              body: jsonEncode({
                'model': _model(),
                'stream': false,
                'format': 'json',
                'keep_alive': '60s',
                'options': {'num_ctx': 2048, 'num_thread': 4, 'num_predict': prompt.maxOutputTokens},
                'messages': [
                  {'role': 'system', 'content': maskSecrets(prompt.system)},
                  {'role': 'user', 'content': maskSecrets(prompt.user)},
                ],
              }),
            )
            .timeout(timeout);
        if (r.statusCode != 200) return Err(UnknownFailure('Ollama answered ${r.statusCode}'));
        final body = jsonDecode(r.body);
        final content = body is Map && body['message'] is Map ? (body['message'] as Map)['content'] : null;
        return parseJsonReply(content is String ? content : '');
      } on TimeoutException {
        return const Err(UnknownFailure("The local model didn't answer in time"));
      } on Object catch (e) {
        return Err(NetworkFailure('Ollama: $e'));
      }
    }

    return _governor == null ? call() : _governor.heavy(call);
  }
}

/// The JSON object in a model's reply: the whole text, or the first `{…}`
/// block (models sometimes wrap it in prose or a code fence).
AppResult<Map<String, Object?>> parseJsonReply(String text) {
  Map<String, Object?>? tryDecode(String s) {
    try {
      final v = jsonDecode(s);
      return v is Map<String, Object?> ? v : null;
    } on FormatException {
      return null;
    }
  }

  final whole = tryDecode(text.trim());
  if (whole != null) return Ok(whole);
  final start = text.indexOf('{');
  final end = text.lastIndexOf('}');
  if (start >= 0 && end > start) {
    final inner = tryDecode(text.substring(start, end + 1));
    if (inner != null) return Ok(inner);
  }
  return const Err(UnknownFailure('The model did not reply with JSON'));
}

/// [LocalModel] that uses Ollama when it is there and otherwise sends the
/// same request to Haiku through Claude Code, text only and one turn.
/// [available] reports Ollama alone, which is what Settings shows.
class FallbackLocalModel implements LocalModel {
  FallbackLocalModel({required this.local, required AgentRuntime runtime, DateTime Function()? clock})
    : _runtime = runtime,
      _clock = clock ?? DateTime.now;

  final LocalModel local;
  final AgentRuntime _runtime;
  final DateTime Function() _clock;
  var _n = 0;

  @override
  Future<bool> available() => local.available();

  @override
  Future<AppResult<Map<String, Object?>>> json(LocalPrompt prompt) async {
    if (await local.available()) {
      final r = await local.json(prompt);
      if (r is Ok) return r;
    }
    return viaHaiku(prompt);
  }

  Future<AppResult<Map<String, Object?>>> viaHaiku(LocalPrompt prompt) async {
    final inv = AgentInvocation(
      runId: 'local-${_clock().microsecondsSinceEpoch}-${_n++}',
      step: WorkflowStep.triage,
      roleId: 'local',
      model: ModelTier.haiku,
      systemPrefix: '${prompt.system}\nReply with one JSON object and nothing else.',
      prompt: prompt.user,
      allowedTools: const [],
      maxTurns: 1,
    );
    await for (final e in _runtime.run(inv)) {
      switch (e) {
        case RunResult(isError: false, :final text):
          return parseJsonReply(text);
        case RunResult(:final text):
          return Err(UnknownFailure(text.isEmpty ? 'Haiku failed' : text));
        case RunError(:final message):
          return Err(UnknownFailure(message));
        default:
      }
    }
    return const Err(UnknownFailure('Haiku gave no answer'));
  }
}
