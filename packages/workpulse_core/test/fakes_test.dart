import 'dart:convert';

import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  group('FakeGitHubAuth', () {
    test('device flow signs in and sign-out clears', () async {
      final auth = FakeGitHubAuth();
      final code = (await auth.startDeviceFlow()).valueOrNull!;
      expect(code.userCode, 'WDJB-MJHT');
      expect((await auth.completeDeviceFlow(code)).isOk, isTrue);
      expect(await auth.watchAccount().first, isNotNull);
      await auth.signOut();
      expect(await auth.watchAccount().first, isNull);
    });

    test('a cancelled device flow does not sign in', () async {
      final auth = FakeGitHubAuth();
      final code = (await auth.startDeviceFlow()).valueOrNull!;
      auth.cancelDeviceFlow(code);
      expect((await auth.completeDeviceFlow(code)).errorOrNull, isA<AuthFailure>());
      expect(await auth.watchAccount().first, isNull);
    });

    test('rejects a too-short token', () async {
      expect((await FakeGitHubAuth().signInWithToken('abc')).errorOrNull, isA<AuthFailure>());
    });
  });

  group('FakeGitHubBoardRepo', () {
    test('moves a card between columns', () async {
      final repo = FakeGitHubBoardRepo();
      final board = await repo.watchBoard('nestofar').first;
      final card = board.itemsIn('todo').first;
      expect((await repo.moveItem('nestofar', card.id, 'done')).isOk, isTrue);
      final after = await repo.watchBoard('nestofar').first;
      final moved = after.items.firstWhere((i) => i.id == card.id);
      expect(moved.statusOptionId, 'done');
      expect(moved.syncState, SyncState.synced);
    });

    test('a failing write marks the card failed', () async {
      final repo = FakeGitHubBoardRepo()..failWrites = true;
      final card = (await repo.watchBoard('nestofar').first).items.first;
      expect((await repo.moveItem('nestofar', card.id, 'done')).errorOrNull, isA<NetworkFailure>());
      final after = (await repo.watchBoard('nestofar').first).items.firstWhere((i) => i.id == card.id);
      expect(after.syncState, SyncState.failed);
    });

    test('creates issues and drafts, converts a draft', () async {
      final repo = FakeGitHubBoardRepo();
      final issue = (await repo.createIssue(
        'nestofar',
        const NewTask(title: 'New', statusOptionId: 'todo'),
      )).valueOrNull!;
      expect(issue.number, isNotNull);
      final draft = (await repo.createDraft(
        'nestofar',
        const NewTask(title: 'Idea', statusOptionId: 'todo'),
      )).valueOrNull!;
      expect(draft.isDraft, isTrue);
      final converted = (await repo.convertDraft('nestofar', draft.id)).valueOrNull!;
      expect(converted.isDraft, isFalse);
      expect(converted.number, isNotNull);
    });

    test('rejects an empty title', () async {
      final r = await FakeGitHubBoardRepo().createIssue(
        'nestofar',
        const NewTask(title: ' ', statusOptionId: 'todo'),
      );
      expect(r.isErr, isTrue);
    });
  });

  group('Docker fakes and switcher', () {
    late FakeDockerEngine engine;
    late FakeComposeRunner compose;
    late FakeProjectSwitcher switcher;

    setUp(() {
      engine = FakeDockerEngine();
      compose = FakeComposeRunner(engine);
      switcher = FakeProjectSwitcher(compose, active: Seed.nestofar);
    });

    test('switching leaves exactly one project running', () async {
      final states = <SwitchState>[];
      final sub = switcher.state.listen(states.add);
      expect((await switcher.activate(Seed.coreBe)).isOk, isTrue);
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();

      expect(await engine.watchRunningProjects().first, {'core-be'});
      expect(states.whereType<SwitchStopping>(), isNotEmpty);
      expect(states.whereType<SwitchStarting>(), isNotEmpty);
      expect((switcher.current as SwitchActive).project, Seed.coreBe);
      final nest = await engine.watchProject('nestofar').first;
      expect(nest.every((c) => !c.isRunning), isTrue);
    });

    test('a failed start ends in SwitchFailed', () async {
      compose.failingUp.add('expense-tracker');
      final r = await switcher.activate(Seed.expenseTracker);
      expect(r.errorOrNull, isA<DockerFailure>());
      expect(switcher.current, isA<SwitchFailed>());
    });

    test('a second switch while one runs is rejected', () async {
      final slow = FakeProjectSwitcher(
        FakeComposeRunner(engine, latency: const Duration(milliseconds: 20)),
        latency: const Duration(milliseconds: 5),
        active: Seed.nestofar,
      );
      final first = slow.activate(Seed.coreBe);
      final second = await slow.activate(Seed.expenseTracker);
      expect(second.errorOrNull, isA<ConflictFailure>());
      expect((await first).isOk, isTrue);
    });

    test('restart and prune', () async {
      expect((await engine.restart('nestofar-nginx')).isOk, isTrue);
      expect((await engine.restart('nope')).isErr, isTrue);
      final before = await engine.systemDf();
      expect((await engine.pruneSafe()).valueOrNull, before.safeReclaimable);
      final after = await engine.systemDf();
      expect(after.safeReclaimable, 0);
      expect(after.volumesReclaimable, before.volumesReclaimable); // volumes are never bulk-pruned
    });
  });

  group('FakeVaultRepo', () {
    test('wrong passphrase is rejected, right one unlocks', () async {
      final vault = FakeVaultRepo();
      expect((await vault.list('nestofar')).isErr, isTrue);
      expect((await vault.unlock('nope')).errorOrNull, isA<VaultFailure>());
      expect((await vault.unlock('correct horse')).isOk, isTrue);
      final prod = (await vault.list('nestofar', env: VaultEnv.prod)).valueOrNull!;
      expect(prod.every((e) => e.env == VaultEnv.prod), isTrue);
    });

    test('add, reveal, lock', () async {
      final vault = FakeVaultRepo();
      await vault.unlock('correct horse');
      final e = (await vault.add(
        'nestofar',
        const NewSecret(env: VaultEnv.dev, label: 'Redis', kind: SecretKind.password, secret: 'pw'),
      )).valueOrNull!;
      expect((await vault.reveal(e.id)).valueOrNull, 'pw');
      vault.lock();
      expect((await vault.reveal(e.id)).isErr, isTrue);
    });

    test('NewSecret.toString never prints the secret', () {
      const s = NewSecret(env: VaultEnv.prod, label: 'x', kind: SecretKind.apiKey, secret: 'TOPSECRET');
      expect(s.toString(), isNot(contains('TOPSECRET')));
    });
  });

  test('FakeTerminalSession echoes and exits', () async {
    final t = FakeTerminalSession(prompt: r'$ ');
    final out = StringBuffer();
    t.output.listen((b) => out.write(utf8.decode(b)));
    await Future<void>.delayed(Duration.zero);
    t.write(utf8.encode('ls\r'));
    t.write(utf8.encode('exit\r'));
    expect(await t.exitCode, 0);
    expect(out.toString(), contains('fake: ls'));
  });

  test('FakeNotificationCenter keeps 200 and marks read', () async {
    final n = FakeNotificationCenter(const []);
    for (var i = 0; i < 205; i++) {
      await n.post(
        AppNotification(id: '$i', category: NotificationCategory.board, title: 't', at: DateTime(2026)),
      );
    }
    expect((await n.watch().first).length, 200);
    await n.markAllRead();
    expect((await n.watch().first).every((x) => x.read), isTrue);
  });

  test('FakeUpdater offers a newer release, downloads, installs and restarts', () async {
    final u = FakeUpdater();
    final r = await u.latest();
    expect(r?.version, '1.2.0');
    expect(await u.download(r!).last, 1.0);
    await u.install(r);
    await u.restart();
    expect([u.downloaded, u.installed, u.restarted], [true, true, true]);
    expect(await FakeUpdater(currentVersion: '1.2.0').latest(), isNull);
  });

  test('FakeNotesRepo upserts and reorders stickies', () async {
    final repo = FakeNotesRepo();
    final stickies = await repo.watchStickies().first;
    final reversed = stickies.reversed.map((s) => s.id).toList();
    await repo.reorderStickies(reversed);
    final after = await repo.watchStickies().first;
    expect(after.map((s) => s.id), reversed);
    expect(after.map((s) => s.position), List.generate(after.length, (i) => i));
    final note = await repo.upsertNote(Seed.notes().first.copyWith(title: 'Edited'));
    expect((await repo.watchNotes().first).first.title, note.title);
  });

  test('FakeSystemMonitor yields a snapshot', () async {
    final s = await FakeSystemMonitor().watch(Duration.zero).first;
    expect(s.memTotal, greaterThan(s.memUsed));
    expect(s.memDockerFraction, inInclusiveRange(0, 1));
  });
}
