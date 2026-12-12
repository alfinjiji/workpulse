import 'package:workpulse_core/workpulse_core.dart';

/// Turns a mistake into a lesson: the local model (or Haiku, through the
/// fallback) distils the evidence into one rule of at most 40 words plus a
/// few tags; a rule that matches an existing one counts as a hit on it, so
/// repeats across projects promote it (see `LessonStore.upsert`).
class LessonCapture {
  LessonCapture({required LocalModel model, required LessonStore lessons, DateTime Function()? clock})
    : _model = model,
      _lessons = lessons,
      _clock = clock ?? DateTime.now;

  final LocalModel _model;
  final LessonStore _lessons;
  final DateTime Function() _clock;

  /// Word overlap above which a new rule is the same as an existing one.
  static const sameRule = 0.6;

  static const _system =
      'You keep a list of short rules for software agents. From the mistake below, write ONE rule '
      'that would have prevented it, in at most 40 words, imperative and specific to code. '
      'Reply as JSON: {"rule": "...", "tags": ["2 to 4 lower-case keywords"]}. '
      'If there is nothing to learn, reply {"rule": ""}.';

  Future<Lesson?> capture({
    required LessonSource source,
    required String evidence,
    required String projectId,
    String? roleId,
    String label = '',
  }) async {
    final text = maskSecrets(evidence.trim());
    if (text.isEmpty) return null;
    final reply = await _model.json(
      LocalPrompt(
        system: _system,
        user: 'Mistake (${source.name}):\n${text.length > 2400 ? text.substring(0, 2400) : text}',
        maxOutputTokens: 160,
      ),
    );
    final Map<String, Object?> json;
    switch (reply) {
      case Ok(:final value):
        json = value;
      case Err():
        return null;
    }
    var rule = json['rule'] is String ? clampRule((json['rule']! as String).trim()) : '';
    if (rule.isEmpty) return null;
    final tags = [
      for (final t in (json['tags'] as List?) ?? const [])
        if (t is String && t.trim().isNotEmpty) t.trim().toLowerCase(),
    ].take(4).toList();

    // A rule that says the same as an existing one is a hit on that one.
    final similar = await _lessons.relevant(
      LessonQuery(projectId: projectId, roleId: roleId ?? '', terms: [rule, ...tags]),
      limit: 3,
      maxTokens: 1000,
    );
    for (final l in similar) {
      if (l.roleId == roleId && overlap(l.rule, rule) >= sameRule) {
        rule = l.rule;
        break;
      }
    }
    final saved = await _lessons.upsert(
      Lesson(
        id: '',
        projectId: projectId,
        roleId: roleId,
        tags: tags,
        rule: rule,
        source: source,
        evidence: label.isEmpty ? source.name : label,
        createdAt: _clock(),
      ),
    );
    return saved.valueOrNull;
  }

  /// Share of the smaller rule's words found in the other (0–1).
  static double overlap(String a, String b) {
    final wa = lessonTerms(a);
    final wb = lessonTerms(b);
    if (wa.isEmpty || wb.isEmpty) return 0;
    final small = wa.length <= wb.length ? wa : wb;
    final big = identical(small, wa) ? wb : wa;
    return small.where(big.contains).length / small.length;
  }
}
