import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  final now = DateTime.utc(2026, 12, 8, 12);
  DateTime ago(int minutes) => now.subtract(Duration(minutes: minutes));

  OverflowSettings settings(String mode, {int wait = 10, int reserve = 500}) =>
      OverflowSettings.fromJson({'mode': mode, 'waitMinutes': wait, 'minutesReserve': reserve});

  OverflowDecision decide(
    OverflowSettings s, {
    bool flipped = false,
    bool online = true,
    bool hasRoom = true,
    DateTime? offlineSince,
    DateTime? oldestQueuedAt,
    bool otherRunnerOnline = false,
    int? minutesRemaining = 1500,
    DateTime? quietSince,
  }) => decideOverflow(
    OverflowInput(
      settings: s,
      now: now,
      flipped: flipped,
      online: online,
      hasRoom: hasRoom,
      offlineSince: offlineSince,
      oldestQueuedAt: oldestQueuedAt,
      otherRunnerOnline: otherRunnerOnline,
      minutesRemaining: minutesRemaining,
      quietSince: quietSince,
    ),
  );

  group('OverflowSettings', () {
    test('defaults to off', () {
      final s = OverflowSettings.fromJson(const {});
      expect(s.policy, const OverflowPolicy.never());
      expect(s.enabled, isFalse);
      expect(s.minutesReserve, 500);
      expect(s.hostedValues, {'RUNS_ON': '"ubuntu-24.04"', 'RUNS_ON_DEPLOY': '"ubuntu-22.04"'});
    });

    test('modes', () {
      expect(
        settings('no-host-online', wait: 5).policy,
        const OverflowPolicy.noHostOnline(Duration(minutes: 5)),
      );
      expect(settings('wait').policy, const OverflowPolicy.afterWait(Duration(minutes: 10)));
      expect(
        settings('wait-over-n-min', wait: 3).policy,
        const OverflowPolicy.afterWait(Duration(minutes: 3)),
      );
      expect(settings('wait', wait: 3).toJson()['mode'], 'wait');
      expect(
        OverflowSettings.fromJson(settings('no-host-online').toJson()).policy,
        settings('no-host-online').policy,
      );
    });

    test('rejects bad values', () {
      expect(() => OverflowSettings.fromJson(const {'mode': 'sometimes'}), throwsFormatException);
      expect(
        () => OverflowSettings.fromJson(const {'mode': 'wait', 'waitMinutes': -1}),
        throwsFormatException,
      );
      expect(() => OverflowSettings.fromJson(const {'minutesReserve': '5'}), throwsFormatException);
      expect(() => OverflowSettings.fromJson(const {'image': 'Ubuntu Latest'}), throwsFormatException);
    });

    test('OverflowPolicy.fromJson reads old app JSON and the agent spelling', () {
      expect(OverflowPolicy.fromJson(const {'kind': 'never'}), const OverflowPolicy.never());
      expect(OverflowPolicy.fromJson(const {'mode': 'off'}), const OverflowPolicy.never());
      expect(
        OverflowPolicy.fromJson(const {'mode': 'no-host-online', 'waitMinutes': 7}),
        const OverflowPolicy.noHostOnline(Duration(minutes: 7)),
      );
      const p = OverflowPolicy.noHostOnline(Duration(minutes: 4));
      expect(OverflowPolicy.fromJson(p.toJson()), p);
      expect(p.shouldOverflow(const Duration(minutes: 4)), isTrue);
    });
  });

  group('decideOverflow, not flipped', () {
    test('off never flips', () {
      final d = decide(settings('off'), online: false, offlineSince: ago(600), oldestQueuedAt: ago(600));
      expect(d.action, OverflowAction.none);
      expect(d.reason, 'overflow is off');
    });

    test('no-host-online flips after the wait when no host is online', () {
      final s = settings('no-host-online', wait: 10);
      expect(decide(s).reason, 'this host is online');
      final early = decide(s, online: false, offlineSince: ago(4));
      expect(early.action, OverflowAction.none);
      expect(early.reason, 'no host online for 4m; overflow after 10m');
      final d = decide(s, online: false, offlineSince: ago(12));
      expect(d.action, OverflowAction.flip);
      expect(d.reason, 'no host online for 12m');
    });

    test("no-host-online doesn't flip while another host's runner is online", () {
      final d = decide(
        settings('no-host-online'),
        online: false,
        offlineSince: ago(60),
        otherRunnerOnline: true,
      );
      expect(d.action, OverflowAction.none);
      expect(d.reason, contains('another host'));
    });

    test('wait flips when the oldest queued job waited long enough, even with the host online', () {
      final s = settings('wait', wait: 10);
      expect(decide(s).reason, 'no queued jobs');
      expect(decide(s, oldestQueuedAt: ago(9)).action, OverflowAction.none);
      final d = decide(s, oldestQueuedAt: ago(10), hasRoom: false);
      expect(d.action, OverflowAction.flip);
      expect(d.reason, 'oldest queued job waited 10m');
    });

    test('always flips when a job is queued and no slot is free', () {
      final s = settings('always');
      expect(decide(s, oldestQueuedAt: ago(0)).action, OverflowAction.none);
      expect(decide(s, oldestQueuedAt: ago(0), hasRoom: false).action, OverflowAction.flip);
    });

    test('never at or below the minutes reserve, never with unknown minutes', () {
      final s = settings('no-host-online', reserve: 500);
      final low = decide(s, online: false, offlineSince: ago(30), minutesRemaining: 500);
      expect(low.action, OverflowAction.none);
      expect(low.reason, 'no host online for 30m, but only 500 hosted minutes left (reserve 500)');
      expect(
        decide(s, online: false, offlineSince: ago(30), minutesRemaining: 501).action,
        OverflowAction.flip,
      );
      final unknown = decide(s, online: false, offlineSince: ago(30), minutesRemaining: null);
      expect(unknown.action, OverflowAction.none);
      expect(unknown.reason, contains('unknown'));
    });
  });

  group('decideOverflow, flipped', () {
    final s = settings('no-host-online');

    test('stays hosted while the host is offline or busy or jobs are queued', () {
      expect(decide(s, flipped: true, online: false).action, OverflowAction.none);
      expect(decide(s, flipped: true, hasRoom: false).reason, contains('no free slot'));
      expect(decide(s, flipped: true, oldestQueuedAt: ago(1)).reason, contains('still queued'));
    });

    test('restores after capacity is back and the queue stayed empty', () {
      expect(decide(s, flipped: true, quietSince: ago(1)).action, OverflowAction.none);
      final d = decide(s, flipped: true, quietSince: ago(2));
      expect(d.action, OverflowAction.restore);
      expect(d.reason, contains('capacity is back'));
    });

    test('restores when the minutes reach the reserve or overflow is turned off', () {
      final low = decide(s, flipped: true, online: false, minutesRemaining: 400);
      expect(low.action, OverflowAction.restore);
      expect(low.reason, contains('reserve of 500'));
      expect(decide(settings('off'), flipped: true, online: false).action, OverflowAction.restore);
    });

    test('unknown minutes while flipped do not restore by themselves', () {
      expect(decide(s, flipped: true, online: false, minutesRemaining: null).action, OverflowAction.none);
    });
  });

  group('lease', () {
    test('encode / parse round trip', () {
      final l = OverflowLease(
        host: 'home',
        at: now,
        state: LeaseState.flipped,
        prev: const {'RUNS_ON': '["self-hosted","workpulse","wp-ci"]'},
        set: const {'RUNS_ON': '"ubuntu-24.04"'},
      );
      expect(OverflowLease.parse(l.encode()), l);
      final local = OverflowLease(host: 'home', at: DateTime.now());
      expect(OverflowLease.parse(local.encode()), local, reason: 'a local-time lease equals its UTC parse');
      expect(OverflowLease.parse(null), isNull);
      expect(OverflowLease.parse('not json'), isNull);
      expect(OverflowLease.parse('{"host":"x"}'), isNull);
    });

    test('verdicts: lowest host id wins a claim race, stale leases can be taken over', () {
      final claimB = OverflowLease(host: 'b', at: now);
      expect(leaseVerdict(null, 'a', now), LeaseVerdict.free);
      expect(leaseVerdict(claimB, 'b', now), LeaseVerdict.mine);
      expect(leaseVerdict(claimB, 'a', now), LeaseVerdict.preempt);
      expect(leaseVerdict(claimB, 'c', now), LeaseVerdict.held);
      expect(leaseVerdict(claimB, 'c', now.add(const Duration(minutes: 3))), LeaseVerdict.stale);
      final flippedB = claimB.copyWith(state: LeaseState.flipped);
      expect(leaseVerdict(flippedB, 'a', now), LeaseVerdict.held);
      expect(leaseVerdict(flippedB, 'a', now.add(const Duration(minutes: 29))), LeaseVerdict.held);
      expect(leaseVerdict(flippedB, 'a', now.add(const Duration(minutes: 31))), LeaseVerdict.stale);
    });
  });

  group('minutes and variables', () {
    test('usage report: actions minutes only', () {
      expect(
        actionsMinutesFromUsage({
          'usageItems': [
            {'product': 'Actions', 'sku': 'actions_linux', 'quantity': 120, 'unitType': 'Minutes'},
            {'product': 'actions', 'sku': 'actions_linux', 'quantity': 30.5, 'unitType': 'minutes'},
            {'product': 'actions', 'sku': 'actions_storage', 'quantity': 9, 'unitType': 'GigabyteHours'},
            {'product': 'copilot', 'sku': 'x', 'quantity': 99, 'unitType': 'Minutes'},
          ],
        }),
        151,
      );
      expect(actionsMinutesFromUsage(const {'message': 'Not Found'}), isNull);
      expect(hostedMinutesRemaining(monthly: 2000, used: 2100), 0);
      expect(hostedMinutesRemaining(monthly: 2000, used: 150), 1850);
    });

    test('job minutes round up per job', () {
      expect(jobBilledMinutes(now, now.add(const Duration(seconds: 61))), 2);
      expect(jobBilledMinutes(now, now.add(const Duration(seconds: 60))), 1);
      expect(jobBilledMinutes(now, now), 0);
      expect(billingMonth(DateTime.utc(2026, 3, 31, 23)), '2026-03');
    });

    test('only self-hosted RUNS_ON values are flipped', () {
      expect(isSelfHostedRunsOn('["self-hosted","workpulse","wp-ci"]'), isTrue);
      expect(isSelfHostedRunsOn('"ubuntu-24.04"'), isFalse);
      expect(isSelfHostedRunsOn(null), isFalse);
      expect(isSelfHostedRunsOn('self-hosted'), isFalse);
      expect(hostedRunsOn('ubuntu-24.04'), '"ubuntu-24.04"');
    });
  });
}
