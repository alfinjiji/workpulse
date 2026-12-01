/// Real Docker: killing a container reaches the bell within 5 s; stopping
/// one does not. The system monitor reads this machine and Docker.
///
/// Runs only with `WORKPULSE_DOCKER_IT=1` (the `docker-integration` CI job):
/// `WORKPULSE_DOCKER_IT=1 flutter test test/integration/docker_notifications_test.dart`
@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/db/database.dart';
import 'package:workpulse/features/docker/data/engine_client.dart';
import 'package:workpulse/features/notifications/data/db_notification_center.dart';
import 'package:workpulse/features/notifications/data/notification_sources.dart';
import 'package:workpulse/features/usage/data/system_monitor.dart';
import 'package:workpulse_core/workpulse_core.dart';

final _enabled = Platform.environment['WORKPULSE_DOCKER_IT'] == '1';

void main() {
  if (!_enabled) {
    test('docker notifications (set WORKPULSE_DOCKER_IT=1)', () {}, skip: 'needs Docker');
    return;
  }
  late DockerEngineClient engine;
  late AppDatabase db;
  late DbNotificationCenter center;
  late NotificationSources sources;

  Future<String> run(String name) async {
    await Process.run('docker', ['rm', '-f', name]);
    final r = await Process.run('docker', ['run', '-d', '--name', name, 'busybox:1.36', 'sleep', '3600']);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    return (r.stdout as String).trim();
  }

  setUpAll(() async {
    HttpOverrides.global = null; // the real socket, not the test binding's fake
    engine = DockerEngineClient();
    db = AppDatabase(NativeDatabase.memory());
    center = DbNotificationCenter(db, policy: () => const NotificationPolicy());
    sources = NotificationSources(
      center: center,
      me: () => null,
      diskWarnPercent: () => 15,
      dockerEvents: engine.events(),
    );
    await Process.run('docker', ['pull', 'busybox:1.36']);
  });

  tearDownAll(() async {
    await Process.run('docker', ['rm', '-f', 'wp-it-killed', 'wp-it-stopped']);
    await sources.dispose();
    engine.close();
    await db.close();
  });

  Future<List<AppNotification>> waitFor(bool Function(List<AppNotification>) done, Duration limit) =>
      center.watch().firstWhere(done).timeout(limit, onTimeout: () => const []);

  test('docker stop stays quiet; docker kill notifies within 5 s', () async {
    await run('wp-it-stopped');
    await run('wp-it-killed');
    await Future<void>.delayed(const Duration(seconds: 1)); // event stream connected

    await Process.run('docker', ['stop', '-t', '1', 'wp-it-stopped']);
    final watch = Stopwatch()..start();
    await Process.run('docker', ['kill', 'wp-it-killed']);
    final list = await waitFor((l) => l.isNotEmpty, const Duration(seconds: 5));
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    expect(list.map((n) => n.title), ['wp-it-killed was killed']);
    expect(list.single.actions.map((a) => a.id), ['logs', 'restart']);
  });

  test('the system monitor reads RAM, disk and Docker', () async {
    final m = ProcSystemMonitor(
      dockerMemory: engine.runningMemory,
      dockerDisk: () async => (await engine.systemDf()).total,
      dockerRoot: engine.dataRoot,
    );
    final s = (await m.sample())!;
    expect(s.memTotal, greaterThan(0));
    expect(s.memUsed, inInclusiveRange(1, s.memTotal));
    expect(s.diskTotal, greaterThan(0));
    expect(s.diskDocker, greaterThan(0)); // at least the busybox image
  });
}
