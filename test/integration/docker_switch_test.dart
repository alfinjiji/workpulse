/// Real Docker: switches between two tiny compose projects.
///
/// Runs only with `WORKPULSE_DOCKER_IT=1` (the `docker-integration` CI job):
/// `WORKPULSE_DOCKER_IT=1 flutter test test/integration/docker_switch_test.dart`
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/features/docker/data/compose_runner.dart';
import 'package:workpulse/features/docker/data/engine_client.dart';
import 'package:workpulse_core/workpulse_core.dart';

final _enabled = Platform.environment['WORKPULSE_DOCKER_IT'] == '1';

void main() {
  if (!_enabled) {
    test('docker integration (set WORKPULSE_DOCKER_IT=1)', () {}, skip: 'needs Docker');
    return;
  }
  late Directory dir;
  late DockerEngineClient engine;
  late DockerComposeRunner compose;
  late Project a, b;

  Future<Project> stack(String name) async {
    final d = await Directory('${dir.path}/$name').create();
    final file = File('${d.path}/compose.yaml');
    await file.writeAsString('''
services:
  app:
    image: busybox:1.36
    command: ["sleep", "3600"]
    stop_grace_period: 1s
''');
    return Project(id: 'wp-it-$name', name: name, localPath: d.path, composeFile: file.path);
  }

  setUpAll(() async {
    // The test binding fakes every HttpClient; this test needs the real socket.
    HttpOverrides.global = null;
    dir = await Directory.systemTemp.createTemp('wp-docker-it');
    engine = DockerEngineClient(interval: const Duration(milliseconds: 300));
    compose = DockerComposeRunner();
    a = await stack('alpha');
    b = await stack('beta');
  });

  tearDownAll(() async {
    await compose.down(a);
    await compose.down(b);
    engine.close();
    await dir.delete(recursive: true);
  });

  ProjectSwitchService service(RuntimeStore store) => ProjectSwitchService(
    compose: compose,
    engine: engine,
    store: store,
    projects: () async => [a, b],
    startTimeout: () => const Duration(seconds: 60),
  );

  Future<Set<String>> ours() async =>
      (await engine.watchRunningProjects().first).where((p) => p.startsWith('wp-it-')).toSet();

  test('engine answers', () async {
    expect(await engine.access(), DockerAccess.ok);
  });

  test('switching leaves exactly one stack running', () async {
    final svc = service(FakeRuntimeStore());
    expect((await svc.activate(a)).errorOrNull, isNull);
    expect(await ours(), {'wp-it-alpha'});
    final containers = await engine.watchProject('wp-it-alpha').first;
    expect(containers.single.service, 'app');

    expect((await svc.activate(b)).errorOrNull, isNull);
    expect(await ours(), {'wp-it-beta'});
    expect((svc.current as SwitchActive).project, b);
  });

  test('recovers a switch killed between down and up', () async {
    final store = FakeRuntimeStore();
    // The app died after downing beta, before starting alpha.
    await compose.down(b);
    store.values[ProjectSwitchService.switchKey] = jsonEncode({'from': b.id, 'to': a.id});
    final svc = service(store);
    await svc.recover();
    expect(await ours(), {'wp-it-alpha'});
    expect(store.values.containsKey(ProjectSwitchService.switchKey), isFalse);
  });

  test('stopOthers stops a stray stack', () async {
    final svc = service(FakeRuntimeStore());
    await svc.activate(a);
    await compose.up(b); // started by hand, outside WorkPulse
    expect(await ours(), {'wp-it-alpha', 'wp-it-beta'});
    await svc.stopOthers();
    expect(await ours(), {'wp-it-alpha'});
  });
}
