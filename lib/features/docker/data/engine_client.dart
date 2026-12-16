import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:workpulse_core/workpulse_core.dart';

final _log = Logger('docker');

/// [DockerEngine] over the Engine API on the Unix socket.
///
/// Container lists are polled every [interval] (the title-bar pill reads
/// them), so a stack's state is never more than one poll stale.
class DockerEngineClient implements DockerEngine {
  DockerEngineClient({this.socketPath = '/var/run/docker.sock', this.interval = const Duration(seconds: 2)})
    : _http = HttpClient()
        ..connectionFactory = ((_, _, _) =>
            Socket.startConnect(InternetAddress(socketPath, type: InternetAddressType.unix), 0));

  final String socketPath;
  final Duration interval;
  final HttpClient _http;

  void close() => _http.close(force: true);

  /// Pings the daemon. A permission error means the user is not in the
  /// `docker` group (or has not logged in again since being added).
  Future<DockerAccess> access() async {
    try {
      await _send('GET', '/_ping');
      return DockerAccess.ok;
    } on SocketException catch (e) {
      return e.osError?.errorCode == 13 ? DockerAccess.noPermission : DockerAccess.notRunning;
    } on Object {
      return DockerAccess.notRunning;
    }
  }

  @override
  Stream<List<ContainerInfo>> watchProject(String composeProject) =>
      _poll(() => _containers(composeProject), const <ContainerInfo>[]);

  @override
  Stream<Set<String>> watchRunningProjects() => _poll(() async {
    final list = await _json('GET', '/containers/json', query: {'filters': _labelFilter(_projectLabel)});
    return {for (final c in list as List) ?(((c as Map)['Labels'] as Map?)?[_projectLabel] as String?)};
  }, const <String>{});

  /// Container events, reconnecting with backoff while the daemon is away.
  /// Cancelling returns at once, even with the request still open.
  @override
  Stream<DockerEvent> events() {
    var cancelled = false;
    StreamSubscription<String>? lines;
    Completer<void>? ended;
    late final StreamController<DockerEvent> out;

    Future<void> loop() async {
      var backoff = const Duration(seconds: 1);
      while (!cancelled) {
        try {
          final res = await _open(
            'GET',
            '/events',
            query: {
              'filters': jsonEncode({
                'type': ['container'],
              }),
            },
          );
          if (cancelled) {
            unawaited(res.detachSocket().then((s) => s.destroy(), onError: (Object _) {}));
            return;
          }
          backoff = const Duration(seconds: 1);
          final done = ended = Completer<void>();
          void finish([Object? _]) {
            if (!done.isCompleted) done.complete();
          }

          lines = res
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .listen(
                (line) {
                  if (line.trim().isEmpty) return;
                  final e = parseEvent(jsonDecode(line) as Map<String, Object?>);
                  if (e != null && !out.isClosed) out.add(e);
                },
                onError: finish,
                onDone: finish,
                cancelOnError: true,
              );
          await done.future;
        } on Object catch (e) {
          _log.fine('event stream dropped: $e');
        }
        if (cancelled) return;
        await Future<void>.delayed(backoff);
        if (backoff < const Duration(seconds: 30)) backoff *= 2;
      }
    }

    out = StreamController<DockerEvent>(
      onListen: () => unawaited(loop()),
      onCancel: () {
        cancelled = true;
        unawaited(lines?.cancel());
        if (ended case final e? when !e.isCompleted) e.complete();
      },
    );
    return out.stream;
  }

  @override
  Future<DiskUsage> systemDf() async =>
      parseDiskUsage(await _json('GET', '/system/df') as Map<String, Object?>);

  @override
  Future<AppResult<void>> restart(String containerId) => _action('/containers/$containerId/restart');

  @override
  Future<AppResult<void>> stop(String containerId) => _action('/containers/$containerId/stop');

  @override
  Stream<List<ContainerInfo>> watchStopped() => _poll(() async {
    final list = await _json(
      'GET',
      '/containers/json',
      query: {
        'all': '1',
        'filters': jsonEncode({
          'label': [_projectLabel],
          'status': ['exited', 'dead', 'created'],
        }),
      },
    ) as List;
    return [for (final raw in list.cast<Map<String, Object?>>()) parseContainer(raw)]
      ..sort((a, b) => a.project == b.project ? a.name.compareTo(b.name) : a.project.compareTo(b.project));
  }, const <ContainerInfo>[]);

  /// `DELETE /containers/{id}` without `v=1`, so anonymous volumes are kept.
  @override
  Future<AppResult<void>> remove(String containerId) async {
    try {
      final res = await _send('DELETE', '/containers/$containerId');
      if (res.statusCode == 404) return const Err(NotFoundFailure('No such container'));
      return const Ok(null);
    } on HttpException catch (e) {
      // 409: the container is running (or being removed already).
      return Err(DockerFailure(e.message.replaceFirst(RegExp(r'^Docker \d+: '), '')));
    } on Object catch (e) {
      return Err(_failure(e));
    }
  }

  @override
  Stream<String> logs(String containerId, {int tail = 200}) async* {
    final info = await _json('GET', '/containers/$containerId/json') as Map;
    final tty = (info['Config'] as Map?)?['Tty'] == true;
    final res = await _open(
      'GET',
      '/containers/$containerId/logs',
      query: {'follow': '1', 'stdout': '1', 'stderr': '1', 'tail': '$tail'},
    );
    final bytes = tty ? res : res.transform(const DockerLogDemuxer());
    yield* bytes.transform(utf8.decoder).transform(const LineSplitter());
  }

  @override
  Future<AppResult<int>> prune(PruneTarget target) async {
    final (path, query) = switch (target) {
      PruneTarget.unusedImages => (
        '/images/prune',
        {
          'filters': jsonEncode({
            'dangling': ['false'],
          }),
        },
      ),
      // `all`: everything not in use, which is what /system/df counts as
      // reclaimable (the default only drops dangling cache).
      PruneTarget.buildCache => ('/build/prune', {'all': 'true'}),
      PruneTarget.stoppedContainers => ('/containers/prune', <String, String>{}),
    };
    try {
      final j = await _json('POST', path, query: query) as Map;
      return Ok((j['SpaceReclaimed'] as num?)?.toInt() ?? 0);
    } on Object catch (e) {
      return Err(_failure(e));
    }
  }

  @override
  Future<AppResult<int>> pruneSafe() async {
    var freed = 0;
    for (final t in PruneTarget.values) {
      final r = await prune(t);
      switch (r) {
        case Ok(:final value):
          freed += value;
        case Err():
          return r;
      }
    }
    return Ok(freed);
  }

  @override
  Future<AppResult<void>> removeVolume(String name) async {
    try {
      final res = await _http
          .openUrl(
            'DELETE',
            Uri(scheme: 'http', host: 'localhost', path: '/volumes/${Uri.encodeComponent(name)}'),
          )
          .then((r) => r.close());
      final body = await res.transform(utf8.decoder).join();
      return switch (res.statusCode) {
        < 300 => const Ok(null),
        404 => const Err(NotFoundFailure('No such volume')),
        409 => Err(DockerFailure('Volume $name is in use by a container')),
        _ => Err(DockerFailure('Docker ${res.statusCode}: ${_message(body)}')),
      };
    } on Object catch (e) {
      return Err(_failure(e));
    }
  }

  /// Memory of every running container (minus page cache), in bytes.
  Future<int> runningMemory() async {
    final list = await _json('GET', '/containers/json') as List;
    final sizes = await Future.wait([
      for (final raw in list.cast<Map<String, Object?>>())
        _json(
          'GET',
          '/containers/${raw['Id']}/stats',
          query: {'stream': 'false', 'one-shot': 'true'},
        ).then((s) => memoryOf(s as Map<String, Object?>)).catchError((Object _) => 0),
    ]);
    return sizes.fold<int>(0, (a, b) => a + b);
  }

  /// Running containers' full ids and their compose project ('' outside
  /// compose), to tell which project a process on this machine belongs to.
  Future<Map<String, String>> runningProjects() async {
    final list = await _json('GET', '/containers/json') as List;
    return {
      for (final raw in list.cast<Map<String, Object?>>())
        raw['Id'] as String: ((raw['Labels'] as Map?)?[_projectLabel] as String?) ?? '',
    };
  }

  /// Where Docker keeps images and volumes (`/var/lib/docker` by default).
  Future<String?> dataRoot() async {
    try {
      return ((await _json('GET', '/info')) as Map)['DockerRootDir'] as String?;
    } on Object {
      return null;
    }
  }

  // ---------------------------------------------------------------------------

  static const _projectLabel = 'com.docker.compose.project';

  static String _labelFilter(String label) => jsonEncode({
    'label': [label],
  });

  Future<List<ContainerInfo>> _containers(String project) async {
    final list = await _json(
      'GET',
      '/containers/json',
      query: {'all': '1', 'filters': _labelFilter('$_projectLabel=$project')},
    ) as List;
    final out = await Future.wait([
      for (final raw in list.cast<Map<String, Object?>>()) _withStats(parseContainer(raw)),
    ]);
    out.sort((a, b) => a.service.compareTo(b.service));
    return out;
  }

  Future<ContainerInfo> _withStats(ContainerInfo c) async {
    if (!c.isRunning) return c;
    try {
      final s = await _json('GET', '/containers/${c.id}/stats', query: {'stream': 'false'});
      return withStats(c, s as Map<String, Object?>);
    } on Object {
      return c; // Stats are best effort; the container row still shows.
    }
  }

  /// Polls [read] every [interval]. While the daemon is unreachable it
  /// yields [empty] (so callers awaiting `.first` never hang) and keeps trying.
  Stream<T> _poll<T>(Future<T> Function() read, T empty) async* {
    while (true) {
      try {
        yield await read();
      } on Object catch (e) {
        _log.fine('docker poll failed: $e');
        yield empty;
      }
      await Future<void>.delayed(interval);
    }
  }

  Future<AppResult<void>> _action(String path) async {
    try {
      final res = await _send('POST', path);
      if (res.statusCode == 404) return const Err(NotFoundFailure('No such container'));
      return const Ok(null);
    } on Object catch (e) {
      return Err(_failure(e));
    }
  }

  AppFailure _failure(Object e) => e is SocketException
      ? const DockerFailure('Docker is not running, or /var/run/docker.sock is not accessible')
      : DockerFailure('$e');

  Future<HttpClientResponse> _open(String method, String path, {Map<String, String>? query}) async {
    final uri = Uri(scheme: 'http', host: 'localhost', path: path, queryParameters: query);
    final req = await _http.openUrl(method, uri);
    final res = await req.close();
    if (res.statusCode >= 400 && res.statusCode != 404) {
      final body = await res.transform(utf8.decoder).join();
      throw HttpException('Docker ${res.statusCode}: ${_message(body)}', uri: uri);
    }
    return res;
  }

  Future<({int statusCode, String body})> _send(
    String method,
    String path, {
    Map<String, String>? query,
  }) async {
    final res = await _open(method, path, query: query);
    return (statusCode: res.statusCode, body: await res.transform(utf8.decoder).join());
  }

  Future<Object?> _json(String method, String path, {Map<String, String>? query}) async {
    final r = await _send(method, path, query: query);
    if (r.statusCode == 404) throw HttpException('Docker 404: ${_message(r.body)}');
    return jsonDecode(r.body);
  }

  static String _message(String body) {
    try {
      return ((jsonDecode(body) as Map)['message'] as String?) ?? body;
    } on Object {
      return body;
    }
  }
}

/// Splits the multiplexed log stream (8-byte header per frame) of a
/// container without a TTY into plain bytes.
class DockerLogDemuxer extends StreamTransformerBase<List<int>, List<int>> {
  const DockerLogDemuxer();

  @override
  Stream<List<int>> bind(Stream<List<int>> stream) async* {
    var buf = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      buf.add(chunk);
      final bytes = buf.takeBytes();
      var off = 0;
      while (bytes.length - off >= 8) {
        final size = ByteData.sublistView(bytes, off + 4, off + 8).getUint32(0);
        if (bytes.length - off - 8 < size) break;
        yield Uint8List.sublistView(bytes, off + 8, off + 8 + size);
        off += 8 + size;
      }
      buf = BytesBuilder(copy: false)..add(Uint8List.sublistView(bytes, off));
    }
  }
}

// --- Parsing (pure, unit-tested) ---------------------------------------------

ContainerInfo parseContainer(Map<String, Object?> j) {
  final labels = (j['Labels'] as Map?)?.cast<String, Object?>() ?? const {};
  final names = (j['Names'] as List?)?.cast<String>() ?? const [];
  final status = (j['Status'] as String?) ?? '';
  final ports = <String>{
    for (final p in ((j['Ports'] as List?) ?? const []).cast<Map<String, Object?>>())
      if (p['PublicPort'] != null) '${p['PublicPort']}→${p['PrivatePort']}',
  }.toList();
  final state = ContainerState.values.asNameMap()[j['State']] ?? ContainerState.exited;
  return ContainerInfo(
    id: j['Id']! as String,
    name: names.isEmpty ? '' : names.first.replaceFirst('/', ''),
    service: (labels['com.docker.compose.service'] as String?) ?? '',
    image: (j['Image'] as String?) ?? '',
    project: (labels['com.docker.compose.project'] as String?) ?? '',
    state: state,
    health: status.contains('(healthy)')
        ? ContainerHealth.healthy
        : status.contains('(unhealthy)')
        ? ContainerHealth.unhealthy
        : status.contains('health: starting')
        ? ContainerHealth.starting
        : ContainerHealth.none,
    ports: ports,
  );
}

/// Adds CPU % and memory (minus page cache, like `docker stats`) from one
/// `/containers/{id}/stats?stream=false` sample.
ContainerInfo withStats(ContainerInfo c, Map<String, Object?> s) {
  num at(List<String> path) {
    Object? v = s;
    for (final k in path) {
      v = v is Map ? v[k] : null;
    }
    return v is num ? v : 0;
  }

  final cpu =
      at(['cpu_stats', 'cpu_usage', 'total_usage']) - at(['precpu_stats', 'cpu_usage', 'total_usage']);
  final sys = at(['cpu_stats', 'system_cpu_usage']) - at(['precpu_stats', 'system_cpu_usage']);
  final cpus = at(['cpu_stats', 'online_cpus']);
  final mem = memoryOf(s);
  return ContainerInfo(
    id: c.id,
    name: c.name,
    service: c.service,
    image: c.image,
    project: c.project,
    state: c.state,
    health: c.health,
    ports: c.ports,
    startedAt: c.startedAt,
    cpuPercent: sys > 0 && cpu > 0 ? cpu / sys * (cpus == 0 ? 1 : cpus) * 100 : 0,
    memoryBytes: mem,
  );
}

/// Container memory from a stats sample, minus page cache (like `docker stats`).
int memoryOf(Map<String, Object?> s) {
  num at(List<String> path) {
    Object? v = s;
    for (final k in path) {
      v = v is Map ? v[k] : null;
    }
    return v is num ? v : 0;
  }

  final stats = (s['memory_stats'] as Map?)?['stats'] as Map?;
  // cgroup v2 reports inactive_file; v1 reports total_inactive_file.
  final cache = stats?['inactive_file'] ?? stats?['total_inactive_file'];
  final mem = at(['memory_stats', 'usage']) - (cache is num ? cache : 0);
  return mem < 0 ? 0 : mem.toInt();
}

DockerEvent? parseEvent(Map<String, Object?> j) {
  final action = (j['Action'] ?? j['status']) as String? ?? '';
  final kind = switch (action) {
    'start' => DockerEventKind.start,
    'stop' => DockerEventKind.stop,
    'kill' => DockerEventKind.kill,
    'die' => DockerEventKind.die,
    'oom' => DockerEventKind.oom,
    'restart' => DockerEventKind.restart,
    'health_status: unhealthy' => DockerEventKind.healthUnhealthy,
    _ => null,
  };
  if (kind == null) return null;
  final attrs = ((j['Actor'] as Map?)?['Attributes'] as Map?)?.cast<String, Object?>() ?? const {};
  final nanos = j['timeNano'] as num?;
  return DockerEvent(
    kind: kind,
    containerId: (j['id'] ?? (j['Actor'] as Map?)?['ID']) as String? ?? '',
    containerName: (attrs['name'] as String?) ?? '',
    project: (attrs['com.docker.compose.project'] as String?) ?? '',
    at: nanos != null
        ? DateTime.fromMicrosecondsSinceEpoch(nanos ~/ 1000)
        : DateTime.fromMillisecondsSinceEpoch(((j['time'] as num?) ?? 0).toInt() * 1000),
    exitCode: int.tryParse('${attrs['exitCode']}'),
    signal: _signal('${attrs['signal']}'),
  );
}

/// `15`, or a name like `SIGTERM` / `TERM`.
int? _signal(String raw) {
  final n = int.tryParse(raw);
  if (n != null) return n;
  return switch (raw.toUpperCase().replaceFirst('SIG', '')) {
    'TERM' => 15,
    'KILL' => 9,
    'INT' => 2,
    'HUP' => 1,
    'QUIT' => 3,
    _ => null,
  };
}

DiskUsage parseDiskUsage(Map<String, Object?> j) {
  List<Map<String, Object?>> list(String k) => ((j[k] as List?) ?? const []).cast<Map<String, Object?>>();
  int n(Object? v) => v is num && v > 0 ? v.toInt() : 0;
  String? project(Map<String, Object?> m) => (m['Labels'] as Map?)?['com.docker.compose.project'] as String?;

  var images = 0, imagesFree = 0, unused = 0;
  final byImages = <String, int>{}, byVolumes = <String, int>{};
  for (final i in list('Images')) {
    final size = n(i['Size']);
    images += size;
    if (n(i['Containers']) == 0) {
      imagesFree += size;
      unused++;
    }
    final p = project(i) ?? '';
    byImages[p] = (byImages[p] ?? 0) + size;
  }
  var containers = 0, containersFree = 0, stopped = 0;
  for (final c in list('Containers')) {
    final size = n(c['SizeRw']);
    containers += size;
    if (c['State'] != 'running') {
      containersFree += size;
      stopped++;
    }
  }
  var volumes = 0, volumesFree = 0, orphaned = 0;
  final volumeList = <VolumeUsage>[];
  for (final v in list('Volumes')) {
    final usage = (v['UsageData'] as Map?) ?? const {};
    final size = n(usage['Size']);
    volumeList.add(
      VolumeUsage(
        name: v['Name'] as String? ?? '',
        size: size,
        refCount: n(usage['RefCount']),
        project: project(v),
      ),
    );
    volumes += size;
    if (n(usage['RefCount']) == 0) {
      volumesFree += size;
      orphaned++;
    }
    final p = project(v) ?? '';
    byVolumes[p] = (byVolumes[p] ?? 0) + size;
  }
  var cache = 0, cacheFree = 0;
  for (final b in list('BuildCache')) {
    final size = n(b['Size']);
    cache += size;
    if (b['InUse'] != true && b['Shared'] != true) cacheFree += size;
  }
  return DiskUsage(
    images: images,
    imagesReclaimable: imagesFree,
    containers: containers,
    containersReclaimable: containersFree,
    volumes: volumes,
    volumesReclaimable: volumesFree,
    buildCache: cache,
    buildCacheReclaimable: cacheFree,
    unusedImages: unused,
    orphanedVolumes: orphaned,
    stoppedContainers: stopped,
    byProject: {
      for (final p in {...byImages.keys, ...byVolumes.keys})
        p: ProjectDiskUsage(images: byImages[p] ?? 0, volumes: byVolumes[p] ?? 0),
    },
    volumeList: volumeList..sort((a, b) => b.size.compareTo(a.size)),
  );
}
