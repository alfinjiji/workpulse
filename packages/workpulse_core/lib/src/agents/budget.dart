import '../models/agents.dart';

// Token budgets (#92). Usage is weighted (cache reads count 10%), see
// [TokenUsage.weighted]. A run over its cap stops at the budget gate before
// its next step; the user can add tokens or cancel.

/// The cap for [run]: the project's per-task budget plus what the user added.
int taskCap(AgentRun run, TokenBudget budget) => budget.perTask + run.extraBudget;

/// Whether [run] has used its whole per-task budget.
bool isOverTaskBudget(AgentRun run, TokenBudget budget) => run.usage.weighted >= taskCap(run, budget);

/// Weighted tokens [run] may still spend; never negative.
int taskRemaining(AgentRun run, TokenBudget budget) {
  final left = taskCap(run, budget) - run.usage.weighted;
  return left < 0 ? 0 : left;
}

/// Weighted tokens the project may still spend today, given [usedToday].
int dayRemaining(TokenBudget budget, int usedToday) {
  final left = budget.perDay - usedToday;
  return left < 0 ? 0 : left;
}

/// Whether a new step may start: the task and the day both have budget left.
bool canStartStep(AgentRun run, TokenBudget budget, {required int usedToday}) =>
    !isOverTaskBudget(run, budget) && dayRemaining(budget, usedToday) > 0;

/// Share of the per-task cap used, 0..1+, for the ledger bar.
double taskFraction(AgentRun run, TokenBudget budget) {
  final cap = taskCap(run, budget);
  return cap <= 0 ? 1 : run.usage.weighted / cap;
}
