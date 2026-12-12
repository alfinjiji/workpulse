import 'package:meta/meta.dart';

import '../logging/secret_mask.dart';
import '../models/agents.dart';

// Builds the prompt for one step (#92). The prefix (role prompt + project
// rules) is the same for every task of a role, so Claude Code's prompt cache
// hits; everything task-specific goes in the suffix, which is kept within a
// token limit: lessons are dropped first, then the handoff is cut.

/// Rough token count: 4 characters per token.
int estimateTokens(String text) => (text.length / 4).ceil();

/// Default limit for the task-specific part of a prompt.
const kMaxSuffixTokens = 2400;

@immutable
class ContextPack {
  const ContextPack({required this.prefix, required this.suffix});

  /// Stable: role prompt and project rules.
  final String prefix;

  /// Task-specific: step, handoff, failures, feedback, lessons.
  final String suffix;

  int get tokens => estimateTokens(prefix) + estimateTokens(suffix);
}

/// The stable prefix for [role] in a project with [projectRules] (e.g. the
/// repo's CLAUDE.md summary). Byte-identical for equal inputs.
String buildPrefix(AgentRole role, {String projectRules = ''}) {
  final rules = projectRules.trim();
  return [
    role.prompt.trim(),
    if (rules.isNotEmpty) '## Project rules\n$rules',
    '## Output\nEnd with a handoff of at most $kMaxHandoffTokens tokens for the next step.',
  ].join('\n\n');
}

/// Builds the prompt for [run]'s current step.
ContextPack buildContextPack({
  required AgentRole role,
  required AgentRun run,
  String projectRules = '',
  String? handoff,
  List<Lesson> lessons = const [],
  int maxSuffixTokens = kMaxSuffixTokens,
  Iterable<String> secretValues = const [],
}) {
  String clean(String s) => maskValues(maskSecrets(s), secretValues);

  final head = StringBuffer()
    ..writeln('# Task: ${clean(run.title)}${run.issueNumber == null ? '' : ' (#${run.issueNumber})'}')
    ..writeln('Step: ${run.step.name}');
  final failures = run.failures.isEmpty ? '' : '## Failing checks\n${clean(run.failures.join('\n'))}';
  final feedback = run.feedback == null ? '' : '## Feedback\n${clean(run.feedback!)}';
  var body = handoff == null || handoff.trim().isEmpty ? '' : '## Handoff\n${clean(handoff.trim())}';
  final kept = [...lessons];

  String assemble() => [
    head.toString().trimRight(),
    body,
    failures,
    feedback,
    if (kept.isNotEmpty) '## Lessons (follow these)\n${kept.map((l) => '- ${l.rule}').join('\n')}',
  ].where((s) => s.isNotEmpty).join('\n\n');

  var suffix = assemble();
  while (estimateTokens(suffix) > maxSuffixTokens && kept.isNotEmpty) {
    kept.removeLast();
    suffix = assemble();
  }
  if (estimateTokens(suffix) > maxSuffixTokens && body.isNotEmpty) {
    final over = (estimateTokens(suffix) - maxSuffixTokens) * 4 + 16;
    final keep = body.length - over;
    body = keep <= 12 ? '' : '${body.substring(0, keep)}\n[…cut]';
    suffix = assemble();
  }
  if (estimateTokens(suffix) > maxSuffixTokens) {
    suffix = '${suffix.substring(0, maxSuffixTokens * 4 - 8)}\n[…cut]';
  }
  return ContextPack(
    prefix: buildPrefix(role, projectRules: projectRules),
    suffix: suffix,
  );
}
