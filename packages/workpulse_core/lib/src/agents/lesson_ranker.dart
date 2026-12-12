import 'dart:math' as math;

import '../models/agents.dart';
import 'context_pack.dart' show estimateTokens;

// Picks the lessons that go into a prompt (#92). The store does the text
// search (FTS5 BM25 in the drift adapter, keywords in the fake); this ranks
// the hits and keeps the prompt small: at most 5 lessons, 300 tokens.

const kMaxLessons = 5;
const kMaxLessonTokens = 300;

/// Lessons unused this long are archived (unless pinned or user-edited).
const kLessonExpiry = Duration(days: 90);

/// Lowercase words of 3+ letters, for keyword matching.
Set<String> lessonTerms(String text) => {
  for (final m in RegExp(r'[a-z0-9_]{3,}').allMatches(text.toLowerCase())) m.group(0)!,
};

/// Share of the words in [terms] (titles, rules, tags) found in [lesson]'s
/// rule and tags, 0..1.
double keywordScore(Lesson lesson, Iterable<String> terms) {
  final wanted = {for (final t in terms) ...lessonTerms(t)};
  if (wanted.isEmpty) return 0;
  final have = {...lessonTerms(lesson.rule), for (final t in lesson.tags) t.toLowerCase()};
  return wanted.where(have.contains).length / wanted.length;
}

/// Whether [lesson] applies to [query]'s project and role at all.
bool lessonApplies(Lesson lesson, LessonQuery query) =>
    lesson.status != LessonStatus.archived &&
    (lesson.projectId == null || lesson.projectId == query.projectId) &&
    (lesson.roleId == null || lesson.roleId == query.roleId);

/// relevance × (1 + ln(1 + hits)) × recency, where recency halves after 30
/// days without use.
double lessonScore(Lesson lesson, double relevance, DateTime now) {
  final last = lesson.lastUsedAt ?? lesson.createdAt;
  final days = now.difference(last).inHours / 24;
  final recency = 1 / (1 + (days < 0 ? 0 : days) / 30);
  return relevance * (1 + math.log(1 + lesson.hits)) * recency;
}

/// The lessons to inject for [query]: pinned first, then the best scored with
/// a match, within [limit] lessons and [maxTokens] tokens. [relevance] gives
/// the store's search score per lesson id; missing ids fall back to
/// [keywordScore].
List<Lesson> rankLessons(
  Iterable<Lesson> candidates,
  LessonQuery query, {
  required DateTime now,
  Map<String, double> relevance = const {},
  int limit = kMaxLessons,
  int maxTokens = kMaxLessonTokens,
}) {
  final pinned = <Lesson>[];
  final scored = <(Lesson, double)>[];
  for (final l in candidates) {
    if (!lessonApplies(l, query)) continue;
    if (l.status == LessonStatus.pinned) {
      pinned.add(l);
      continue;
    }
    final rel = relevance[l.id] ?? keywordScore(l, query.terms);
    if (rel <= 0) continue;
    scored.add((l, lessonScore(l, rel, now)));
  }
  pinned.sort((a, b) => b.hits.compareTo(a.hits));
  scored.sort((a, b) => b.$2.compareTo(a.$2));

  final out = <Lesson>[];
  var tokens = 0;
  for (final l in [...pinned, for (final s in scored) s.$1]) {
    if (out.length == limit) break;
    final t = estimateTokens(l.rule) + 2; // "- " and the newline
    if (tokens + t > maxTokens) continue;
    out.add(l);
    tokens += t;
  }
  return out;
}

/// A project lesson seen often enough, in enough projects, to apply everywhere.
bool shouldPromote(Lesson lesson) =>
    lesson.projectId != null && lesson.hits >= 3 && lesson.hitProjects.length >= 2;

/// Whether [lesson] should be archived for not being used.
bool isExpired(Lesson lesson, DateTime now) =>
    lesson.status == LessonStatus.active &&
    !lesson.userEdited &&
    now.difference(lesson.lastUsedAt ?? lesson.createdAt) >= kLessonExpiry;

/// Cuts a rule to [kMaxLessonWords] words.
String clampRule(String rule) {
  final words = rule.trim().split(RegExp(r'\s+'));
  return words.length <= kMaxLessonWords ? rule.trim() : '${words.take(kMaxLessonWords).join(' ')}…';
}
