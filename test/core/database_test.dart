import 'dart:io';

import 'package:drift/drift.dart' show Variable, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/db/database.dart';
import 'package:workpulse/core/github/api_cache.dart';
import 'package:workpulse/core/sync/db_outbox_store.dart';
import 'package:workpulse/features/deployments/data/db_deploy_secret_binding_store.dart';
import 'package:workpulse/features/deployments/data/db_pipeline_project_store.dart';
import 'package:workpulse/features/notes/data/drift_notes_repo.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('settings round-trip and overwrite', () async {
    expect(await db.getSetting('pulls.filter'), isNull);
    await db.setSetting('pulls.filter', '{"states":["open"]}');
    expect(await db.getSetting('pulls.filter'), '{"states":["open"]}');
    await db.setSetting('pulls.filter', '{"states":["all"]}');
    expect(await db.getSetting('pulls.filter'), '{"states":["all"]}');
    await db.deleteSetting('pulls.filter');
    expect(await db.getSetting('pulls.filter'), isNull);
  });

  test('watchSetting emits changes', () async {
    final values = db.watchSetting('theme').take(2).toList();
    await Future<void>.delayed(Duration.zero);
    await db.setSetting('theme', 'dark');
    expect(await values, [null, 'dark']);
  });

  test('runtime state supports switch_in_progress recovery markers', () async {
    await db.setRuntime('switch_in_progress', 'nestofar->core-be');
    expect(await db.getRuntime('switch_in_progress'), 'nestofar->core-be');
    await db.clearRuntime('switch_in_progress');
    expect(await db.getRuntime('switch_in_progress'), isNull);
  });

  test('outbox rows round-trip, oldest first, and leave on remove', () async {
    final store = DbOutboxStore(db);
    final t = DateTime.utc(2026, 11, 29, 10);
    OutboxOp op(String id, DateTime at) => OutboxOp(
      id: id,
      type: OutboxOpType.moveItem,
      payload: const {'projectId': 'p', 'itemId': 'i', 'statusOptionId': 'done'},
      createdAt: at,
      nextTryAt: at,
    );
    await store.put(op('b', t.add(const Duration(seconds: 1))));
    await store.put(op('a', t));
    await store.put(
      op(
        'b',
        t.add(const Duration(seconds: 1)),
      ).copyWith(attempts: 3, lastError: 'offline', lastErrorKind: OutboxErrorKind.offline),
    );
    final all = await store.all();
    expect(all.map((o) => o.id), ['a', 'b']);
    expect(all[1].attempts, 3);
    expect(all[1].lastErrorKind, OutboxErrorKind.offline);
    expect(all[1].payload['statusOptionId'], 'done');
    await store.remove('a');
    expect((await store.all()).map((o) => o.id), ['b']);
  });

  group('pipeline_projects', () {
    test('a v7 database gains the table on upgrade and keeps its data', () async {
      final dir = await Directory.systemTemp.createTemp('wp-db-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/workpulse.sqlite');
      // The same file is opened twice on purpose (once as v7, then upgraded).
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = false);

      // Build what a v7 install has on disk: everything but pipeline_projects.
      final v7 = AppDatabase(NativeDatabase(file));
      await v7.setSetting('theme', 'dark');
      await v7.customStatement('DROP TABLE pipeline_projects');
      await v7.customStatement('DROP TABLE deploy_secret_bindings');
      await v7.customStatement('ALTER TABLE api_cache_entries DROP COLUMN etag');
      await v7.customStatement('DROP TABLE local_deploy_runs');
      await v7.customStatement('PRAGMA user_version = 7');
      await v7.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await db.getSetting('theme'), 'dark');
      final version = await db.customSelect('PRAGMA user_version').getSingle();
      expect(version.data.values.single, db.schemaVersion);
      final store = DbPipelineProjectStore(db);
      expect(await store.watch().first, isEmpty);

      // Defaults use the core model's names.
      await db.customInsert(
        'INSERT INTO pipeline_projects (project_id, repo, created_at) VALUES (?, ?, ?)',
        variables: [const Variable('amip'), const Variable('alfinjiji/amip'), Variable(DateTime.utc(2026))],
        updates: {db.pipelineProjects},
      );
      final p = (await store.watch().first).single;
      expect(p.enabled, isFalse);
      expect(p.provider, CiProviderKind.githubActions);
      expect(p.hostMode, HostMode.pool);
      expect(p.hostLabels, const PipelineProject(projectId: 'x', repo: RepoRef('a', 'x')).hostLabels);
      expect(p.pinnedHostIds, isEmpty);
      expect(p.maxParallel, 1);
      expect(p.overflow, const OverflowPolicy.never());
    });

    test('store round-trips, replaces and deletes', () async {
      var now = DateTime.utc(2026, 12, 1);
      final store = DbPipelineProjectStore(db, clock: () => now);
      for (final p in Seed.pipelineProjects) {
        expect(await store.save(p), isA<Ok<Object?, AppFailure>>());
        now = now.add(const Duration(minutes: 1));
      }
      final saved = await store.watch().first;
      // Pins live in project_host_pins, which only takes hosts in runner_hosts (none here).
      expect(
        [for (final p in saved) p.toJson()],
        [for (final p in Seed.pipelineProjects) p.copyWith(pinnedHostIds: const []).toJson()],
      );

      final first = Seed.pipelineProjects.first;
      await store.save(first.copyWith(enabled: false));
      final after = await store.watch().first;
      expect(after.first.projectId, first.projectId, reason: 'replacing keeps created_at (and the order)');
      expect(after.first.enabled, isFalse);

      expect(await store.save(first.copyWith(maxParallel: 0)), isA<Err<Object?, AppFailure>>());
      expect(await store.delete(first.projectId), isA<Ok<Object?, AppFailure>>());
      expect(await store.delete(first.projectId), isA<Err<Object?, AppFailure>>());
      expect((await store.watch().first).map((p) => p.projectId), isNot(contains(first.projectId)));
    });
  });

  group('api cache ETags', () {
    test('a v8 database gains the etag column on upgrade and keeps its cache', () async {
      final dir = await Directory.systemTemp.createTemp('wp-db-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/workpulse.sqlite');
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = false);

      // What a v8 install has on disk: api_cache_entries without etag.
      final v8 = AppDatabase(NativeDatabase(file));
      await v8.customStatement('DROP TABLE api_cache_entries');
      await v8.customStatement(
        'CREATE TABLE api_cache_entries (key TEXT NOT NULL PRIMARY KEY, json TEXT NOT NULL, fetched_at INTEGER NOT NULL)',
      );
      await v8.customStatement(
        "INSERT INTO api_cache_entries (key, json, fetched_at) VALUES ('board:p', '{\"a\":1}', 0)",
      );
      await v8.customStatement('DROP TABLE deploy_secret_bindings');
      await v8.customStatement('DROP TABLE local_deploy_runs');
      await v8.customStatement('PRAGMA user_version = 8');
      await v8.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      final version = await db.customSelect('PRAGMA user_version').getSingle();
      expect(version.data.values.single, db.schemaVersion);
      final cache = DbApiCache(db);
      expect(await cache.read('board:p'), {'a': 1});
      expect(await cache.readResponse('board:p'), isNull, reason: 'no ETag: not a conditional entry');
    });

    test('REST responses round-trip with their ETag (lists too)', () async {
      final cache = DbApiCache(db);
      await cache.writeResponse('rest:/x', (body: [1, 2], etag: 'W/"e1"'));
      final r = await cache.readResponse('rest:/x');
      expect(r?.body, [1, 2]);
      expect(r?.etag, 'W/"e1"');
    });
  });

  group('deploy_secret_bindings', () {
    test('a v9 database gains the table on upgrade and keeps its data', () async {
      final dir = await Directory.systemTemp.createTemp('wp-db-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/workpulse.sqlite');
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = false);

      // Build what a v9 install has on disk: everything but deploy_secret_bindings.
      final v9 = AppDatabase(NativeDatabase(file));
      await v9.setSetting('theme', 'dark');
      await DbPipelineProjectStore(v9).save(Seed.pipelineProjects.first);
      await v9.customStatement('DROP TABLE deploy_secret_bindings');
      await v9.customStatement('DROP TABLE local_deploy_runs');
      await v9.customStatement('PRAGMA user_version = 9');
      await v9.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await db.getSetting('theme'), 'dark');
      expect(
        (await DbPipelineProjectStore(db).watch().first).single.projectId,
        Seed.pipelineProjects.first.projectId,
      );
      final version = await db.customSelect('PRAGMA user_version').getSingle();
      expect(version.data.values.single, db.schemaVersion);
      final store = DbDeploySecretBindingStore(db);
      expect(await store.watch('nestofar').first, isEmpty);
      await store.bind(Seed.deploySecretBindings.first);
      expect(await store.watch('nestofar').first, [Seed.deploySecretBindings.first]);
    });

    test('store binds, replaces per project/environment/variable and unbinds', () async {
      final store = DbDeploySecretBindingStore(db);
      DeploySecretBinding b(VaultEnv env, String name, String id, {String project = 'p'}) =>
          DeploySecretBinding(projectId: project, environment: env, envVar: name, vaultEntryId: id);
      await store.bind(b(VaultEnv.prod, 'B_KEY', 'e1'));
      await store.bind(b(VaultEnv.prod, 'A_KEY', 'e2'));
      await store.bind(b(VaultEnv.staging, 'A_KEY', 'e3'));
      await store.bind(b(VaultEnv.prod, 'A_KEY', 'e4'));
      await store.bind(b(VaultEnv.prod, 'A_KEY', 'other', project: 'q'));
      expect(await store.watch('p').first, [
        b(VaultEnv.prod, 'A_KEY', 'e4'),
        b(VaultEnv.staging, 'A_KEY', 'e3'),
        b(VaultEnv.prod, 'B_KEY', 'e1'),
      ]);

      expect(await store.bind(b(VaultEnv.dev, 'A_KEY', 'x')), isA<Err<void, AppFailure>>());
      expect(await store.bind(b(VaultEnv.prod, 'bad-name', 'x')), isA<Err<void, AppFailure>>());

      await store.unbind('p', VaultEnv.prod, 'A_KEY');
      expect(await store.watch('p').first, [
        b(VaultEnv.staging, 'A_KEY', 'e3'),
        b(VaultEnv.prod, 'B_KEY', 'e1'),
      ]);
      expect((await store.watch('q').first).single.vaultEntryId, 'other');

      // Only the entry id is stored.
      final cols = await db.customSelect('PRAGMA table_info(deploy_secret_bindings)').get();
      expect(cols.map((c) => c.data['name']), ['project_id', 'environment', 'env_var', 'vault_entry_id']);
    });
  });

  group('runner_hosts', () {
    test('a v10 database gains runner_hosts and project_host_pins on upgrade and keeps its data', () async {
      final dir = await Directory.systemTemp.createTemp('wp-db-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/workpulse.sqlite');
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = false);

      // Build what a v10 install has on disk: everything but the two new tables.
      final v10 = AppDatabase(NativeDatabase(file));
      await v10.setSetting('theme', 'dark');
      await DbDeploySecretBindingStore(v10).bind(Seed.deploySecretBindings.first);
      await v10.customStatement('DROP TABLE project_host_pins');
      await v10.customStatement('DROP TABLE runner_hosts');
      await v10.customStatement('DROP TABLE local_deploy_runs');
      await v10.customStatement('PRAGMA user_version = 10');
      await v10.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await db.getSetting('theme'), 'dark');
      expect(await DbDeploySecretBindingStore(db).watch('nestofar').first, [Seed.deploySecretBindings.first]);
      final version = await db.customSelect('PRAGMA user_version').getSingle();
      expect(version.data.values.single, db.schemaVersion);

      final cols = await db.customSelect('PRAGMA table_info(runner_hosts)').get();
      expect(cols.map((c) => c.data['name']), [
        'id',
        'name',
        'server_id',
        'labels',
        'enabled',
        'draining',
        'config_json',
        'agent_version',
        'last_seen',
        'last_status_json',
        'created_at',
      ]);
      final pins = await db.customSelect('PRAGMA table_info(project_host_pins)').get();
      expect(pins.map((c) => c.data['name']), ['project_id', 'host_id']);

      await db
          .into(db.servers)
          .insert(
            ServersCompanion.insert(
              id: 'srv',
              projectId: 'p',
              name: 'home',
              env: 'staging',
              host: 'home.lan',
              user: 'me',
              authKind: 'key',
              vaultRef: 'v',
            ),
          );
      final at = DateTime.utc(2026, 12, 9);
      await db
          .into(db.runnerHosts)
          .insert(RunnerHostsCompanion.insert(id: 'h', name: 'Home', serverId: 'srv', createdAt: at));
      final row = await db.select(db.runnerHosts).getSingle();
      expect(
        (row.labels, row.enabled, row.draining, row.configJson),
        ('["wp-ci","wp-deploy"]', true, false, '{}'),
      );
      // One host per server profile.
      await expectLater(
        db
            .into(db.runnerHosts)
            .insert(RunnerHostsCompanion.insert(id: 'h2', name: 'X', serverId: 'srv', createdAt: at)),
        throwsA(isA<SqliteException>()),
      );
    });
  });

  group('local_deploy_runs', () {
    test('a v11 database gains the table and its index on upgrade and keeps its data', () async {
      final dir = await Directory.systemTemp.createTemp('wp-db-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/workpulse.sqlite');
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = false);

      // Build what a v11 install has on disk: everything but local_deploy_runs.
      final v11 = AppDatabase(NativeDatabase(file));
      await v11.setSetting('theme', 'dark');
      await DbDeploySecretBindingStore(v11).bind(Seed.deploySecretBindings.first);
      await v11.customStatement('DROP TABLE local_deploy_runs');
      await v11.customStatement('PRAGMA user_version = 11');
      await v11.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await db.getSetting('theme'), 'dark');
      expect(await DbDeploySecretBindingStore(db).watch('nestofar').first, [Seed.deploySecretBindings.first]);
      final version = await db.customSelect('PRAGMA user_version').getSingle();
      expect(version.data.values.single, db.schemaVersion);
      final index = await db
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'index' AND tbl_name = 'local_deploy_runs'",
          )
          .get();
      expect(index.map((r) => r.data['name']), contains('local_deploy_runs_project_started'));

      await db
          .into(db.localDeployRuns)
          .insert(
            LocalDeployRunsCompanion.insert(
              id: 'r1',
              projectId: 'nestofar',
              repo: 'alfinjiji/nestofar',
              environment: 'staging',
              ref: 'main',
              sha: 'abc',
              status: 'running',
              startedAt: DateTime.utc(2026, 12),
            ),
          );
      expect((await db.select(db.localDeployRuns).get()).single.status, 'running');
      // No column for secret values.
      final cols = await db.customSelect('PRAGMA table_info(local_deploy_runs)').get();
      expect(cols.map((c) => c.data['name']), [
        'id',
        'project_id',
        'repo',
        'environment',
        'ref',
        'sha',
        'github_deployment_id',
        'status',
        'exit_code',
        'worktree_path',
        'started_at',
        'finished_at',
      ]);
    });
  });

  test('a v13 database gains the todos table on upgrade and keeps its rows', () async {
    final dir = await Directory.systemTemp.createTemp('wp-db-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/workpulse.sqlite');
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    addTearDown(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = false);

    // What a v13 install has on disk: everything but todos.
    final v13 = AppDatabase(NativeDatabase(file));
    await v13.setSetting('theme', 'dark');
    final notes = DriftNotesRepo(v13);
    await notes.upsertNote(Note(id: 'n1', title: 'Kept', body: 'b', updatedAt: DateTime(2026)));
    await notes.upsertSticky(Sticky(id: 's1', text: 'Kept too', position: 0, updatedAt: DateTime(2026)));
    notes.dispose();
    await v13.customStatement('DROP TABLE todos');
    await v13.customStatement('PRAGMA user_version = 13');
    await v13.close();

    final db = AppDatabase(NativeDatabase(file));
    addTearDown(db.close);
    final repo = DriftNotesRepo(db);
    addTearDown(repo.dispose);
    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.data.values.single, db.schemaVersion);
    expect(await db.getSetting('theme'), 'dark');
    expect((await repo.watchNotes().first).single.title, 'Kept');
    expect((await repo.watchStickies().first).single.text, 'Kept too');
    expect(await repo.watchTodos().first, isEmpty);
  });

  test('todos: add, complete, delete and sync through the drift adapter', () async {
    var now = DateTime.utc(2026, 12, 12, 10);
    final repo = DriftNotesRepo(db, clock: () => now);
    addTearDown(repo.dispose);
    var changes = 0;
    repo.changes.listen((_) => changes++);
    final added = await repo.upsertTodo(
      Todo(
        id: 'todo-1',
        title: ' Ship\nit ',
        projectId: 'nestofar',
        due: DateTime(2026, 12, 24),
        createdAt: now,
        updatedAt: now,
      ),
    );
    var read = (await repo.watchTodos().first).single;
    expect((read.title, read.projectId, read.due), ('Ship\nit', 'nestofar', DateTime(2026, 12, 24)));
    await repo.upsertTodo(added.completed(true, now));
    expect((await repo.watchTodos().first).single.done, isTrue);

    // What sync writes back reads the same as what it read.
    final local = (await repo.todos()).single;
    await repo.apply(
      notes: const [],
      stickies: const [],
      todos: [local.record],
      readHashes: {'todo-1': local.record.hash},
    );
    final synced = (await repo.todos()).single;
    expect(synced.changedSinceSync, isFalse);

    now = now.add(const Duration(minutes: 1));
    await repo.deleteTodo('todo-1');
    expect(await repo.watchTodos().first, isEmpty);
    expect((await repo.todos()).single.record.deleted, isTrue);
    await repo.apply(
      notes: const [],
      stickies: const [],
      todos: [SyncRecord(id: 'todo-2', updatedAt: now, data: SyncRecord.fromTodo(added).data)],
      readHashes: const {},
    );
    read = (await repo.watchTodos().first).single;
    expect((read.id, read.title), ('todo-2', 'Ship\nit'));
    await pumpEventQueue();
    expect(changes, 3, reason: 'local edits announce themselves; sync writes do not');
  });
}
