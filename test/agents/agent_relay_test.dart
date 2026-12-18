import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/secure_storage.dart';
import 'package:workpulse/core/settings_store.dart';
import 'package:workpulse/features/agents/data/agent_relay.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  final t0 = DateTime.utc(2026, 12, 1, 10);
  late MemoryRelayDrive drive;
  late AgentRelayHost host;
  late AgentRelayClient phone;
  late AgentRun run;
  final approved = <String>[];
  final rejected = <String>[];
  final replies = <String>[];
  var now = t0;

  setUp(() {
    drive = MemoryRelayDrive();
    approved.clear();
    rejected.clear();
    replies.clear();
    now = t0;
    run = AgentRun(
      id: 'run-1',
      projectId: 'nestofar',
      title: 'S3 uploads',
      roleId: 'dev',
      step: WorkflowStep.review,
      status: AgentRunStatus.waiting,
      gate: Gate.merge,
      prNumber: 71,
      createdAt: t0,
      updatedAt: t0,
    );
    final thread = AgentThread(
      id: 'thread-run-1',
      projectId: 'nestofar',
      kind: ThreadKind.task,
      title: 'S3 uploads',
      runId: 'run-1',
      updatedAt: t0,
    );
    host = AgentRelayHost(
      drive: drive,
      keyring: MemorySecureStore(),
      store: MemorySettingsStore(),
      desktopName: 'laptop',
      clock: () => now,
      agents: RelayAgents(
        runs: () async => [run],
        threads: () async => [thread],
        messages: (_) async => [
          AgentMessage(
            id: 'm1',
            threadId: thread.id,
            from: 'reviewer',
            text: 'Ready to merge',
            createdAt: t0,
          ),
        ],
        approve: (r) async {
          approved.add(r.id);
          run = run.copyWith(status: AgentRunStatus.running, updatedAt: now);
        },
        reject: (r, reason) async => rejected.add(reason),
        reply: (thread, text) async => replies.add(text),
      ),
    );
    phone = AgentRelayClient(
      drive: drive,
      keyring: MemorySecureStore(),
      store: MemorySettingsStore(),
      phoneName: 'Pixel',
      clock: () => now,
    );
  });

  Future<void> share({bool control = false}) async {
    final c = await host.config();
    await host.save(c.copyWith(share: true, control: control));
  }

  Future<RelayCommand> approveCmd(RelayView v, String id) async => RelayCommand(
    id: id,
    kind: RelayCommandKind.approve,
    createdAt: now,
    runId: 'run-1',
    runVersion: v.snapshot!.runs.single.version,
    gate: Gate.merge,
  );

  test('sharing is off by default: nothing is published', () async {
    expect(await host.tick(), 0);
    expect(drive.files, isEmpty);
  });

  test('a new phone waits for approval with a code the desktop shows too', () async {
    await share();
    final first = await phone.load();
    await host.tick();
    final pending = (await host.config()).phones.single;
    expect(pending.code, first.code);
    expect(pending.approved, isFalse);
    final view = await phone.load();
    expect(view.desktopName, 'laptop');
    expect(view.needsYou, 1, reason: 'the plain header');
    expect(view.approved, isFalse);
    expect(view.snapshot, isNull, reason: 'no key, no content');
  });

  test('approved: the phone reads runs and threads; control off refuses its approval', () async {
    await share();
    await phone.load();
    await host.tick();
    await host.approve((await host.config()).phones.single.id);
    await host.tick();
    final view = await phone.load();
    expect(view.approved, isTrue);
    expect(view.snapshot!.runs.single.gate, Gate.merge);
    expect(view.snapshot!.threads.single.messages.single.text, 'Ready to merge');

    expect(await phone.send(await approveCmd(view, 'c1')), isA<Ok<void, AppFailure>>());
    await host.tick();
    expect(approved, isEmpty);
    final after = await phone.load();
    expect(after.resultOf('c1'), CommandResult.controlOff);
    expect(after.pending, isEmpty);
  });

  test('control on: approve applies once; a stale one says already decided', () async {
    await share(control: true);
    await phone.load();
    await host.tick();
    await host.approve((await host.config()).phones.single.id);
    await host.tick();
    final view = await phone.load();
    await phone.send(await approveCmd(view, 'c1'));
    await phone.send(await approveCmd(view, 'c2')); // the same gate, seen before c1 applied
    now = now.add(const Duration(seconds: 30));
    await host.tick();
    await host.tick(); // c1 is never applied twice
    expect(approved, ['run-1']);
    final after = await phone.load();
    expect(after.resultOf('c1'), CommandResult.applied);
    expect(after.resultOf('c2'), CommandResult.alreadyDecided);

    await phone.send(
      RelayCommand(
        id: 'c3',
        kind: RelayCommandKind.reply,
        createdAt: now,
        threadId: 'thread-run-1',
        text: 'Thanks',
      ),
    );
    await host.tick();
    expect(replies, ['Thanks']);
  });

  test('removing a phone rotates the key: it reads nothing new and its commands are refused', () async {
    await share(control: true);
    await phone.load();
    await host.tick();
    final id = (await host.config()).phones.single.id;
    await host.approve(id);
    await host.tick();
    final view = await phone.load();
    await host.remove(id);
    await phone.send(await approveCmd(view, 'c1')).then((_) {}, onError: (_) {});
    await host.tick();
    expect(approved, isEmpty);
    final after = await phone.load();
    expect(after.approved, isFalse);
    expect((await host.config()).phones.single.approved, isFalse, reason: 'seen again, waits for approval');
  });
}
