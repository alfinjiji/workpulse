import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  final t0 = DateTime.utc(2026, 12, 1, 10);

  AgentRun run({
    AgentRunStatus status = AgentRunStatus.waiting,
    Gate? gate = Gate.merge,
    DateTime? updated,
  }) => AgentRun(
    id: 'run-1',
    projectId: 'nestofar',
    title: 'S3 uploads',
    roleId: 'dev',
    step: WorkflowStep.review,
    status: status,
    gate: gate,
    prNumber: 71,
    createdAt: t0,
    updatedAt: updated ?? t0,
  );

  group('RelayCrypto', () {
    test('the relay key unwraps only for the phone it was wrapped for', () async {
      final (priv, pub) = await RelayCrypto.newPhoneKey();
      final (otherPriv, _) = await RelayCrypto.newPhoneKey();
      final key = RelayCrypto.newRelayKey();
      final wrapped = await RelayCrypto.wrap(key, pub);
      expect(await RelayCrypto.unwrap(wrapped, priv), key);
      expect(await RelayCrypto.unwrap(wrapped, otherPriv), isNull);
    });

    test('a sealed body opens with the key and its context only, and not after a change', () async {
      final key = RelayCrypto.newRelayKey();
      final sealed = await RelayCrypto.seal(key, 'hello', 'ctx-a');
      expect(await RelayCrypto.open(key, sealed, 'ctx-a'), 'hello');
      expect(await RelayCrypto.open(key, sealed, 'ctx-b'), isNull, reason: 'moved to another file');
      expect(await RelayCrypto.open(RelayCrypto.newRelayKey(), sealed, 'ctx-a'), isNull);
      final body = sealed['body']!;
      final tampered = {...sealed, 'body': '${body.substring(0, body.length - 4)}AAAA'};
      expect(await RelayCrypto.open(key, tampered, 'ctx-a'), isNull);
    });

    test('the approval code is the same on both screens and short', () async {
      final (_, pub) = await RelayCrypto.newPhoneKey();
      final code = await RelayCrypto.code(pub);
      expect(code, matches(RegExp(r'^[A-Z2-9]{4}-[A-Z2-9]{4}$')));
      expect(await RelayCrypto.code(pub), code);
    });
  });

  group('files', () {
    test('a desktop file and its snapshot round-trip', () async {
      final key = RelayCrypto.newRelayKey();
      final snap = RelaySnapshot(
        runs: [RelayRun.of(run())],
        threads: [
          RelayThread(
            id: 'thread-run-1',
            projectId: 'nestofar',
            title: 'S3 uploads',
            runId: 'run-1',
            needsYou: true,
            updatedAt: t0,
            messages: [RelayMessage(id: 'm1', from: 'reviewer', text: 'Ready', at: t0)],
          ),
        ],
        results: {'c1': CommandResult.alreadyDecided},
      );
      final file = AgentsFile(
        desktopId: 'd1',
        desktopName: 'laptop',
        heartbeat: t0,
        needsYou: 1,
        control: false,
        keyId: await RelayCrypto.keyId(key),
        wrapped: const {},
        sealed: await RelayCrypto.seal(key, snap.encode(), AgentsFile.context('d1')),
      );
      final back = AgentsFile.decode(file.encode())!;
      expect(back.needsYou, 1);
      expect(back.control, isFalse);
      final opened = RelaySnapshot.decode(
        (await RelayCrypto.open(key, back.sealed, AgentsFile.context('d1')))!,
      );
      expect(opened.runs.single.gate, Gate.merge);
      expect(opened.runs.single.version, t0.toIso8601String());
      expect(opened.threads.single.messages.single.text, 'Ready');
      expect(opened.results['c1'], CommandResult.alreadyDecided);
    });

    test('a phone file without approval carries only its key; newer formats are ignored', () async {
      final (_, pub) = await RelayCrypto.newPhoneKey();
      final f = CommandsFile(phoneId: 'p1', phoneName: 'Pixel', publicKey: pub);
      final back = CommandsFile.decode(f.encode())!;
      expect(back.publicKey, pub);
      expect(back.sealed, isNull);
      expect(CommandsFile.decode('{"v": 2}'), isNull);
      expect(AgentsFile.decode('not json'), isNull);
    });

    test('snapshots keep the last 50 messages of a thread', () {
      final thread = AgentThread(id: 't', projectId: 'p', kind: ThreadKind.task, title: 'x', updatedAt: t0);
      final messages = [
        for (var i = 0; i < 70; i++)
          AgentMessage(id: 'm$i', threadId: 't', from: 'dev', text: '$i', createdAt: t0),
      ];
      final r = relayThreadOf(thread, messages);
      expect(r.messages, hasLength(kRelayMessages));
      expect(r.messages.last.text, '69');
    });
  });

  group('checkCommand', () {
    RelayCommand approve({DateTime? at, String? version, Gate gate = Gate.merge}) => RelayCommand(
      id: 'c1',
      kind: RelayCommandKind.approve,
      createdAt: at ?? t0,
      runId: 'run-1',
      runVersion: version ?? t0.toIso8601String(),
      gate: gate,
    );

    CommandResult check(
      RelayCommand c, {
      bool control = true,
      bool approved = true,
      AgentRun? r,
      DateTime? now,
    }) => checkCommand(c, now: now ?? t0, controlOn: control, phoneApproved: approved, run: r);

    test('applies at the same gate and version', () {
      expect(check(approve(), r: run()), CommandResult.applied);
    });

    test('control off (the default) and unapproved phones change nothing', () {
      expect(check(approve(), control: false, r: run()), CommandResult.controlOff);
      expect(check(approve(), approved: false, r: run()), CommandResult.unapproved);
    });

    test('decided on the desktop meanwhile: already decided', () {
      expect(
        check(approve(), r: run(status: AgentRunStatus.running, gate: null)),
        CommandResult.alreadyDecided,
      );
      expect(
        check(approve(), r: run(updated: t0.add(const Duration(minutes: 1)))),
        CommandResult.alreadyDecided,
      );
      expect(check(approve(gate: Gate.plan), r: run()), CommandResult.alreadyDecided);
    });

    test('older than 24 hours: expired; a gone run: unknown', () {
      expect(check(approve(), r: run(), now: t0.add(const Duration(hours: 25))), CommandResult.expired);
      expect(check(approve()), CommandResult.unknownRun);
    });

    test('merge and budget gates need the fingerprint on the phone', () {
      expect(gateNeedsDeviceCheck(Gate.merge), isTrue);
      expect(gateNeedsDeviceCheck(Gate.budget), isTrue);
      expect(gateNeedsDeviceCheck(Gate.plan), isFalse);
    });
  });

  group('agentsNeedYouNotification', () {
    final t0 = DateTime.utc(2026, 12, 1, 9);
    AgentsFile header(int n, DateTime at) => AgentsFile(
      desktopId: 'd1',
      desktopName: 'laptop',
      heartbeat: at,
      needsYou: n,
      control: false,
      keyId: 'k',
      wrapped: const {},
      sealed: const {},
    );

    test('posts when more runs wait than last time', () {
      final (n, count) = agentsNeedYouNotification(header(2, t0), 1, t0);
      expect(n!.title, '2 agents need you');
      expect(n.body, contains('laptop'));
      expect(count, 2);
    });

    test('quiet when the count holds or drops, and remembers the drop', () {
      expect(agentsNeedYouNotification(header(1, t0), 1, t0), (null, 1));
      expect(agentsNeedYouNotification(header(0, t0), 2, t0), (null, 0));
      expect(agentsNeedYouNotification(null, 2, t0), (null, 0));
    });

    test('a desktop gone quiet for a day counts as nothing waiting', () {
      final late = t0.add(const Duration(hours: 25));
      expect(agentsNeedYouNotification(header(3, t0), 0, late), (null, 0));
    });
  });
}
