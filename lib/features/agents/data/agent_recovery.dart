import 'package:workpulse_core/workpulse_core.dart';

/// Startup: a run that was mid-step when the app quit is queued again and
/// resumes its Claude Code session (`--resume`) — unless its worktree is
/// gone, then it is blocked so the user decides. Returns how many changed.
Future<int> recoverAgentRuns({
  required AgentRunRepo runs,
  required WorkflowEngine engine,
  required bool Function(AgentRun run) worktreeExists,
  DateTime Function()? clock,
}) async {
  final now = (clock ?? DateTime.now)();
  var n = 0;
  for (final run in await runs.watchActive().first) {
    if (run.status != AgentRunStatus.running) continue;
    final AgentRun next;
    if (run.branch != null && run.repo != null && !worktreeExists(run)) {
      next = run.copyWith(
        status: AgentRunStatus.blocked,
        blockedReason: 'Its worktree was deleted while WorkPulse was closed',
        resumeSession: false,
        updatedAt: now,
      );
    } else {
      next = engine.recover(run, now);
    }
    if (next != run && (await runs.save(next)) is Ok) n++;
  }
  return n;
}
