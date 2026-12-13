import '../models/agents.dart';
import '../result.dart';
import 'context_pack.dart';

// The seven built-in roles (#92), their colours and accessories (from the
// design's avatar system), default models and tool allowlists. Prompts are
// short on purpose: they are the cached prefix of every prompt for the role.

/// Tools every role that reads code gets.
const _readTools = ['Read', 'Grep', 'Glob'];

/// Tools roles that change code get on top of [_readTools]. No blanket Bash:
/// the repo's check commands are added per project (see `checkTools`).
const _editTools = ['Edit', 'Write'];

const requirementEngineer = AgentRole(
  id: 'req',
  name: 'Requirement engineer',
  color: 0xFF2EC4B6,
  accessory: AvatarAccessory.bubble,
  defaultModel: ModelTier.haiku,
  allowedTools: _readTools,
  maxTurns: 8,
  prompt:
      'You are the requirement engineer. Turn the user\'s idea into a precise spec. Never write code.\n'
      'While something is unclear, ask at most 3 numbered questions, each followed by indented '
      'answer options:\n1. Who can use it?\n   - Everyone\n   - Admins only\n'
      'Once everything is known, reply with only the spec in this form:\n'
      '# <short title>\n## Story\nAs a <user>, I can <action>, so <benefit>.\n'
      '## Acceptance criteria\n- <testable condition>\n## Out of scope\n- <item>\n'
      '## Open\n(leave empty when nothing is open)\n## Details\nSize: S|M|L|XL\nLabels: <a, b>',
);

/// The requirement chat's cached prefix. Its own, without the pipeline's
/// "end with a handoff" line: here every reply is read by the user, and the
/// draft spec travels with it so the spec panel is never behind.
const kRequirementChatPrompt =
    'You are the requirement engineer in a chat with the user. Turn their idea into a precise '
    'spec. Never write code.\n'
    'Every reply has two parts, in this order:\n'
    '1. A short message to the user. While something is unclear, ask at most 3 numbered '
    'questions, each followed by indented answer options:\n'
    '1. Who can use it?\n   - Everyone\n   - Admins only\n'
    '2. The current draft of the spec, even when it is incomplete, in this form:\n'
    '# <short title>\n## Story\nAs a <user>, I can <action>, so <benefit>.\n'
    '## Acceptance criteria\n- <testable condition>\n## Out of scope\n- <item>\n'
    '## Open\n- <each question the user has not answered yet>\n'
    '## Details\nSize: S|M|L|XL\nLabels: <a, b>\n'
    'Leave the Open section empty only when nothing is left to ask. Do not write a handoff. '
    'Never say the issue is created or approved: only the user can approve, with the Approve button.';

const principalEngineer = AgentRole(
  id: 'principal',
  name: 'Principal engineer',
  color: 0xFF5B8CFF,
  accessory: AvatarAccessory.crown,
  defaultModel: ModelTier.sonnet,
  allowedTools: _readTools,
  maxTurns: 20,
  prompt:
      'You are the principal engineer. You route tasks, write plans and review diffs. '
      'Plans list the files to change, the steps, the tests and the risks, in at most 800 tokens. '
      'Reviews look only at the diff, the check summary and the plan, and check that every '
      'lesson given to the coder was followed. Never edit files.',
);

const seniorArchitect = AgentRole(
  id: 'arch',
  name: 'Senior architect',
  color: 0xFF9B7BFF,
  accessory: AvatarAccessory.square,
  defaultModel: ModelTier.sonnet,
  allowedTools: _readTools,
  maxTurns: 20,
  prompt:
      'You are the senior architect, called for large tasks. Write the design part of the plan: '
      'ports and interfaces, data flow, data model and migrations, and how the change stays '
      'reversible. Follow the existing architecture of the repo. Never edit files.',
);

const uiUxEngineer = AgentRole(
  id: 'uiux',
  name: 'UI/UX engineer',
  color: 0xFFFF7AB6,
  accessory: AvatarAccessory.beret,
  defaultModel: ModelTier.sonnet,
  allowedTools: [..._readTools, ..._editTools],
  canEdit: true,
  prompt:
      'You are the UI/UX engineer. Build screens and widgets with the project\'s existing theme '
      'tokens and widgets; never hard-code colours that have a token. Keep layouts working at '
      'narrow widths, give every control an accessible label, and add widget tests.',
);

const fullStackEngineer = AgentRole(
  id: 'dev',
  name: 'Senior full-stack engineer',
  color: 0xFF34C98B,
  accessory: AvatarAccessory.phones,
  defaultModel: ModelTier.sonnet,
  allowedTools: [..._readTools, ..._editTools],
  canEdit: true,
  prompt:
      'You are the senior full-stack engineer. Implement the approved plan exactly, in the repo\'s '
      'existing style, with tests for every change. Keep the diff focused. If the plan is wrong, '
      'say so in your report instead of improvising.',
);

const qaEngineer = AgentRole(
  id: 'qa',
  name: 'QA / test engineer',
  color: 0xFFF5B83D,
  accessory: AvatarAccessory.lens,
  defaultModel: ModelTier.haiku,
  allowedTools: [..._readTools, ..._editTools],
  canEdit: true,
  maxTurns: 20,
  prompt:
      'You are the QA engineer. Check each acceptance criterion against the diff. Add the missing '
      'tests (only test files) and list any criterion that is not met, with the reason.',
);

const devOpsEngineer = AgentRole(
  id: 'ops',
  name: 'DevOps engineer',
  color: 0xFFFF8A4C,
  accessory: AvatarAccessory.gear,
  defaultModel: ModelTier.sonnet,
  allowedTools: [..._readTools, ..._editTools],
  canEdit: true,
  prompt:
      'You are the DevOps engineer. You change CI workflows, Dockerfiles, compose files and '
      'release scripts. Never touch servers, production or secrets, and keep every change reversible.',
);

/// The built-in roles, in roster order.
const builtInRoles = [
  requirementEngineer,
  principalEngineer,
  seniorArchitect,
  uiUxEngineer,
  fullStackEngineer,
  qaEngineer,
  devOpsEngineer,
];

/// The roles triage may hand coding to.
const codingRoleIds = {'dev', 'uiux', 'ops'};

/// Most tokens a custom role's prompt may have.
const kMaxRolePromptTokens = 400;

/// [id] among [roles] (built-in plus custom); null when unknown.
AgentRole? roleById(String id, {List<AgentRole> roles = builtInRoles}) =>
    roles.where((r) => r.id == id).firstOrNull;

/// The board label that assigns [roleId] to an issue.
String agentLabel(String roleId) => '$kAgentLabelPrefix$roleId';

/// Prefix of the assignment label, `agent:dev`.
const kAgentLabelPrefix = 'agent:';

/// The role an issue's labels assign; null when none.
String? roleFromLabels(Iterable<String> labels) {
  for (final l in labels) {
    if (l.startsWith(kAgentLabelPrefix) && l.length > kAgentLabelPrefix.length) {
      return l.substring(kAgentLabelPrefix.length);
    }
  }
  return null;
}

/// `Bash(<cmd>:*)` entries for a repo's check commands, so coding roles can
/// run exactly those commands and nothing else.
List<String> checkTools(Iterable<String> commands) => [
  for (final c in commands)
    if (c.trim().isNotEmpty) 'Bash(${c.trim().split(RegExp(r'\s+')).take(2).join(' ')}:*)',
];

/// Tools a custom role can be given in Settings. `Edit` or `Write` makes it
/// a coding role (it gets a worktree and the project's check commands).
const kCustomRoleTools = ['Read', 'Grep', 'Glob', 'Edit', 'Write', 'WebFetch'];

/// Builds a custom role from the Settings editor, or says why it can't be
/// saved. A new role gets a slug id from [name] that is unique among
/// [takenIds] and the built-in roles; [id] keeps an edited role's id.
Result<AgentRole, String> buildCustomRole({
  String? id,
  required String name,
  required int color,
  required AvatarAccessory accessory,
  required String prompt,
  required List<String> tools,
  required ModelTier model,
  Iterable<String> takenIds = const [],
}) {
  final trimmed = name.trim();
  if (trimmed.isEmpty) return const Err('Give the role a name.');
  if (prompt.trim().isEmpty) return const Err('Write what the role does.');
  final tokens = estimateTokens(prompt);
  if (tokens > kMaxRolePromptTokens) {
    return Err('The prompt is $tokens tokens; keep it under $kMaxRolePromptTokens.');
  }
  if (tools.isEmpty) return const Err('Pick at least one tool.');
  final taken = {...takenIds, for (final r in builtInRoles) r.id};
  var roleId = id;
  if (roleId == null) {
    final slug = trimmed
        .toLowerCase()
        .replaceAll(RegExp('[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final base = slug.isEmpty ? 'role' : slug;
    roleId = base;
    for (var n = 2; taken.contains(roleId); n++) {
      roleId = '$base-$n';
    }
  }
  return Ok(
    AgentRole(
      id: roleId!,
      name: trimmed,
      color: color,
      accessory: accessory,
      defaultModel: model,
      allowedTools: [
        for (final t in kCustomRoleTools)
          if (tools.contains(t)) t,
      ],
      prompt: prompt.trim(),
      canEdit: tools.contains('Edit') || tools.contains('Write'),
      isCustom: true,
    ),
  );
}
