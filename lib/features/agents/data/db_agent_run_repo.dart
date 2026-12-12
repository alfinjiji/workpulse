import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/db/database.dart';

/// Agent runs in `agent_runs` (the core model's JSON), with tokens counted
/// per local day in `token_ledger` and streamed output in `agent_run_events`.
class DbAgentRunRepo implements AgentRunRepo {
  DbAgentRunRepo(this._db, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;
  final AppDatabase _db;
  final DateTime Function() _clock;

  static final _terminal = [
    for (final s in AgentRunStatus.values)
      if (s.isTerminal) s.name,
  ];

  @override
  Stream<List<AgentRun>> watchActive({String? projectId}) {
    final q = _db.select(_db.agentRuns)
      ..where((r) => r.status.isNotIn(_terminal))
      ..orderBy([(r) => OrderingTerm(expression: r.updatedAt)]);
    if (projectId != null) q.where((r) => r.projectId.equals(projectId));
    return q.watch().map((rows) => [for (final r in rows) ?_decode(r.json)]);
  }

  /// Every run of [projectId] (finished ones too), newest first: the ledger.
  Future<List<AgentRun>> all({String? projectId, int limit = 200}) async {
    final q = _db.select(_db.agentRuns)
      ..orderBy([(r) => OrderingTerm(expression: r.updatedAt, mode: OrderingMode.desc)])
      ..limit(limit);
    if (projectId != null) q.where((r) => r.projectId.equals(projectId));
    return [for (final r in await q.get()) ?_decode(r.json)];
  }

  @override
  Future<AgentRun?> byId(String id) async {
    final row = await (_db.select(_db.agentRuns)..where((r) => r.id.equals(id))).getSingleOrNull();
    return row == null ? null : _decode(row.json);
  }

  @override
  Future<AppResult<void>> save(AgentRun run) async {
    try {
      await _db.transaction(() async {
        await _db
            .into(_db.agentRuns)
            .insertOnConflictUpdate(
              AgentRunsCompanion.insert(
                id: run.id,
                projectId: run.projectId,
                status: run.status.name,
                updatedAt: run.updatedAt,
                json: jsonEncode(run.toJson()),
              ),
            );
        await _ledger(run);
      });
      return const Ok(null);
    } on Object catch (e) {
      return Err(UnknownFailure("Couldn't save the agent run: $e"));
    }
  }

  /// Books the tokens [run] used since its last save on today's line.
  Future<void> _ledger(AgentRun run) async {
    final sum = _db.tokenLedger.weighted.sum();
    final booked =
        await (_db.selectOnly(_db.tokenLedger)
              ..addColumns([sum])
              ..where(_db.tokenLedger.runId.equals(run.id)))
            .map((r) => r.read(sum) ?? 0)
            .getSingle();
    final delta = run.usage.weighted - booked;
    if (delta <= 0) return;
    final day = ledgerDay(_clock());
    final existing = await (_db.select(
      _db.tokenLedger,
    )..where((t) => t.runId.equals(run.id) & t.day.equals(day))).getSingleOrNull();
    await _db
        .into(_db.tokenLedger)
        .insertOnConflictUpdate(
          TokenLedgerCompanion.insert(
            runId: run.id,
            projectId: run.projectId,
            day: day,
            weighted: (existing?.weighted ?? 0) + delta,
          ),
        );
  }

  @override
  Future<int> usedOn(String projectId, DateTime day) async {
    final sum = _db.tokenLedger.weighted.sum();
    return (_db.selectOnly(_db.tokenLedger)
          ..addColumns([sum])
          ..where(_db.tokenLedger.projectId.equals(projectId) & _db.tokenLedger.day.equals(ledgerDay(day))))
        .map((r) => r.read(sum) ?? 0)
        .getSingle();
  }

  @override
  Future<void> log(String runId, RunLogKind kind, String body) async {
    await _db
        .into(_db.agentRunEvents)
        .insert(AgentRunEventsCompanion.insert(runId: runId, kind: kind.name, body: body, at: _clock()));
    await _db.customStatement(
      'DELETE FROM agent_run_events WHERE run_id = ? AND id NOT IN '
      '(SELECT id FROM agent_run_events WHERE run_id = ? ORDER BY id DESC LIMIT ?)',
      [runId, runId, kKeepRunLogLines],
    );
  }

  @override
  Stream<List<RunLogLine>> watchLog(String runId) =>
      (_db.select(_db.agentRunEvents)
            ..where((e) => e.runId.equals(runId))
            ..orderBy([(e) => OrderingTerm(expression: e.id)]))
          .watch()
          .map(
            (rows) => [
              for (final r in rows)
                RunLogLine(
                  kind: RunLogKind.values.where((k) => k.name == r.kind).firstOrNull ?? RunLogKind.info,
                  body: r.body,
                  at: r.at,
                ),
            ],
          );

  static AgentRun? _decode(String json) {
    try {
      return AgentRun.fromJson(jsonDecode(json) as Map<String, Object?>);
    } on Object {
      return null;
    }
  }
}

/// [at]'s local date as `yyyy-mm-dd`.
String ledgerDay(DateTime at) {
  final d = at.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)}';
}
