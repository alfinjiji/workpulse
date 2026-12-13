import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/db/database.dart';

/// Chat threads in `agent_threads` and their messages in `agent_messages`.
class DbAgentChatRepo implements AgentChatRepo {
  DbAgentChatRepo(this._db);
  final AppDatabase _db;

  @override
  Stream<List<AgentThread>> watchThreads({String? projectId}) {
    final q = _db.select(_db.agentThreads)
      ..orderBy([(t) => OrderingTerm(expression: t.updatedAt, mode: OrderingMode.desc)]);
    if (projectId != null) q.where((t) => t.projectId.equals(projectId));
    return q.watch().map((rows) => [for (final r in rows) _thread(r)]);
  }

  @override
  Stream<List<AgentMessage>> watchMessages(String threadId) =>
      (_db.select(_db.agentMessages)
            ..where((m) => m.threadId.equals(threadId))
            ..orderBy([(m) => OrderingTerm(expression: m.createdAt), (m) => OrderingTerm(expression: m.id)]))
          .watch()
          .map((rows) => [for (final r in rows) ?_message(r.json)]);

  @override
  Future<AppResult<AgentThread>> createThread(AgentThread thread) async {
    if (await _byId(thread.id) != null) return Err(ConflictFailure('thread ${thread.id} exists'));
    await _db
        .into(_db.agentThreads)
        .insert(
          AgentThreadsCompanion.insert(
            id: thread.id,
            projectId: thread.projectId,
            kind: thread.kind.name,
            title: thread.title,
            runId: Value(thread.runId),
            issueNumber: Value(thread.issueNumber),
            participantsJson: Value(jsonEncode(thread.participants)),
            needsYou: Value(thread.needsYou),
            updatedAt: thread.updatedAt,
          ),
        );
    return Ok(thread);
  }

  @override
  Future<AppResult<void>> post(AgentMessage message) async {
    final row = await _byId(message.threadId);
    if (row == null) return Err(NotFoundFailure('thread ${message.threadId}'));
    final thread = _thread(row);
    final joins =
        !message.isFromUser &&
        message.kind != MessageKind.event &&
        !thread.participants.contains(message.from);
    await _db.transaction(() async {
      await _db
          .into(_db.agentMessages)
          .insertOnConflictUpdate(
            AgentMessagesCompanion.insert(
              id: message.id,
              threadId: message.threadId,
              createdAt: message.createdAt,
              json: jsonEncode(message.toJson()),
            ),
          );
      await (_db.update(_db.agentThreads)..where((t) => t.id.equals(thread.id))).write(
        AgentThreadsCompanion(
          updatedAt: Value(message.createdAt),
          participantsJson: joins
              ? Value(jsonEncode([...thread.participants, message.from]))
              : const Value.absent(),
        ),
      );
    });
    return const Ok(null);
  }

  @override
  Future<AppResult<void>> markSeen(String threadId) async {
    await (_db.update(
      _db.agentThreads,
    )..where((t) => t.id.equals(threadId))).write(const AgentThreadsCompanion(needsYou: Value(false)));
    return const Ok(null);
  }

  @override
  Future<AppResult<void>> link(String threadId, {String? runId, int? issueNumber}) async {
    await (_db.update(_db.agentThreads)..where((t) => t.id.equals(threadId))).write(
      AgentThreadsCompanion(
        runId: runId == null ? const Value.absent() : Value(runId),
        issueNumber: issueNumber == null ? const Value.absent() : Value(issueNumber),
      ),
    );
    return const Ok(null);
  }

  @override
  Future<AppResult<void>> flag(String threadId) async {
    await (_db.update(
      _db.agentThreads,
    )..where((t) => t.id.equals(threadId))).write(const AgentThreadsCompanion(needsYou: Value(true)));
    return const Ok(null);
  }

  Future<AgentThreadRow?> _byId(String id) =>
      (_db.select(_db.agentThreads)..where((t) => t.id.equals(id))).getSingleOrNull();

  static AgentThread _thread(AgentThreadRow r) => AgentThread(
    id: r.id,
    projectId: r.projectId,
    kind: ThreadKind.values.where((k) => k.name == r.kind).firstOrNull ?? ThreadKind.task,
    title: r.title,
    runId: r.runId,
    issueNumber: r.issueNumber,
    participants: [
      for (final p in (jsonDecode(r.participantsJson) as List? ?? const [])) ?(p is String ? p : null),
    ],
    needsYou: r.needsYou,
    updatedAt: r.updatedAt,
  );

  static AgentMessage? _message(String json) {
    try {
      return AgentMessage.fromJson(jsonDecode(json) as Map<String, Object?>);
    } on Object {
      return null;
    }
  }
}
