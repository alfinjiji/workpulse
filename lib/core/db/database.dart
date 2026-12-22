import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:path_provider/path_provider.dart';

part 'database.g.dart';

/// Non-secret settings (key → JSON-encoded value). Secrets never go here.
class Settings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column<Object>> get primaryKey => {key};
}

/// App runtime state, e.g. `active_project_id` and `switch_in_progress`,
/// which lets the app recover after a crash mid-switch.
class RuntimeState extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column<Object>> get primaryKey => {key};
}

/// Raw JSON of the last good GitHub response per key (board, pull list).
class ApiCacheEntries extends Table {
  TextColumn get key => text()();
  TextColumn get json => text()();
  DateTimeColumn get fetchedAt => dateTime()();

  /// The response's `ETag`, sent back as `If-None-Match` (REST reads, v9).
  TextColumn get etag => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {key};
}

/// Board changes waiting to reach GitHub (see `OutboxWorker`). Rows leave
/// once GitHub confirms them; failed rows stay until Retry.
class OutboxEntries extends Table {
  @override
  String get tableName => 'outbox';

  TextColumn get id => text()();
  TextColumn get opType => text()();
  TextColumn get payloadJson => text()();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  DateTimeColumn get nextTryAt => dateTime()();
  TextColumn get lastError => text().nullable()();
  TextColumn get lastErrorKind => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// SSH server profiles. The key or password lives in the vault; only its
/// reference ([vaultRef]) and the pinned host key are kept here.
class Servers extends Table {
  TextColumn get id => text()();
  TextColumn get projectId => text()();
  TextColumn get name => text()();
  TextColumn get env => text()();
  TextColumn get host => text()();
  IntColumn get port => integer().withDefault(const Constant(22))();
  TextColumn get user => text()();
  TextColumn get authKind => text()();
  TextColumn get vaultRef => text()();
  TextColumn get hostKeyFp => text().nullable()();
  TextColumn get startupCommand => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// When each synced setting (server profile, linked repo, pipeline project)
/// last changed, for config sync. An item without a row hasn't been touched
/// since before it was tracked.
@DataClassName('ConfigSyncRow')
class ConfigSyncStates extends Table {
  @override
  String get tableName => 'config_sync_state';

  /// A `ConfigKind.name`.
  TextColumn get type => text()();

  /// Server id, repo `owner/name` or pipeline project id.
  TextColumn get key => text()();

  /// Milliseconds since the epoch: the last edit, here or where it came from.
  IntColumn get updatedAtMs => integer()();

  /// Its content at the last sync.
  TextColumn get syncedHash => text().nullable()();

  /// A tombstone: kept after the item is gone so the delete syncs.
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();

  /// Deleted on another device but kept here (a runner host uses it).
  BoolColumn get localOnly => boolean().withDefault(const Constant(false))();

  @override
  Set<Column<Object>> get primaryKey => {type, key};
}

/// Notes (plain Markdown, never encrypted). Deleted rows stay as tombstones
/// until sync has carried the delete to Drive. [syncedHash] is the content
/// hash at the last sync, to tell local edits from remote ones.
class NoteRows extends Table {
  @override
  String get tableName => 'notes';

  TextColumn get id => text()();
  TextColumn get projectId => text().nullable()();
  TextColumn get title => text().withDefault(const Constant(''))();
  TextColumn get body => text().withDefault(const Constant(''))();
  BoolColumn get pinned => boolean().withDefault(const Constant(false))();
  DateTimeColumn get updatedAt => dateTime()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  TextColumn get syncedHash => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class StickyRows extends Table {
  @override
  String get tableName => 'stickies';

  TextColumn get id => text()();
  TextColumn get body => text().withDefault(const Constant(''))();
  TextColumn get color => text().withDefault(const Constant('yellow'))();
  TextColumn get projectId => text().nullable()();
  DateTimeColumn get due => dateTime().nullable()();
  IntColumn get position => integer().withDefault(const Constant(0))();
  TextColumn get noteId => text().nullable()();
  DateTimeColumn get updatedAt => dateTime()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  TextColumn get syncedHash => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Per-project todos; sync columns as for [NoteRows].
class TodoRows extends Table {
  @override
  String get tableName => 'todos';

  TextColumn get id => text()();
  TextColumn get projectId => text().nullable()();
  TextColumn get title => text().withDefault(const Constant(''))();
  BoolColumn get done => boolean().withDefault(const Constant(false))();
  DateTimeColumn get doneAt => dateTime().nullable()();
  DateTimeColumn get due => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  TextColumn get syncedHash => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// The bell: the last [kKeepNotifications] notifications, newest first.
/// [actionsJson] is `[{"id": …, "label": …}]`.
class NotificationRows extends Table {
  @override
  String get tableName => 'notifications';

  TextColumn get id => text()();
  TextColumn get category => text()();
  TextColumn get title => text()();
  TextColumn get body => text().withDefault(const Constant(''))();
  DateTimeColumn get at => dateTime()();
  BoolColumn get read => boolean().withDefault(const Constant(false))();
  TextColumn get actionsJson => text().withDefault(const Constant('[]'))();
  TextColumn get projectId => text().nullable()();
  TextColumn get subject => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Each project's pipeline settings (`PipelineProject`). Values use the
/// core model's names: [hostMode] is a `HostMode.name`, [provider] a
/// `CiProviderKind.name`, [overflowJson] an `OverflowPolicy.toJson()`.
/// Only enabled, private repos ever get WorkPulse runners.
@DataClassName('PipelineProjectRow')
class PipelineProjects extends Table {
  TextColumn get projectId => text()();

  /// `owner/name` of the repo whose workflows run.
  TextColumn get repo => text()();
  BoolColumn get enabled => boolean().withDefault(const Constant(false))();
  TextColumn get provider => text().withDefault(const Constant('githubActions'))();
  TextColumn get hostMode => text().withDefault(const Constant('pool'))();
  TextColumn get hostLabels => text().withDefault(const Constant('["wp-ci","wp-deploy"]'))();
  TextColumn get pinnedHostIds => text().withDefault(const Constant('[]'))();

  /// Null reads as the model's default (1).
  IntColumn get maxParallel => integer().nullable()();
  TextColumn get overflowJson => text().withDefault(const Constant('{"kind":"never"}'))();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {projectId};
}

/// Which vault entry feeds each variable of a project's local deploy
/// (`DeploySecretBinding`). Only the entry's id is stored, never a value.
/// [environment] is a `VaultEnv.name` (`staging` or `prod`).
@DataClassName('DeploySecretBindingRow')
class DeploySecretBindings extends Table {
  TextColumn get projectId => text()();
  TextColumn get environment => text()();
  TextColumn get envVar => text()();
  TextColumn get vaultEntryId => text()();

  @override
  Set<Column<Object>> get primaryKey => {projectId, environment, envVar};
}

/// Machines that run WorkPulse runners (`RunnerHost`), reached over SSH
/// through a server profile ([serverId], one host per profile). [labels] is
/// a JSON list of runner classes; [configJson] holds WorkPulse's side of the
/// host (`{"probe": RunnerHostProbe.toJson()}` from when it was added; the
/// agent config pushed later). [lastStatusJson] is the last `status.json`
/// read, so an offline host still shows when it was last seen.
@DataClassName('RunnerHostRow')
class RunnerHosts extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get serverId => text().unique().references(Servers, #id, onDelete: KeyAction.cascade)();
  TextColumn get labels => text().withDefault(const Constant('["wp-ci","wp-deploy"]'))();
  BoolColumn get enabled => boolean().withDefault(const Constant(true))();
  BoolColumn get draining => boolean().withDefault(const Constant(false))();
  TextColumn get configJson => text().withDefault(const Constant('{}'))();
  TextColumn get agentVersion => text().nullable()();
  DateTimeColumn get lastSeen => dateTime().nullable()();
  TextColumn get lastStatusJson => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Deploys run from this machine (`LocalDeployer`), each recorded as a
/// GitHub deployment. No secret values: the vault entries are injected into
/// the command's environment only. A `running` row left by a session that
/// ended mid-deploy is marked failed on the next start.
@DataClassName('LocalDeployRunRow')
@TableIndex(name: 'local_deploy_runs_project_started', columns: {#projectId, #startedAt})
class LocalDeployRuns extends Table {
  TextColumn get id => text()();
  TextColumn get projectId => text()();

  /// `owner/name`, to update the GitHub deployment after a restart.
  TextColumn get repo => text()();

  /// A `VaultEnv.name` (`staging` or `prod`).
  TextColumn get environment => text()();
  TextColumn get ref => text()();
  TextColumn get sha => text()();

  /// Null until GitHub has created the deployment.
  IntColumn get githubDeploymentId => integer().nullable()();

  /// A `LocalDeployStatus.name`.
  TextColumn get status => text()();
  IntColumn get exitCode => integer().nullable()();

  /// The temporary worktree the command ran in (removed when it ends).
  TextColumn get worktreePath => text().nullable()();
  DateTimeColumn get startedAt => dateTime()();
  DateTimeColumn get finishedAt => dateTime().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// The hosts a project with `HostMode.pinned` may run on.
@DataClassName('ProjectHostPinRow')
class ProjectHostPins extends Table {
  TextColumn get projectId => text()();
  TextColumn get hostId => text().references(RunnerHosts, #id, onDelete: KeyAction.cascade)();

  @override
  Set<Column<Object>> get primaryKey => {projectId, hostId};
}

// --- Agents (#94) -------------------------------------------------------------
// Rows keep the core model's JSON plus the columns queries filter on.

/// One `AgentRun` per row, saved after every engine transition.
@DataClassName('AgentRunRow')
@TableIndex(name: 'agent_runs_project_status', columns: {#projectId, #status})
class AgentRuns extends Table {
  TextColumn get id => text()();
  TextColumn get projectId => text()();

  /// An `AgentRunStatus.name`.
  TextColumn get status => text()();
  DateTimeColumn get updatedAt => dateTime()();

  /// `AgentRun.toJson()`.
  TextColumn get json => text()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// What a run streamed (`RunLogLine`), for the run drawer. Trimmed to
/// `kKeepRunLogLines` per run.
@DataClassName('AgentRunEventRow')
@TableIndex(name: 'agent_run_events_run', columns: {#runId, #id})
class AgentRunEvents extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get runId => text()();

  /// A `RunLogKind.name`.
  TextColumn get kind => text()();
  TextColumn get body => text()();
  DateTimeColumn get at => dateTime()();
}

/// Chat threads (`AgentThread`).
@DataClassName('AgentThreadRow')
class AgentThreads extends Table {
  TextColumn get id => text()();
  TextColumn get projectId => text()();

  /// A `ThreadKind.name`.
  TextColumn get kind => text()();
  TextColumn get title => text()();
  TextColumn get runId => text().nullable()();
  IntColumn get issueNumber => integer().nullable()();

  /// Role ids, JSON array.
  TextColumn get participantsJson => text().withDefault(const Constant('[]'))();
  BoolColumn get needsYou => boolean().withDefault(const Constant(false))();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Thread messages (`AgentMessage.toJson()`).
@DataClassName('AgentMessageRow')
@TableIndex(name: 'agent_messages_thread', columns: {#threadId, #createdAt})
class AgentMessages extends Table {
  TextColumn get id => text()();
  TextColumn get threadId => text().references(AgentThreads, #id, onDelete: KeyAction.cascade)();
  DateTimeColumn get createdAt => dateTime()();
  TextColumn get json => text()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Weighted tokens per run and local day, for the daily budget and the ledger.
@DataClassName('TokenLedgerRow')
@TableIndex(name: 'token_ledger_project_day', columns: {#projectId, #day})
class TokenLedger extends Table {
  @override
  String get tableName => 'token_ledger';

  TextColumn get runId => text()();
  TextColumn get projectId => text()();

  /// Local date, `yyyy-mm-dd`.
  TextColumn get day => text()();
  IntColumn get weighted => integer()();

  @override
  Set<Column<Object>> get primaryKey => {runId, day};
}

/// Lessons (`Lesson.toJson()`); the `lessons_fts` FTS5 table indexes their
/// rule and tags for BM25 search.
@DataClassName('LessonRow')
class Lessons extends Table {
  TextColumn get id => text()();
  TextColumn get projectId => text().nullable()();
  TextColumn get roleId => text().nullable()();

  /// A `LessonStatus.name`.
  TextColumn get status => text()();

  /// Lower-cased rule, to count a repeat as a hit.
  TextColumn get ruleKey => text()();
  TextColumn get json => text()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Lessons search index (rowid = the lesson row's rowid).
const kCreateLessonsFts =
    "CREATE VIRTUAL TABLE IF NOT EXISTS lessons_fts USING fts5(lesson_id UNINDEXED, rule, tags, tokenize = 'porter')";

/// How many local deploy runs are kept per project.
const kKeepLocalDeployRuns = 100;

/// How many notifications the bell keeps.
const kKeepNotifications = 200;

@DriftDatabase(
  tables: [
    Settings,
    RuntimeState,
    ApiCacheEntries,
    OutboxEntries,
    Servers,
    NoteRows,
    StickyRows,
    TodoRows,
    NotificationRows,
    ConfigSyncStates,
    PipelineProjects,
    DeploySecretBindings,
    RunnerHosts,
    ProjectHostPins,
    LocalDeployRuns,
    AgentRuns,
    AgentRunEvents,
    AgentThreads,
    AgentMessages,
    TokenLedger,
    Lessons,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  /// The on-disk database in the app support directory
  /// (`~/.local/share/<app id>/workpulse.sqlite` on Linux).
  factory AppDatabase.open() => AppDatabase(
    driftDatabase(
      name: 'workpulse',
      // One connection shared with the background check (another isolate).
      native: const DriftNativeOptions(
        databaseDirectory: getApplicationSupportDirectory,
        shareAcrossIsolates: true,
      ),
    ),
  );

  @override
  int get schemaVersion => 15;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await customStatement(kCreateLessonsFts);
    },
    // Runner hosts go with their server profile, pins with their host.
    beforeOpen: (_) async {
      await customStatement('PRAGMA foreign_keys = ON');
      // Another process (the background check started fresh) may hold a lock briefly.
      await customStatement('PRAGMA busy_timeout = 5000');
    },
    onUpgrade: (m, from, to) async {
      // One step per schema version; never drop user data.
      if (from < 2) await m.createTable(apiCacheEntries);
      if (from < 3) await m.createTable(outboxEntries);
      if (from < 4) await m.createTable(servers);
      if (from < 5) {
        await m.createTable(noteRows);
        await m.createTable(stickyRows);
      }
      if (from < 6) await m.createTable(notificationRows);
      // v4–6 created `servers` without it.
      if (from >= 4 && from < 7) await m.addColumn(servers, servers.startupCommand);
      if (from < 8) await m.createTable(pipelineProjects);
      // v2–8 created `api_cache_entries` without it.
      if (from >= 2 && from < 9) await m.addColumn(apiCacheEntries, apiCacheEntries.etag);
      if (from < 10) await m.createTable(deploySecretBindings);
      if (from < 11) {
        await m.createTable(runnerHosts);
        await m.createTable(projectHostPins);
      }
      if (from < 12) {
        await m.createTable(localDeployRuns);
        await m.createIndex(localDeployRunsProjectStarted);
      }
      if (from < 13) {
        for (final t in <TableInfo<Table, Object?>>[
          agentRuns,
          agentRunEvents,
          agentThreads,
          agentMessages,
          tokenLedger,
          lessons,
        ]) {
          await m.createTable(t);
        }
        for (final i in [
          agentRunsProjectStatus,
          agentRunEventsRun,
          agentMessagesThread,
          tokenLedgerProjectDay,
        ]) {
          await customStatement(
            i.createStatementsByDialect.values.first.replaceFirst(
              'CREATE INDEX ',
              'CREATE INDEX IF NOT EXISTS ',
            ),
          );
        }
        await customStatement(kCreateLessonsFts);
      }
      if (from < 14) await m.createTable(todoRows);
      if (from < 15) await m.createTable(configSyncStates);
    },
  );

  Future<String?> getSetting(String key) async =>
      (await (select(settings)..where((s) => s.key.equals(key))).getSingleOrNull())?.value;

  Stream<String?> watchSetting(String key) =>
      (select(settings)..where((s) => s.key.equals(key))).watchSingleOrNull().map((r) => r?.value);

  Future<void> setSetting(String key, String value) =>
      into(settings).insertOnConflictUpdate(SettingsCompanion.insert(key: key, value: value));

  Future<void> deleteSetting(String key) => (delete(settings)..where((s) => s.key.equals(key))).go();

  Future<String?> getRuntime(String key) async =>
      (await (select(runtimeState)..where((s) => s.key.equals(key))).getSingleOrNull())?.value;

  Future<void> setRuntime(String key, String value) =>
      into(runtimeState).insertOnConflictUpdate(RuntimeStateCompanion.insert(key: key, value: value));

  Future<void> clearRuntime(String key) => (delete(runtimeState)..where((s) => s.key.equals(key))).go();

  Future<String?> getCache(String key) async =>
      (await (select(apiCacheEntries)..where((c) => c.key.equals(key))).getSingleOrNull())?.json;

  Future<void> setCache(String key, String json, {String? etag}) => into(apiCacheEntries)
      .insertOnConflictUpdate(
        ApiCacheEntriesCompanion.insert(key: key, json: json, fetchedAt: DateTime.now(), etag: Value(etag)),
      );

  /// A cached REST response with its `ETag` (null when it had none).
  Future<({String json, String? etag})?> getCacheEntry(String key) async {
    final row = await (select(apiCacheEntries)..where((c) => c.key.equals(key))).getSingleOrNull();
    return row == null ? null : (json: row.json, etag: row.etag);
  }
}
