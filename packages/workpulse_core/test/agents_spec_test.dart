import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  test('SpecDraft parses the seeded spec', () {
    final s = SpecDraft.parse(Seed.kSeedSpec);
    expect(s.title, 'Bulk download of an album');
    expect(s.story, startsWith('As a guest'));
    expect(s.criteria, hasLength(3));
    expect(s.outOfScope, ['Video transcoding']);
    expect(s.open, hasLength(1));
    expect(s.size, TaskSize.m);
    expect(s.labels, ['backend', 'feature']);
    expect(s.filled, SpecDraft.fieldCount);
    expect(s.isComplete, isFalse, reason: 'one question is still open');
  });

  test('a complete spec becomes an issue labelled spec:approved', () {
    final s = SpecDraft.parse('# Export\n## Story\nAs a user\n## Acceptance criteria\n1. CSV\n2. Owner only');
    expect(s.isComplete, isTrue);
    expect(s.criteria, ['CSV', 'Owner only']);
    expect(s.toIssueBody(), contains('- [ ] CSV'));
    expect(s.issueLabels, ['spec:approved']);
    expect(SpecDraft.parse('').isComplete, isFalse);
  });

  test('a placeholder under Open does not block approval', () {
    SpecDraft spec(String open) =>
        SpecDraft.parse('# T\n## Story\nAs a user\n## Acceptance criteria\n- c\n## Open\n$open\n');
    for (final placeholder in [
      'none',
      '(none)',
      '- None.',
      '- (none)',
      'N/A',
      '—',
      '-',
      '- Nothing is open.',
      '(leave empty when nothing is open)',
      '- _none_',
    ]) {
      expect(spec(placeholder).isComplete, isTrue, reason: '"$placeholder"');
    }
    for (final question in [
      '- Who approves?',
      'Which channel is used?',
      '- None of the formats fit: which?',
    ]) {
      expect(spec(question).open, hasLength(1), reason: question);
      expect(spec(question).isComplete, isFalse);
    }
  });

  test('splitReply keeps numbered criteria out of the chat', () {
    const spec = '# Export\n## Story\nAs a user\n## Acceptance criteria\n1. CSV\n2. Owner only';
    final r = splitReply('One question:\n1. Who?\n   - Owner\n\n```markdown\n$spec\n```');
    expect(r.chat, 'One question:\n1. Who?\n   - Owner');
    expect(r.spec, spec);
    expect(parseQuestions(r.chat).questions.single.text, 'Who?');
    expect(splitReply(spec).chat, isEmpty);
    expect(splitReply('Just text'), (chat: 'Just text', spec: null));
    expect(splitReply('## Story\nAs a user').chat, isEmpty);
  });

  test('parseQuestions splits intro, questions and options', () {
    final r = parseQuestions('Two questions:\n1. Who?\n   - Owner\n   - Anyone\n2. Format?\nThanks');
    expect(r.intro, 'Two questions:');
    expect(r.questions.map((q) => q.text), ['Who?', 'Format?']);
    expect(r.questions.first.options, ['Owner', 'Anyone']);
    expect(r.questions.last.options, isEmpty);
    expect(isSpecReply(Seed.kSeedSpec), isTrue);
    expect(isSpecReply(r.intro), isFalse);
  });

  test('the fake requirement engineer asks first, then writes a spec', () async {
    final rt = FakeAgentRuntime();
    AgentInvocation inv() => const AgentInvocation(
      runId: 'r',
      step: WorkflowStep.spec,
      roleId: 'req',
      model: ModelTier.haiku,
      systemPrefix: '',
      prompt: 'User: Export invoices as CSV',
      allowedTools: [],
      maxTurns: 4,
    );
    final first = (await rt.run(inv()).last as RunResult).text;
    final reply = splitReply(first);
    expect(parseQuestions(reply.chat).questions, hasLength(2));
    expect(SpecDraft.parse(reply.spec!).open, hasLength(2));
    final second = (await rt.run(inv()).last as RunResult).text;
    expect(SpecDraft.parse(second).title, 'Export invoices as CSV');
    expect(SpecDraft.parse(second).isComplete, isTrue);
  });
}
