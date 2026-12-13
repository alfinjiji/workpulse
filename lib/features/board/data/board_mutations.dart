import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/github/github_client.dart';

// Optional fields are left out of `variables` when unchanged; GraphQL then
// leaves that input field unset (an explicit null would clear it).

const itemPositionMutation = r'''
mutation ItemPosition($project: ID!, $item: ID!, $after: ID) {
  updateProjectV2ItemPosition(input: {projectId: $project, itemId: $item, afterId: $after}) {
    clientMutationId
  }
}''';

const moveItemMutation = r'''
mutation MoveItem($project: ID!, $item: ID!, $field: ID!, $option: String!) {
  updateProjectV2ItemFieldValue(input: {projectId: $project, itemId: $item, fieldId: $field, value: {singleSelectOptionId: $option}}) {
    projectV2Item { id updatedAt }
  }
}''';

const clearStatusMutation = r'''
mutation ClearStatus($project: ID!, $item: ID!, $field: ID!) {
  clearProjectV2ItemFieldValue(input: {projectId: $project, itemId: $item, fieldId: $field}) {
    projectV2Item { id updatedAt }
  }
}''';

const repoMetaQuery = r'''
query RepoMeta($owner: String!, $name: String!) {
  repository(owner: $owner, name: $name) {
    id
    labels(first: 100) { nodes { id name } }
    assignableUsers(first: 100) { nodes { id login } }
  }
}''';

const statusFieldQuery = r'''
query StatusField($id: ID!) {
  node(id: $id) { ... on ProjectV2 { field(name: "Status") { ... on ProjectV2SingleSelectField { id } } } }
}''';

const createIssueMutation = r'''
mutation CreateIssue($repo: ID!, $title: String!, $body: String, $labels: [ID!], $assignees: [ID!]) {
  createIssue(input: {repositoryId: $repo, title: $title, body: $body, labelIds: $labels, assigneeIds: $assignees}) {
    issue { id number updatedAt }
  }
}''';

const addItemMutation = r'''
mutation AddItem($project: ID!, $content: ID!) {
  addProjectV2ItemById(input: {projectId: $project, contentId: $content}) {
    item { id updatedAt }
  }
}''';

const addDraftMutation = r'''
mutation AddDraft($project: ID!, $title: String!, $body: String, $assignees: [ID!]) {
  addProjectV2DraftIssue(input: {projectId: $project, title: $title, body: $body, assigneeIds: $assignees}) {
    projectItem { id updatedAt content { ... on DraftIssue { id } } }
  }
}''';

const updateIssueMutation = r'''
mutation UpdateIssue($id: ID!, $title: String, $body: String, $labels: [ID!], $assignees: [ID!]) {
  updateIssue(input: {id: $id, title: $title, body: $body, labelIds: $labels, assigneeIds: $assignees}) {
    issue { id updatedAt }
  }
}''';

const updatePullRequestMutation = r'''
mutation UpdatePullRequest($id: ID!, $title: String, $body: String, $labels: [ID!], $assignees: [ID!]) {
  updatePullRequest(input: {pullRequestId: $id, title: $title, body: $body, labelIds: $labels, assigneeIds: $assignees}) {
    pullRequest { id updatedAt }
  }
}''';

const updateDraftMutation = r'''
mutation UpdateDraft($id: ID!, $title: String, $body: String, $assignees: [ID!]) {
  updateProjectV2DraftIssue(input: {draftIssueId: $id, title: $title, body: $body, assigneeIds: $assignees}) {
    draftIssue { id updatedAt }
  }
}''';

const convertDraftMutation = r'''
mutation ConvertDraft($item: ID!, $repo: ID!) {
  convertProjectV2DraftIssueItemToIssue(input: {itemId: $item, repositoryId: $repo}) {
    item { id updatedAt content { ... on Issue { id number updatedAt } } }
  }
}''';

/// Repository id plus label and assignee ids by name.
class RepoMeta {
  const RepoMeta({required this.id, required this.labels, required this.users});
  final String id;
  final Map<String, String> labels;
  final Map<String, String> users;
}

/// What a send needs besides the op itself.
class SendContext {
  const SendContext({required this.project, this.board});
  final Project project;

  /// GitHub's last copy of the board (status field id, content ids).
  final Board? board;
}

/// Turns outbox ops into GitHub GraphQL mutations.
class BoardWriter {
  BoardWriter(this.client);
  final GitHubClient client;
  final _meta = <RepoRef, RepoMeta>{};
  final _statusField = <String, String>{};

  Future<AppResult<RepoMeta>> _repoMeta(RepoRef repo, {bool fresh = false}) async {
    final cached = fresh ? null : _meta[repo];
    if (cached != null) return Ok(cached);
    final r = await client.graphql(repoMetaQuery, variables: {'owner': repo.owner, 'name': repo.name});
    if (r case Err(:final error)) return Err(error);
    final node = r.valueOrNull!.obj('repository');
    final id = node?.str('id');
    if (node == null || id == null) return Err(NotFoundFailure('${repo.fullName} not found, or no access'));
    final meta = RepoMeta(
      id: id,
      labels: {
        for (final l in node.nodes('labels'))
          if (l.str('name') case final n? when l.str('id') != null) n: l.str('id')!,
      },
      users: {
        for (final u in node.nodes('assignableUsers'))
          if (u.str('login') case final n? when u.str('id') != null) n.toLowerCase(): u.str('id')!,
      },
    );
    return Ok(_meta[repo] = meta);
  }

  /// The labels WorkPulse sets itself, created in a repo that lacks them.
  static const _appLabels = {
    kSpecApprovedLabel: ('0e8a16', 'Spec approved in WorkPulse'),
    kAgentOkLabel: ('1d76db', 'Agents may pick this up'),
  };

  /// Colour and description for a label WorkPulse may create; null for any
  /// other (`agent:<role>` covers built-in and custom roles).
  static (String, String)? _appLabel(String name) =>
      _appLabels[name] ??
      (name.startsWith(kAgentLabelPrefix) ? const ('5319e7', 'Assigned to an agent in WorkPulse') : null);

  /// The id of [name], creating it (or finding it past the first hundred).
  Future<AppResult<String>> _createLabel(RepoRef repo, String name) async {
    final path = '/repos/${repo.owner}/${repo.name}/labels';
    final (color, description) = _appLabel(name)!;
    final made = await client.post(path, {'name': name, 'color': color, 'description': description});
    if (made case Ok(value: {'node_id': final String id})) return Ok(id);
    final found = await client.get('$path/${Uri.encodeComponent(name)}');
    if (found case Ok(value: {'node_id': final String id})) return Ok(id);
    return Err(made.errorOrNull ?? UnknownFailure('Couldn\'t create the label "$name"'));
  }

  /// Label and assignee ids; refreshes once if a name is unknown (just
  /// created). Missing app labels are created; missing [optional] ones are
  /// left out.
  Future<AppResult<({List<String>? labels, List<String>? assignees})>> _ids(
    RepoRef repo, {
    List<String>? labels,
    List<String>? assignees,
    List<String> optional = const [],
  }) async {
    for (final fresh in [false, true]) {
      final m = await _repoMeta(repo, fresh: fresh);
      if (m case Err(:final error)) return Err(error);
      final meta = m.valueOrNull!;
      final wanted = {...?labels, ...optional};
      if (fresh) {
        for (final name in wanted.where((l) => _appLabel(l) != null && !meta.labels.containsKey(l))) {
          final made = await _createLabel(repo, name);
          if (made case Err(:final error)) return Err(error);
          meta.labels[name] = made.valueOrNull!;
        }
      }
      final missingLabel = labels?.where((l) => !meta.labels.containsKey(l)).firstOrNull;
      final missingUser = assignees?.where((a) => !meta.users.containsKey(a.toLowerCase())).firstOrNull;
      final complete = missingLabel == null && missingUser == null && optional.every(meta.labels.containsKey);
      // An unknown optional label is still looked up once before it is dropped.
      if (complete || (fresh && missingLabel == null && missingUser == null)) {
        return Ok((
          labels: labels == null && optional.isEmpty ? null : [for (final l in wanted) ?meta.labels[l]],
          assignees: assignees?.map((a) => meta.users[a.toLowerCase()]!).toList(),
        ));
      }
      if (fresh) {
        return Err(
          NotFoundFailure(
            missingLabel != null
                ? 'Label "$missingLabel" does not exist in ${repo.fullName}'
                : '@$missingUser can\'t be assigned in ${repo.fullName}',
          ),
        );
      }
    }
    throw StateError('unreachable');
  }

  Future<AppResult<String>> _statusFieldId(SendContext c) async {
    if (c.board?.statusFieldId case final id?) return Ok(id);
    final boardId = c.project.boardId!;
    if (_statusField[boardId] case final id?) return Ok(id);
    final r = await client.graphql(statusFieldQuery, variables: {'id': boardId});
    if (r case Err(:final error)) return Err(error);
    final id = r.valueOrNull!.obj('node')?.obj('field')?.str('id');
    if (id == null) return const Err(NotFoundFailure('This board has no Status field'));
    return Ok(_statusField[boardId] = id);
  }

  /// Sets (or clears, for "No Status") the card's Status.
  Future<AppResult<Map<String, Object?>>> _setStatus(SendContext c, String itemId, String option) async {
    final field = await _statusFieldId(c);
    if (field case Err(:final error)) return Err(error);
    final vars = {'project': c.project.boardId, 'item': itemId, 'field': field.valueOrNull};
    final r = option.isEmpty
        ? await client.graphql(clearStatusMutation, variables: vars)
        : await client.graphql(moveItemMutation, variables: {...vars, 'option': option});
    if (r case Err(:final error)) return Err(error);
    final data = r.valueOrNull!;
    final item = (data.obj('updateProjectV2ItemFieldValue') ?? data.obj('clearProjectV2ItemFieldValue'))?.obj(
      'projectV2Item',
    );
    return Ok({'itemId': itemId, 'updatedAt': item?.str('updatedAt')});
  }

  /// Sends [op]; see [OutboxSender].
  Future<AppResult<Map<String, Object?>>> send(
    OutboxOp op,
    SendContext c,
    Future<void> Function(Map<String, Object?>) checkpoint,
  ) async {
    if (c.project.boardId == null || c.project.repo == null) {
      return const Err(NotFoundFailure('This repo has no linked board'));
    }
    final repo = c.project.repo!;
    final p = op.payload;
    switch (op.type) {
      case OutboxOpType.moveItem:
        final option = p['statusOptionId'] as String? ?? '';
        final position = BoardOps.positionOf(p);
        // A reorder within the column needs no Status write.
        final sameStatus = BoardOps.baseOf(op)?['statusOptionId'] == option;
        Map<String, Object?> result = {'itemId': op.itemId};
        if (position == null || !sameStatus) {
          final r = await _setStatus(c, op.itemId, option);
          if (r case Err(:final error)) return Err(error);
          result = r.valueOrNull!;
        }
        if (position != null) {
          final r = await client.graphql(
            itemPositionMutation,
            variables: {'project': c.project.boardId, 'item': op.itemId, 'after': position.afterId},
          );
          if (r case Err(:final error)) return Err(error);
        }
        return Ok(result);

      case OutboxOpType.createIssue:
        final task = BoardOps.taskOf(p, draft: false);
        final target = task.repo ?? repo;
        var issueId = p['issueId'] as String?;
        var number = p['issueNumber'] as int?;
        if (issueId == null) {
          final ids = await _ids(
            target,
            labels: task.labels,
            optional: task.optionalLabels,
            assignees: task.assignees,
          );
          if (ids case Err(:final error)) return Err(error);
          final meta = (await _repoMeta(target)).valueOrNull!;
          final r = await client.graphql(
            createIssueMutation,
            variables: {
              'repo': meta.id,
              'title': task.title,
              if (task.body.isNotEmpty) 'body': task.body,
              if (ids.valueOrNull!.labels case final l? when l.isNotEmpty) 'labels': l,
              if (task.assignees.isNotEmpty) 'assignees': ids.valueOrNull!.assignees,
            },
          );
          if (r case Err(:final error)) return Err(error);
          final issue = r.valueOrNull!.obj('createIssue')?.obj('issue');
          if (issue?.str('id') == null) {
            return const Err(UnknownFailure('GitHub did not return the new issue'));
          }
          issueId = issue!.str('id');
          number = issue.integer('number');
          await checkpoint({'issueId': issueId, 'issueNumber': number});
        }
        return _addAndPlace(op, c, task, contentId: issueId, number: number, checkpoint: checkpoint);

      case OutboxOpType.createDraft:
        final task = BoardOps.taskOf(p, draft: true);
        return _addAndPlace(op, c, task, checkpoint: checkpoint);

      case OutboxOpType.editItem:
        final patch = BoardOps.patchOf(p);
        final item = c.board?.item(op.itemId);
        final contentId = item?.contentId;
        if (item == null || contentId == null) return const Err(NotFoundFailure('Card not found on GitHub'));
        final isDraft = item.kind == BoardItemKind.draft;
        final ids = await _ids(
          item.repo ?? repo,
          labels: isDraft ? null : patch.labels,
          assignees: patch.assignees,
        );
        if (ids case Err(:final error)) return Err(error);
        final vars = <String, Object?>{
          'id': contentId,
          'title': ?patch.title,
          'body': ?patch.body,
          if (!isDraft && patch.labels != null) 'labels': ids.valueOrNull!.labels,
          if (patch.assignees != null) 'assignees': ids.valueOrNull!.assignees,
        };
        final mutation = switch (item.kind) {
          BoardItemKind.draft => updateDraftMutation,
          BoardItemKind.pullRequest => updatePullRequestMutation,
          BoardItemKind.issue => updateIssueMutation,
        };
        final r = await client.graphql(mutation, variables: vars);
        if (r case Err(:final error)) return Err(error);
        final data = r.valueOrNull!;
        final updated =
            (data.obj('updateIssue')?.obj('issue') ??
            data.obj('updatePullRequest')?.obj('pullRequest') ??
            data.obj('updateProjectV2DraftIssue')?.obj('draftIssue'));
        return Ok({'itemId': op.itemId, 'updatedAt': updated?.str('updatedAt')});

      case OutboxOpType.convertDraft:
        final meta = await _repoMeta(repo);
        if (meta case Err(:final error)) return Err(error);
        final r = await client.graphql(
          convertDraftMutation,
          variables: {'item': op.itemId, 'repo': meta.valueOrNull!.id},
        );
        if (r case Err(:final error)) return Err(error);
        final item = r.valueOrNull!.obj('convertProjectV2DraftIssueItemToIssue')?.obj('item');
        final issue = item?.obj('content');
        return Ok({
          'itemId': item?.str('id') ?? op.itemId,
          'contentId': issue?.str('id'),
          'number': issue?.integer('number'),
          'updatedAt': item?.str('updatedAt') ?? issue?.str('updatedAt'),
        });
    }
  }

  /// Adds the issue (or a new draft) to the board, then sets its Status.
  /// Each step is checkpointed so a retry never adds a second card.
  Future<AppResult<Map<String, Object?>>> _addAndPlace(
    OutboxOp op,
    SendContext c,
    NewTask task, {
    String? contentId,
    int? number,
    required Future<void> Function(Map<String, Object?>) checkpoint,
  }) async {
    var itemId = op.payload['projectItemId'] as String?;
    var draftId = op.payload['draftId'] as String?;
    if (itemId == null) {
      final AppResult<Map<String, Object?>> r;
      if (task.asDraft) {
        final ids = await _ids(c.project.repo!, assignees: task.assignees);
        if (ids case Err(:final error)) return Err(error);
        r = await client.graphql(
          addDraftMutation,
          variables: {
            'project': c.project.boardId,
            'title': task.title,
            if (task.body.isNotEmpty) 'body': task.body,
            if (task.assignees.isNotEmpty) 'assignees': ids.valueOrNull!.assignees,
          },
        );
      } else {
        // Adding content that is already on the board returns the same item.
        r = await client.graphql(
          addItemMutation,
          variables: {'project': c.project.boardId, 'content': contentId},
        );
      }
      if (r case Err(:final error)) return Err(error);
      final data = r.valueOrNull!;
      final item =
          data.obj('addProjectV2ItemById')?.obj('item') ??
          data.obj('addProjectV2DraftIssue')?.obj('projectItem');
      itemId = item?.str('id');
      if (itemId == null) return const Err(UnknownFailure('GitHub did not return the new card'));
      draftId = item?.obj('content')?.str('id');
      await checkpoint({'projectItemId': itemId, 'draftId': ?draftId});
    }
    final placed = await _setStatus(c, itemId, task.statusOptionId);
    if (placed case Err(:final error)) return Err(error);
    return Ok({
      'itemId': itemId,
      'contentId': contentId ?? draftId,
      'number': number,
      'updatedAt': placed.valueOrNull!['updatedAt'],
    });
  }
}
