import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workpulse/core/db/database.dart';
import 'package:workpulse/core/github/github_client.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/router/router.dart';
import 'package:workpulse/core/router/routes.dart';
import 'package:workpulse/core/settings_store.dart';
import 'package:workpulse/core/sync/drift_config_state.dart';
import 'package:workpulse/features/deployments/data/db_pipeline_project_store.dart';
import 'package:workpulse/features/projects/data/github_project_registry.dart';
import 'package:workpulse/features/servers/data/db_server_repo.dart';
import 'package:workpulse/features/vault/presentation/vault_controller.dart';
import 'package:workpulse/features/servers/data/ssh_key_scanner.dart';
import 'package:workpulse/features/settings/data/config_sync_scheduler.dart';
import 'package:workpulse/features/settings/data/drift_config_sync.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../helpers/pump_app.dart';

class MemoryRemote implements ConfigSyncRemote {
  String? text;
  void Function()? onRead;

  @override
  Future<String?> read() async {
    onRead?.call();
    onRead = null;
    return text;
  }

  @override
  Future<void> write(String body) async => text = body;
}

/// One machine: its database, the real stores and the sync adapter.
class Device {
  Device(this.backupDir, DateTime Function() clock, MemoryRemote remote, VaultRepo vault)
    : db = AppDatabase(NativeDatabase.memory()) {
    state = DriftConfigState(db, clock: clock);
    servers = DbServerRepo(db, SshKeyScanner(sshDir: ''), changes: state);
    pipelines = DbPipelineProjectStore(db, clock: clock, changes: state);
    registry = GitHubProjectRegistry(
      DbSettingsStore(db),
      GitHubClient(http: MockClient((_) async => throw 'offline'), token: () async => 't'),
      changes: state,
    );
    local = DriftConfigSyncLocal(db, state, registry, backupDir: () async => backupDir, clock: clock);
    sync = ConfigSync(local, remote, vault, clock: clock);
  }

  final Directory backupDir;
  final AppDatabase db;
  late final DriftConfigState state;
  late final DbServerRepo servers;
  late final DbPipelineProjectStore pipelines;
  late final GitHubProjectRegistry registry;
  late final DriftConfigSyncLocal local;
  late final ConfigSync sync;

  Future<List<ServerProfile>> get profiles => servers.watchServers().first;
  Future<List<PipelineProject>> get projects => pipelines.watch().first;
  Future<List<String>> get repos async => [for (final r in await registry.linked()) r.fullName];

  Future<void> addRunnerHost(String serverId) => db
      .into(db.runnerHosts)
      .insert(
        RunnerHostsCompanion.insert(
          id: 'host-$serverId',
          name: 'box',
          serverId: serverId,
          createdAt: DateTime(2026),
        ),
      );

  Future<List<String>> get hostIds async => [for (final h in await db.select(db.runnerHosts).get()) h.id];
}

ServerProfile profile(String id, {String name = 'web', String host = 'h.example'}) => ServerProfile(
  id: id,
  projectId: 'app',
  name: name,
  env: VaultEnv.prod,
  host: host,
  user: 'deploy',
  authKind: SshAuthKind.key,
  vaultRef: 'app/abc',
  hostKeyFingerprint: 'SHA256:pinned',
);

const pipeline = PipelineProject(
  projectId: 'app',
  repo: RepoRef('me', 'app'),
  enabled: true,
  hostMode: HostMode.pinned,
  pinnedHostIds: ['host-s1'],
);

void main() {
  late Directory dir;
  late MemoryRemote remote;
  late EncryptedVaultRepo vault;
  late Device a, b;
  var clock = DateTime.utc(2026, 12, 1, 9);
  DateTime now() => clock;
  void tick() => clock = clock.add(const Duration(minutes: 1));

  setUp(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    dir = await Directory.systemTemp.createTemp('wp-config-');
    remote = MemoryRemote();
    vault = EncryptedVaultRepo(
      MemoryVaultStore(),
      newKdf: () => KdfParams(salt: randomBytes(16), memoryKiB: 64, iterations: 1),
    );
    await vault.create('a passphrase');
    a = Device(dir, now, remote, vault);
    b = Device(dir, now, remote, vault);
  });

  tearDown(() async {
    await a.db.close();
    await b.db.close();
    await dir.delete(recursive: true);
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = false;
  });

  Future<void> syncBoth() async {
    tick();
    expect(await a.sync.sync(), isA<ConfigSynced>());
    expect(await b.sync.sync(), isA<ConfigSynced>());
    expect(await a.sync.sync(), isA<ConfigSynced>());
  }

  group('local edits are recorded', () {
    Future<Map<String, (int, bool)>> rows() async => {
      for (final r in await a.state.rows()) '${r.type}/${r.key}': (r.updatedAtMs, r.deleted),
    };

    test('only real changes, and deletes as tombstones', () async {
      await a.servers.save(profile('s1'));
      final first = await rows();
      expect(first.keys, ['server/s1']);
      tick();
      await a.servers.save(profile('s1'));
      expect(await rows(), first);
      await a.servers.delete('s1');
      expect((await rows())['server/s1']!.$2, isTrue);
      await a.servers.delete('never-existed');
      expect(await rows(), hasLength(1));
    });

    test('an edit is stamped later than the version it was made from', () async {
      final ahead = clock.add(const Duration(days: 1)).millisecondsSinceEpoch;
      await a.state.put(ConfigKind.server, 's1', updatedAtMs: ahead, syncedHash: null);
      await a.servers.save(profile('s1'));
      expect((await rows())['server/s1']!.$1, ahead + 1);
    });

    test('pinned hosts alone are not a synced change', () async {
      await a.servers.save(profile('s1'));
      await a.addRunnerHost('s1');
      await a.pipelines.save(pipeline);
      final first = (await rows())['pipeline/app'];
      tick();
      await a.pipelines.save(pipeline.copyWith(pinnedHostIds: const []));
      expect((await rows())['pipeline/app'], first);
      await a.pipelines.delete('app');
      expect((await rows())['pipeline/app']!.$2, isTrue);
    });

    test('unlinking a repo records that repo only', () async {
      for (final name in ['x', 'y', 'z']) {
        await a.registry.link(LinkedRepo(owner: 'me', name: name));
      }
      final before = await rows();
      tick();
      await a.registry.unlink('me/y');
      final after = await rows();
      expect(after['repo/me/x'], before['repo/me/x']);
      expect(after['repo/me/z'], before['repo/me/z']);
      expect(after['repo/me/y']!.$2, isTrue);
    });
  });

  test('servers, repos and pipeline settings reach the other machine', () async {
    await a.servers.save(profile('s1'));
    await a.registry.link(const LinkedRepo(owner: 'me', name: 'app', boardId: 'B'));
    await a.registry.link(const LinkedRepo(owner: 'me', name: 'site'));
    await a.registry.rename('site', 'Website');
    await a.pipelines.save(pipeline.copyWith(hostMode: HostMode.pool, pinnedHostIds: const []));
    final seen = <List<Project>>[];
    final sub = b.registry.watchProjects().listen(seen.add);
    addTearDown(sub.cancel);
    await syncBoth();

    final server = (await b.profiles).single;
    expect((server.name, server.hostKeyFingerprint), ('web', 'SHA256:pinned'));
    expect(await b.repos, ['me/app', 'me/site']);
    expect((await b.projects).single.enabled, isTrue);
    expect(seen.last.map((p) => p.name), ['app', 'Website']);
    // Applying is not an edit: nothing is left waiting.
    expect((await b.local.read()).values.expand((l) => l).where((i) => i.pending), isEmpty);

    tick();
    await b.servers.delete('s1');
    await b.registry.unlink('me/app');
    await syncBoth();
    expect(await a.profiles, isEmpty);
    expect(await a.repos, ['me/site']);
  });

  test('each machine keeps its own pinned hosts', () async {
    await a.servers.save(profile('s1'));
    await a.addRunnerHost('s1');
    await a.pipelines.save(pipeline);
    await syncBoth();
    expect((await b.projects).single.pinnedHostIds, isEmpty);

    tick();
    await b.pipelines.save((await b.projects).single.copyWith(maxParallel: 3));
    await syncBoth();
    final mine = (await a.projects).single;
    expect(mine.maxParallel, 3);
    expect(mine.pinnedHostIds, ['host-s1']);
  });

  test('a delete elsewhere never takes a runner host with it', () async {
    await a.servers.save(profile('s1'));
    await syncBoth();
    await b.addRunnerHost('s1');
    tick();
    await a.servers.delete('s1');
    await syncBoth();
    expect((await b.profiles).single.id, 's1');
    expect(await b.hostIds, ['host-s1']);
    // Kept here only: it does not come back on the other machine.
    await syncBoth();
    expect(await a.profiles, isEmpty);
    expect((await b.profiles).single.id, 's1');
  });

  test('an edit made while syncing is kept for the next sync', () async {
    await a.servers.save(profile('s1'));
    await syncBoth();
    tick();
    await a.servers.save(profile('s1', name: 'from A'));
    await a.sync.sync();
    tick();
    // B reads its own settings after this; edit between read and apply.
    final local = b.local;
    final read = await local.read();
    await b.servers.save(profile('s1', name: 'typed during sync'));
    await local.apply({
      ConfigKind.server: [
        SyncRecord(
          id: 's1',
          updatedAt: clock,
          data: DriftConfigSyncLocal.serverData(profile('s1', name: 'from A')),
        ),
      ],
    }, read: read);
    expect((await b.profiles).single.name, 'typed during sync');
  });

  test('the first sync keeps a copy of what was here', () async {
    await a.servers.save(profile('s1'));
    await syncBoth();
    final copies = Directory('${dir.path}/config-backups').listSync().whereType<File>().toList();
    expect(copies, isNotEmpty);
    expect(copies.first.readAsStringSync(), contains('h.example'));
  });

  test('a v14 database gains config_sync_state and keeps its servers', () async {
    final file = File('${dir.path}/workpulse.sqlite');
    final v14 = AppDatabase(NativeDatabase(file));
    await DbServerRepo(v14, SshKeyScanner(sshDir: '')).save(profile('s1'));
    await v14.customStatement('DROP TABLE config_sync_state');
    await v14.customStatement('PRAGMA user_version = 14');
    await v14.close();

    var db = AppDatabase(NativeDatabase(file));
    expect(await db.select(db.configSyncStates).get(), isEmpty);
    expect((await db.select(db.servers).get()).single.id, 's1');
    // An older build (schema 14) opening it, then this one again.
    await db.customStatement('PRAGMA user_version = 14');
    await db.close();
    db = AppDatabase(NativeDatabase(file));
    addTearDown(() => db.close());
    expect((await db.select(db.servers).get()).single.id, 's1');
  });

  test('the scheduler syncs on unlock, after edits and on a timer', () {
    fakeAsync((async) {
      final edits = StreamController<void>.broadcast();
      final unlocked = StreamController<bool>.broadcast();
      final sync = _CountingSync();
      final scheduler = ConfigSyncScheduler(sync, localChanges: edits.stream, vaultUnlocked: unlocked.stream);

      unlocked.add(true);
      async.flushMicrotasks();
      expect(sync.runs, 1);

      edits
        ..add(null)
        ..add(null);
      async.elapse(const Duration(seconds: 6));
      expect(sync.runs, 2);

      async.elapse(const Duration(minutes: 5));
      expect(sync.runs, 3);

      // A change during a sync gets one more pass.
      sync.hold = Completer();
      unawaited(scheduler.syncNow());
      unawaited(scheduler.syncNow());
      sync.hold!.complete();
      sync.hold = null;
      async.flushMicrotasks();
      expect(sync.runs, 5);
      scheduler.dispose();
    });
  });

  test('a file switch forgets deletions and synced versions, not edit times', () async {
    await a.state.put(ConfigKind.repo, 'me/x', updatedAtMs: 5, syncedHash: 'h', localOnly: true);
    await a.state.put(ConfigKind.repo, 'me/gone', updatedAtMs: 6, syncedHash: 'h', deleted: true);
    await a.local.setSyncedFile('one');
    await a.local.setSyncedFile('two');
    expect(await a.local.syncedFile(), 'two');

    await a.local.forgetSyncState();
    expect(await a.local.syncedFile(), isNull);
    final row = (await a.state.rows()).single;
    expect(row.key, 'me/x');
    expect(row.updatedAtMs, 5);
    expect(row.syncedHash, isNull);
    expect(row.localOnly, isTrue);
  });

  test('two machines set up before sync keep everything from both', () async {
    // Written without change tracking, as before this release.
    Future<void> before(Device d, String id, String host, String repo) async {
      await DbServerRepo(d.db, SshKeyScanner(sshDir: '')).save(profile(id, host: host));
      await DbPipelineProjectStore(d.db)
          .save(PipelineProject(projectId: repo, repo: RepoRef('me', repo), enabled: true));
      await d.db
          .into(d.db.settings)
          .insert(
            SettingsCompanion.insert(
              key: GitHubProjectRegistry.key,
              value: jsonEncode([LinkedRepo(owner: 'me', name: repo).toJson()]),
            ),
          );
    }

    await before(a, 's1', 'a.example', 'one');
    await before(b, 's2', 'b.example', 'two');
    await syncBoth();
    for (final d in [a, b]) {
      expect((await d.profiles).map((s) => s.id), unorderedEquals(['s1', 's2']));
      expect((await d.projects).map((p) => p.projectId), unorderedEquals(['one', 'two']));
      expect(await d.repos, unorderedEquals(['me/one', 'me/two']));
    }
  });

  test('a server kept for its runner host stays after the host is removed', () async {
    await a.servers.save(profile('s1'));
    await syncBoth();
    await b.addRunnerHost('s1');
    tick();
    await a.servers.delete('s1');
    await syncBoth();
    await b.db.delete(b.db.runnerHosts).go();
    await syncBoth();
    expect((await b.profiles).single.id, 's1');
  });

  test('grouping leaves the other repos untouched', () async {
    for (final name in ['w', 'x', 'y', 'z']) {
      await a.registry.link(LinkedRepo(owner: 'me', name: name));
    }
    await a.registry.unlink('me/x');
    Future<Map<String, int>> times() async => {for (final r in await a.state.rows()) r.key: r.updatedAtMs};
    final before = await times();
    tick();
    await a.registry.setGroup(['w', 'z'], 'Both');
    final after = await times();
    expect(after['me/y'], before['me/y']);
    expect(await a.repos, ['me/w', 'me/z', 'me/y']);
  });

  test('an unlink while sync is applying is not undone', () async {
    await a.registry.link(const LinkedRepo(owner: 'me', name: 'app'));
    await syncBoth();
    final read = await b.local.read();
    final theirs = [for (final i in read[ConfigKind.repo]!) i.record];
    final unlinking = b.registry.unlink('me/app');
    final applying = b.local.apply({ConfigKind.repo: theirs}, read: read);
    await Future.wait([unlinking, applying]);
    expect(await b.repos, isEmpty);
    expect((await b.state.row(ConfigKind.repo, 'me/app'))!.deleted, isTrue);
  });

  test('the read after a write does not wait for Drive to list the file', () async {
    var lists = 0;
    final drive = DriveConfigRemote(
      () async => MockClient((req) async {
        if (req.method == 'POST') return http.Response('{"id":"f1"}', 200);
        if (req.url.path.endsWith('/files/f1')) return http.Response('body', 200);
        lists++;
        return http.Response('{"files":[]}', 200); // not listed yet
      }),
    );
    expect(await drive.read(), isNull);
    await drive.write('body');
    final listsBefore = lists;
    expect(await drive.read(), 'body');
    expect(lists, listsBefore);
  });

  group('Settings shows where sync stands', () {
    Future<void> open(WidgetTester tester, ConfigSyncStatus status) async {
      final c = await pumpApp(
        tester,
        overrides: [configSyncStatusProvider.overrideWith((ref) => Stream.value(status))],
      );
      c.read(routerProvider).go(AppRoute.settings.path);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('settings.configSync')));
    }

    for (final (status, text, action) in [
      (const ConfigSyncOff('Connect Google first'), 'Connect Google first', null),
      (const ConfigSyncLocked(0), 'Waiting: unlock the vault once on this device to sync', 'Open vault'),
      (const ConfigSyncLocked(1), '1 change waiting: unlock the vault', 'Open vault'),
      (const ConfigSyncLocked(3), '3 changes waiting: unlock the vault', 'Open vault'),
      (ConfigSynced(DateTime.now()), 'Up to date', 'Sync now'),
      (const ConfigSyncFailed('Google Drive error 500'), 'Google Drive error 500', 'Sync now'),
      // Locked: settings sealed with a key this device doesn't hold yet.
      (const ConfigSyncStaleKey(), 'unlock the vault to take them in', 'Open vault'),
      (const ConfigSyncOutdated(), 'runs a newer WorkPulse', 'App update'),
    ]) {
      testWidgets('${status.runtimeType} $text', (tester) async {
        await open(tester, status);
        expect(find.textContaining(text), findsOneWidget);
        final button = find.byKey(const Key('settings.configSync.action'));
        expect(button, action == null ? findsNothing : findsOneWidget);
        if (action != null) expect(find.descendant(of: button, matching: find.text(action)), findsOneWidget);
      });
    }

    testWidgets('ConfigSyncStaleKey with the vault unlocked: the passphrase changed elsewhere', (
      tester,
    ) async {
      final c = await pumpApp(
        tester,
        overrides: [configSyncStatusProvider.overrideWith((ref) => Stream.value(const ConfigSyncStaleKey()))],
      );
      await tester.runAsync(() => c.read(vaultSessionProvider.notifier).unlock('correct horse'));
      c.read(routerProvider).go(AppRoute.settings.path);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('settings.configSync')));
      expect(find.textContaining('passphrase was changed on another device'), findsOneWidget);
      expect(find.text('Lock vault'), findsOneWidget);
    });
  });
}

class _CountingSync implements ConfigSync {
  var runs = 0;
  Completer<void>? hold;

  @override
  Future<ConfigSyncStatus> sync() async {
    runs++;
    await hold?.future;
    return ConfigSynced(DateTime.utc(2026));
  }
}
