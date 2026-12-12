import 'dart:async';

import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/github/api_cache.dart';
import '../../../core/github/github_client.dart';
import '../../../core/github/poller.dart';

const pullsQuery = r'''
query($q: String!, $after: String) {
  rateLimit { remaining resetAt }
  search(query: $q, type: ISSUE, first: 50, after: $after) {
    pageInfo { hasNextPage endCursor }
    nodes {
      ... on PullRequest {
        id number title isDraft state updatedAt additions deletions reviewDecision
        headRefName baseRefName mergeable isCrossRepository
        headRef { id }
        headRefOid viewerCanUpdateBranch
        author { login }
        repository {
          name owner { login }
          mergeCommitAllowed squashMergeAllowed rebaseMergeAllowed deleteBranchOnMerge
        }
        closingIssuesReferences(first: 5) { nodes { number } }
        commits(last: 1) {
          nodes { commit { statusCheckRollup {
            state
            contexts(first: 40) { nodes {
              __typename
              ... on CheckRun { name status conclusion startedAt completedAt }
              ... on StatusContext { context state }
            } }
          } } }
        }
      }
    }
  }
}''';

/// `is:pr repo:a/b repo:c/d sort:updated-desc`: one search across linked repos.
const mergeMutation = r'''
mutation($id: ID!, $method: PullRequestMergeMethod!) {
  mergePullRequest(input: {pullRequestId: $id, mergeMethod: $method}) { pullRequest { state } }
}''';

const deleteRefMutation = r'''
mutation($id: ID!) {
  deleteRef(input: {refId: $id}) { clientMutationId }
}''';

// Compared by commit, so a fork's branch works too.
const branchStatusQuery = r'''
query BranchStatus($owner: String!, $name: String!, $base: String!, $head: String!) {
  repository(owner: $owner, name: $name) {
    ref(qualifiedName: $base) { compare(headRef: $head) { behindBy } }
  }
}''';

const updateBranchMutation = r'''
mutation UpdateBranch($id: ID!, $head: GitObjectID!, $method: PullRequestBranchUpdateMethod!) {
  updatePullRequestBranch(input: {pullRequestId: $id, expectedHeadOid: $head, updateMethod: $method}) {
    pullRequest { headRefOid }
  }
}''';

String pullsSearch(Iterable<RepoRef> repos) =>
    ['is:pr', for (final r in repos) 'repo:${r.fullName}', 'sort:updated-desc'].join(' ');

ChecksState _rollup(String? s) => switch (s) {
  'SUCCESS' => ChecksState.success,
  'FAILURE' || 'ERROR' => ChecksState.failure,
  'PENDING' || 'EXPECTED' => ChecksState.pending,
  _ => ChecksState.none,
};

CheckRun? _check(Map<String, Object?> c) {
  if (c.str('__typename') == 'StatusContext') {
    return CheckRun(name: c.str('context') ?? 'status', state: _rollup(c.str('state')));
  }
  final name = c.str('name');
  if (name == null) return null;
  final state = c.str('status') != 'COMPLETED'
      ? ChecksState.pending
      : switch (c.str('conclusion')) {
          'SUCCESS' || 'NEUTRAL' || 'SKIPPED' => ChecksState.success,
          _ => ChecksState.failure,
        };
  final start = DateTime.tryParse(c.str('startedAt') ?? '');
  final end = DateTime.tryParse(c.str('completedAt') ?? '');
  return CheckRun(
    name: name,
    state: state,
    duration: start != null && end != null ? end.difference(start) : null,
  );
}

/// The merge methods a repo allows. A response without the settings (an
/// older cache) allows all of them; GitHub still has the last word.
List<MergeMethod> _mergeMethods(Map<String, Object?> repo) {
  if (!repo.containsKey('mergeCommitAllowed')) return MergeMethod.values;
  final allowed = [
    if (repo.flag('mergeCommitAllowed')) MergeMethod.merge,
    if (repo.flag('squashMergeAllowed')) MergeMethod.squash,
    if (repo.flag('rebaseMergeAllowed')) MergeMethod.rebase,
  ];
  return allowed.isEmpty ? MergeMethod.values : allowed;
}

/// Maps a [pullsQuery] response. [projectFor] turns `owner/name` into the
/// WorkPulse project id; PRs from unknown repos are dropped.
List<PullRequest> pullsFromGraphQL(Map<String, Object?> data, String? Function(RepoRef repo) projectFor) {
  final out = <PullRequest>[];
  for (final n in data.obj('search')?.list('nodes') ?? const <Map<String, Object?>>[]) {
    final repoNode = n.obj('repository');
    if (repoNode == null || n.integer('number') == null) continue;
    final repo = RepoRef(repoNode.obj('owner')?.str('login') ?? '', repoNode.str('name') ?? '');
    final projectId = projectFor(repo);
    if (projectId == null) continue;
    final rollup = n.nodes('commits').firstOrNull?.obj('commit')?.obj('statusCheckRollup');
    out.add(
      PullRequest(
        id: n.str('id') ?? '${repo.fullName}#${n.integer('number')}',
        projectId: projectId,
        repo: repo,
        number: n.integer('number')!,
        title: n.str('title') ?? '',
        author: n.obj('author')?.str('login') ?? 'ghost',
        state: switch (n.str('state')) {
          'MERGED' => PrState.merged,
          'CLOSED' => PrState.closed,
          _ => n.flag('isDraft') ? PrState.draft : PrState.open,
        },
        reviewDecision: switch (n.str('reviewDecision')) {
          'APPROVED' => ReviewDecision.approved,
          'CHANGES_REQUESTED' => ReviewDecision.changesRequested,
          'REVIEW_REQUIRED' => ReviewDecision.reviewRequired,
          _ => ReviewDecision.none,
        },
        checks: _rollup(rollup?.str('state')),
        checkRuns: [for (final c in rollup?.nodes('contexts') ?? const <Map<String, Object?>>[]) ?_check(c)],
        headRef: n.str('headRefName') ?? '',
        baseRef: n.str('baseRefName') ?? 'main',
        linkedIssues: [for (final i in n.nodes('closingIssuesReferences')) ?i.integer('number')],
        additions: n.integer('additions') ?? 0,
        deletions: n.integer('deletions') ?? 0,
        updatedAt: DateTime.tryParse(n.str('updatedAt') ?? '') ?? DateTime(2000),
        mergeable: switch (n.str('mergeable')) {
          'MERGEABLE' => Mergeable.mergeable,
          'CONFLICTING' => Mergeable.conflicting,
          _ => Mergeable.unknown,
        },
        mergeMethods: _mergeMethods(repoNode),
        headRefId: n.flag('isCrossRepository') ? null : n.obj('headRef')?.str('id'),
        headRefOid: n.str('headRefOid'),
        viewerCanUpdateBranch: n.flag('viewerCanUpdateBranch'),
        deleteBranchOnMerge: repoNode.flag('deleteBranchOnMerge'),
      ),
    );
  }
  return out;
}

/// Open and recent PRs across every linked repo, cached and polled.
class GitHubPullRepoImpl implements PullRepo {
  GitHubPullRepoImpl({required this.client, required this.cache, required this.projects});

  final GitHubClient client;
  final ApiCache cache;
  final ProjectRegistry projects;
  static const pages = 2; // up to 100 PRs

  /// Re-subscribes whenever the linked repos change (a switch-map).
  @override
  Stream<List<PullRequest>> watch() {
    late StreamController<List<PullRequest>> out;
    StreamSubscription<List<Project>>? projectsSub;
    StreamSubscription<List<PullRequest>>? pullsSub;
    PolledResource<List<PullRequest>>? res;

    Future<void> switchTo(List<Project> list) async {
      await pullsSub?.cancel();
      await res?.dispose();
      final repos = {
        for (final p in list)
          if (p.repo != null) p.repo!.fullName: p.id,
      };
      if (repos.isEmpty) {
        res = null;
        out.add(const []);
        return;
      }
      final q = pullsSearch(list.map((p) => p.repo).whereType<RepoRef>());
      res = PolledResource(
        cacheKey: 'pulls:$q',
        cache: cache,
        client: client,
        fetch: () => _fetch(q),
        map: (data, _) => pullsFromGraphQL(data, (r) => repos[r.fullName]),
      );
      _active = res;
      pullsSub = res!.stream.listen(out.add, onError: out.addError);
    }

    out = StreamController<List<PullRequest>>(
      onListen: () => projectsSub = projects.watchProjects().listen(switchTo, onError: out.addError),
      onCancel: () async {
        await projectsSub?.cancel();
        await pullsSub?.cancel();
        await res?.dispose();
      },
    );
    return out.stream;
  }

  PolledResource<List<PullRequest>>? _active;

  @override
  Future<AppResult<void>> merge(PullRequest pr, MergeMethod method) async {
    final r = await client.graphql(mergeMutation, variables: {'id': pr.id, 'method': method.graphql});
    if (r case Err(:final error)) return Err(error);
    unawaited(refresh());
    return const Ok(null);
  }

  @override
  Future<AppResult<void>> deleteBranch(PullRequest pr) async {
    final id = pr.headRefId;
    if (id == null) return const Err(UnknownFailure('The branch is in another repository'));
    final r = await client.graphql(deleteRefMutation, variables: {'id': id});
    if (r case Err(:final error)) return Err(error);
    return const Ok(null);
  }

  @override
  Future<AppResult<BranchStatus>> branchStatus(PullRequest pr) async {
    final head = pr.headRefOid;
    if (head == null) return const Err(NotFoundFailure("The branch's head isn't known yet"));
    final r = await client.graphql(
      branchStatusQuery,
      variables: {
        'owner': pr.repo.owner,
        'name': pr.repo.name,
        'base': 'refs/heads/${pr.baseRef}',
        'head': head,
      },
    );
    if (r case Err(:final error)) return Err(error);
    final behind = r.valueOrNull!.obj('repository')?.obj('ref')?.obj('compare')?.integer('behindBy');
    if (behind == null) return Err(NotFoundFailure("Couldn't compare with ${pr.baseRef}"));
    return Ok(BranchStatus(behindBy: behind));
  }

  @override
  Future<AppResult<void>> updateBranch(PullRequest pr, BranchUpdateMethod method) async {
    final head = pr.headRefOid;
    if (head == null) return const Err(NotFoundFailure("The branch's head isn't known yet"));
    final r = await client.graphql(
      updateBranchMutation,
      variables: {'id': pr.id, 'head': head, 'method': method.graphql},
    );
    if (r case Err(:final error)) return Err(error);
    unawaited(refresh());
    return const Ok(null);
  }

  /// Fetches the current list now (window focus, Refresh).
  @override
  Future<AppResult<void>> refresh() async {
    final r = await _active?.refresh();
    if (r case Err(:final error)) return Err(error);
    return const Ok(null);
  }

  Future<AppResult<Map<String, Object?>>> _fetch(String q) async {
    final nodes = <Map<String, Object?>>[];
    String? after;
    for (var i = 0; i < pages; i++) {
      final r = await client.graphql(pullsQuery, variables: {'q': q, 'after': after});
      if (r case Err(:final error)) return Err(error);
      final search = r.valueOrNull!.obj('search');
      nodes.addAll(search?.list('nodes') ?? const []);
      final info = search?.obj('pageInfo');
      if (info == null || !info.flag('hasNextPage')) break;
      after = info.str('endCursor');
    }
    return Ok({
      'search': {'nodes': nodes},
    });
  }
}
