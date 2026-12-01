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

  @override
  Stream<DockerEvent> events() async* {
    var backoff = const Duration(seconds: 1);
    while (true) {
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
        backoff = const Duration(seconds: 1);
        await for (final line in res.transform(utf8.decoder).transform(const LineSplitter())) {
          if (line.trim().isEmpty) continue;
          final e = parseEvent(jsonDecode(line) as Map<String, Object?>);
          if (e != null) yield e;
        }
      } on Object catch (e) {
        _log.fine('event stream dropped: $e');
      }
      await Future<void>.delayed(backoff);
      if (backoff < const Duration(seconds: 30)) backoff *= 2;
    }
  }

  @override
  Future<DiskUsage> systemDf() async =>
      parseDiskUsage(await _json('GET', '/system/df') as Map<String, Object?>);

  @override
  Future<AppResult<void>> restart(String containerId) => _action('/containers/$containerId/restart');

  @override
  Future<AppResult<void>> stop(String containerId) => _action('/containers/$containerId/stop');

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
      PruneTarget.buildCache => ('/build/prune', <String, String>{}),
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
  final mem = at(['memory_stats', 'usage']) - at(['memory_stats', 'stats', 'inactive_file']);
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
    memoryBytes: mem < 0 ? 0 : mem.toInt(),
  );
}

DockerEvent? parseEvent(Map<String, Object?> j) {
  final action = (j['Action'] ?? j['status']) as String? ?? '';
  final kind = switch (action) {
    'start' => DockerEventKind.start,
    'stop' => DockerEventKind.stop,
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
  );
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
  for (final v in list('Volumes')) {
    final usage = (v['UsageData'] as Map?) ?? const {};
    final size = n(usage['Size']);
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
  );
}
