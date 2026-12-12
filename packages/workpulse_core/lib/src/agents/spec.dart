import 'package:meta/meta.dart';

import '../models/agents.dart';
import 'workflow_engine.dart' show kSpecApprovedLabel;

// The requirement engineer's spec (#93): parsed from its markdown handoff,
// shown in the Requirement chat's spec panel, and turned into the issue.

/// A spec in the requirement engineer's format:
///
/// ```
/// # Title
/// ## Story
/// ## Acceptance criteria   (- bullets)
/// ## Out of scope          (- bullets)
/// ## Open                  (- bullets: questions not answered yet)
/// ## Details               (Size: M / Labels: a, b)
/// ```
@immutable
class SpecDraft {
  const SpecDraft({
    this.title = '',
    this.story = '',
    this.criteria = const [],
    this.outOfScope = const [],
    this.open = const [],
    this.size,
    this.labels = const [],
  });

  final String title;
  final String story;
  final List<String> criteria;
  final List<String> outOfScope;

  /// Questions the user still has to answer.
  final List<String> open;
  final TaskSize? size;
  final List<String> labels;

  /// The parts the spec panel counts: title, story, criteria, out of scope, size, labels.
  static const fieldCount = 6;

  int get filled => [
    title.isNotEmpty,
    story.isNotEmpty,
    criteria.isNotEmpty,
    outOfScope.isNotEmpty,
    size != null,
    labels.isNotEmpty,
  ].where((b) => b).length;

  /// Ready to become an issue: a title, a story and criteria, nothing open.
  bool get isComplete => title.isNotEmpty && story.isNotEmpty && criteria.isNotEmpty && open.isEmpty;

  static SpecDraft parse(String markdown) {
    var title = '';
    String? section;
    final parts = <String, List<String>>{};
    for (final raw in markdown.split('\n')) {
      final line = raw.trimRight();
      if (line.startsWith('## ')) {
        section = line.substring(3).trim().toLowerCase();
        parts.putIfAbsent(section, () => []);
      } else if (line.startsWith('# ')) {
        title = line.substring(2).trim();
        section = null;
      } else if (section != null && line.trim().isNotEmpty) {
        parts[section]!.add(line.trim());
      }
    }
    List<String> bullets(String key) => [
      for (final l in parts[key] ?? const <String>[]) l.replaceFirst(RegExp(r'^[-*]\s+|^\d+\.\s+'), ''),
    ];
    String? detail(String key) {
      for (final l in parts['details'] ?? const <String>[]) {
        final m = RegExp('^$key\\s*:\\s*(.*)\$', caseSensitive: false).firstMatch(l);
        if (m != null) return m.group(1)!.trim();
      }
      return null;
    }

    return SpecDraft(
      title: title,
      story: (parts['story'] ?? const []).join(' '),
      criteria: bullets('acceptance criteria'),
      outOfScope: bullets('out of scope'),
      open: [
        for (final l in bullets('open'))
          if (!_isPlaceholder(l)) l,
      ],
      size: TaskSize.parse(detail('size')),
      labels: [
        for (final l in (detail('labels') ?? '').split(','))
          if (l.trim().isNotEmpty) l.trim(),
      ],
    );
  }

  /// A line under `## Open` that says nothing is open: `none`, `(none)`,
  /// `n/a`, a dash, or the echoed template hint.
  static bool _isPlaceholder(String line) {
    final t = line
        .toLowerCase()
        .replaceAll(RegExp(r'[*_`()\[\]]'), '')
        .replaceAll(RegExp(r'[\s.!]+$'), '')
        .trim();
    return const {
      '',
      '-',
      '–',
      '—',
      'none',
      'n/a',
      'na',
      'nothing',
      'nothing open',
      'nothing is open',
      'no open questions',
      'none open',
      'leave empty when nothing is open',
    }.contains(t);
  }

  /// The issue's body.
  String toIssueBody() => [
    '## Story\n$story',
    '## Acceptance criteria\n${criteria.map((c) => '- [ ] $c').join('\n')}',
    if (outOfScope.isNotEmpty) '## Out of scope\n${outOfScope.map((c) => '- $c').join('\n')}',
    if (size != null) '## Size\n${size!.label}',
    '_Spec written with the requirement engineer in WorkPulse._',
  ].join('\n\n');

  /// The issue's labels: the spec's plus [kSpecApprovedLabel].
  List<String> get issueLabels => {...labels, kSpecApprovedLabel}.toList();
}

/// A numbered question with answer options, from a requirement engineer reply:
///
/// ```
/// 1. Who can export?
///    - Account owner
///    - Any member
/// ```
@immutable
class AgentQuestion {
  const AgentQuestion(this.text, this.options);
  final String text;
  final List<String> options;
}

/// The reply split into its intro text and its numbered questions.
({String intro, List<AgentQuestion> questions}) parseQuestions(String reply) {
  final intro = <String>[];
  final questions = <(String, List<String>)>[];
  for (final raw in reply.split('\n')) {
    final q = RegExp(r'^\s*\d+[.)]\s+(.+)$').firstMatch(raw);
    final o = RegExp(r'^\s+[-*]\s+(.+)$').firstMatch(raw);
    if (q != null) {
      questions.add((q.group(1)!.trim(), []));
    } else if (o != null && questions.isNotEmpty) {
      questions.last.$2.add(o.group(1)!.trim());
    } else if (questions.isEmpty && raw.trim().isNotEmpty) {
      intro.add(raw.trim());
    }
  }
  return (intro: intro.join('\n'), questions: [for (final (t, o) in questions) AgentQuestion(t, o)]);
}

/// Whether a requirement engineer reply holds a spec (it has a Story section).
bool isSpecReply(String reply) => RegExp(r'^## Story', multiLine: true).hasMatch(reply);

/// A reply split into what belongs in the chat (intro and questions) and the
/// spec, which starts at the `# ` title before `## Story`. Questions are read
/// from `chat` only, so numbered criteria are never taken for questions.
({String chat, String? spec}) splitReply(String reply) {
  final lines = reply.split('\n');
  final story = lines.indexWhere((l) => l.startsWith('## Story'));
  if (story < 0) return (chat: reply.trim(), spec: null);
  var start = story;
  for (var i = story - 1; i >= 0; i--) {
    if (lines[i].startsWith('# ')) {
      start = i;
      break;
    }
  }
  // Models often fence the spec, or rule it off.
  final chat = lines.sublist(0, start);
  var fenced = false;
  while (chat.isNotEmpty) {
    final last = chat.last.trim();
    if (last.startsWith('```')) {
      fenced = true;
    } else if (last.isNotEmpty && last != '---') {
      break;
    }
    chat.removeLast();
  }
  final spec = lines.sublist(start);
  while (fenced && spec.isNotEmpty && (spec.last.trim().isEmpty || spec.last.trim() == '```')) {
    spec.removeLast();
  }
  return (chat: chat.join('\n').trim(), spec: spec.join('\n'));
}
