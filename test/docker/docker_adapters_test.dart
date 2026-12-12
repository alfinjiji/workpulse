import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/features/docker/data/autostart_file.dart';
import 'package:workpulse/features/docker/data/engine_client.dart';
import 'package:workpulse/features/projects/data/workspace_scanner.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  group('engine parsing', () {
    test('container row', () {
      final c = parseContainer({
        'Id': 'abc',
        'Names': ['/shop-api-1'],
        'Image': 'node:20',
        'State': 'running',
        'Status': 'Up 3 minutes (healthy)',
        'Labels': {'com.docker.compose.project': 'shop', 'com.docker.compose.service': 'api'},
        'Ports': [
          {'PrivatePort': 80, 'PublicPort': 8080, 'Type': 'tcp'},
          {'PrivatePort': 80, 'PublicPort': 8080, 'Type': 'tcp'},
          {'PrivatePort': 9229, 'Type': 'tcp'},
        ],
      });
      expect(c.name, 'shop-api-1');
      expect(c.project, 'shop');
      expect(c.service, 'api');
      expect(c.isRunning, isTrue);
      expect(c.health, ContainerHealth.healthy);
      expect(c.ports, ['8080→80']);
    });

    test('stats: cpu % and memory without page cache', () {
      const base = ContainerInfo(
        id: 'a',
        name: 'a',
        service: 's',
        image: 'i',
        project: 'p',
        state: ContainerState.running,
      );
      final c = withStats(base, {
        'cpu_stats': {
          'cpu_usage': {'total_usage': 300},
          'system_cpu_usage': 2000,
          'online_cpus': 4,
        },
        'precpu_stats': {
          'cpu_usage': {'total_usage': 100},
          'system_cpu_usage': 1000,
        },
        'memory_stats': {
          'usage': 1000,
          'stats': {'inactive_file': 200},
        },
      });
      expect(c.cpuPercent, closeTo(80, 0.001));
      expect(c.memoryBytes, 800);
    });

    test('events', () {
      final e = parseEvent({
        'Type': 'container',
        'Action': 'die',
        'id': 'abc',
        'Actor': {
          'ID': 'abc',
          'Attributes': {'name': 'shop-api-1', 'com.docker.compose.project': 'shop', 'exitCode': '137'},
        },
        'timeNano': 1700000000000000000,
      })!;
      expect(e.kind, DockerEventKind.die);
      expect(e.exitCode, 137);
      expect(e.project, 'shop');
      expect(parseEvent({'Action': 'health_status: unhealthy'})!.kind, DockerEventKind.healthUnhealthy);
      expect(parseEvent({'Action': 'exec_start: sh'}), isNull);
      final kill = parseEvent({
        'Action': 'kill',
        'Actor': {
          'ID': 'abc',
          'Attributes': {'signal': '15'},
        },
      })!;
      expect(kill.kind, DockerEventKind.kill);
      expect(kill.signal, 15);
      expect(
        parseEvent({
          'Action': 'kill',
          'Actor': {
            'Attributes': {'signal': 'SIGKILL'},
          },
        })!.signal,
        9,
      );
    });

    test('container memory leaves out page cache (cgroup v1 and v2)', () {
      expect(
        memoryOf({
          'memory_stats': {
            'usage': 1000,
            'stats': {'inactive_file': 200},
          },
        }),
        800,
      );
      expect(
        memoryOf({
          'memory_stats': {
            'usage': 1000,
            'stats': {'total_inactive_file': 300},
          },
        }),
        700,
      );
      expect(memoryOf(const {}), 0);
    });

    test('system df', () {
      final d = parseDiskUsage({
        'Images': [
          {'Size': 100, 'Containers': 1},
          {
            'Size': 50,
            'Containers': 0,
            'Labels': {'com.docker.compose.project': 'shop'},
          },
        ],
        'Containers': [
          {'SizeRw': 10, 'State': 'running'},
          {'SizeRw': 5, 'State': 'exited'},
        ],
        'Volumes': [
          {
            'Name': 'shop_db',
            'UsageData': {'Size': 30, 'RefCount': 0},
            'Labels': {'com.docker.compose.project': 'shop'},
          },
          {
            'Name': 'cache',
            'UsageData': {'Size': -1, 'RefCount': 1},
          },
        ],
        'BuildCache': [
          {'Size': 7, 'InUse': false},
          {'Size': 3, 'InUse': true},
        ],
      });
      expect(d.images, 150);
      expect(d.imagesReclaimable, 50);
      expect(d.unusedImages, 1);
      expect(d.containersReclaimable, 5);
      expect(d.stoppedContainers, 1);
      expect(d.volumes, 30);
      expect(d.orphanedVolumes, 1);
      expect(d.buildCacheReclaimable, 7);
      expect(d.byProject['shop']!.total, 80);
      expect(d.volumeList.map((v) => (v.name, v.size, v.orphaned, v.project)), [
        ('shop_db', 30, true, 'shop'),
        ('cache', 0, false, null),
      ]);
    });

    test('log demuxer joins frames split across chunks', () async {
      Uint8List frame(String s) {
        final b = s.codeUnits;
        return Uint8List.fromList([1, 0, 0, 0, 0, 0, 0, b.length, ...b]);
      }

      final all = [...frame('hello\n'), ...frame('world\n')];
      final out = await Stream.fromIterable([all.sublist(0, 5), all.sublist(5, 17), all.sublist(17)])
          .transform(const DockerLogDemuxer())
          .expand((b) => b)
          .toList();
      expect(String.fromCharCodes(out), 'hello\nworld\n');
    });
  });

  test('GitHub remotes', () {
    expect(parseGitHubRemote('git@github.com:acme/shop.git'), const RepoRef('acme', 'shop'));
    expect(parseGitHubRemote('https://github.com/acme/shop'), const RepoRef('acme', 'shop'));
    expect(parseGitHubRemote('ssh://git@github.com/acme/shop.git/'), const RepoRef('acme', 'shop'));
    expect(parseGitHubRemote('git@gitlab.com:acme/shop.git'), isNull);
  });

  test('scanner finds compose folders to depth 3 and reads origin', () async {
    final home = await Directory.systemTemp.createTemp('wp-scan');
    addTearDown(() => home.delete(recursive: true));
    Future<void> stack(String rel, {String? origin}) async {
      final d = await Directory('${home.path}/$rel').create(recursive: true);
      await File('${d.path}/compose.yaml').writeAsString('services: {}\n');
      if (origin != null) {
        await Process.run('git', ['init', '-q'], workingDirectory: d.path);
        await Process.run('git', ['remote', 'add', 'origin', origin], workingDirectory: d.path);
      }
    }

    await stack('projects/shop', origin: 'git@github.com:acme/shop.git');
    await stack('projects/a/b/deep');
    await stack('projects/a/b/c/too-deep');
    await stack('projects/node_modules/x');
    final found = await WorkspaceScanner(home: home.path).scan(['~/projects', '~/missing']);
    expect(found.map((w) => w.name), ['deep', 'shop']);
    expect(found.last.repo, const RepoRef('acme', 'shop'));
  });

  test('scanner records repo roots and matches nested compose folders to them', () async {
    final home = await Directory.systemTemp.createTemp('wp-nest');
    addTearDown(() => home.delete(recursive: true));
    final repo = await Directory('${home.path}/projects/app').create(recursive: true);
    await Process.run('git', ['init', '-q'], workingDirectory: repo.path);
    await Process.run('git', [
      'remote',
      'add',
      'origin',
      'git@github.com:acme/app.git',
    ], workingDirectory: repo.path);
    final infra = await Directory('${repo.path}/infra').create();
    await File('${infra.path}/docker-compose.yml').writeAsString('name: app-infra # keep\nservices: {}\n');

    final scanner = WorkspaceScanner(home: home.path);
    final found = await scanner.scan(['~/projects']);
    expect(found.map((f) => f.path), [repo.path, infra.path]);
    expect(found.first.composeFile, isNull);
    expect(found.last.repoRoot, repo.path);
    expect(found.last.repo, const RepoRef('acme', 'app'));
    expect(found.last.declaredName, 'app-infra');

    await File('${infra.path}/.env').writeAsString('COMPOSE_PROJECT_NAME=from-env\n');
    expect((await scanner.inspect('~/projects/app/infra/'))!.declaredName, 'from-env');
    expect(await scanner.inspect('~/nope'), isNull);
  });

  test('autostart entry is written and removed', () async {
    final dir = await Directory.systemTemp.createTemp('wp-auto');
    addTearDown(() => dir.delete(recursive: true));
    final f = AutostartFile(env: {'XDG_CONFIG_HOME': dir.path}, executable: '/opt/workpulse/workpulse');
    await f.set(true);
    expect(f.file.readAsStringSync(), contains('Exec="/opt/workpulse/workpulse" --autostart'));
    await f.set(false);
    expect(f.file.existsSync(), isFalse);
  });
}
