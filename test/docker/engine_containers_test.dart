import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/features/docker/data/engine_client.dart';
import 'package:workpulse_core/workpulse_core.dart';

/// A stand-in Docker daemon on a temporary Unix socket that records requests.
class _Daemon {
  _Daemon._(this._server, this._dir, this.socketPath);

  static Future<_Daemon> start(Future<void> Function(HttpRequest req) handle) async {
    final dir = await Directory.systemTemp.createTemp('wp-docker');
    final path = '${dir.path}/docker.sock';
    final server = await HttpServer.bind(InternetAddress(path, type: InternetAddressType.unix), 0);
    final d = _Daemon._(server, dir, path);
    server.listen((req) async {
      d.requests.add(req.uri);
      d.methods.add(req.method);
      await handle(req);
      await req.response.close();
    });
    return d;
  }

  final HttpServer _server;
  final Directory _dir;
  final String socketPath;
  final requests = <Uri>[];
  final methods = <String>[];

  Future<void> stop() async {
    await _server.close(force: true);
    await _dir.delete(recursive: true);
  }
}

Map<String, Object?> _row(String id, String project, String state) => {
  'Id': id,
  'Names': ['/$project-$id-1'],
  'Image': 'redis:7',
  'State': state,
  'Status': 'Exited (0) 2 hours ago',
  'Labels': {'com.docker.compose.project': project, 'com.docker.compose.service': id},
};

void main() {
  // flutter_test installs an HttpClient that answers 400 to everything;
  // these tests talk to a real (local) socket.
  setUp(() => HttpOverrides.global = null);

  test('watchStopped asks for stopped compose containers and sorts them by project', () async {
    final daemon = await _Daemon.start((req) async {
      req.response.headers.contentType = ContentType.json;
      req.response.write(
        jsonEncode([
          _row('web', 'zeta', 'exited'),
          _row('db', 'alpha', 'dead'),
          _row('job', 'alpha', 'created'),
        ]),
      );
    });
    final engine = DockerEngineClient(socketPath: daemon.socketPath);
    addTearDown(() async {
      engine.close();
      await daemon.stop();
    });

    final list = await engine.watchStopped().first;
    expect(list.map((c) => c.name), ['alpha-db-1', 'alpha-job-1', 'zeta-web-1']);
    expect(list.every((c) => c.isStopped), isTrue);

    final q = daemon.requests.single.queryParameters;
    expect(q['all'], '1');
    expect(jsonDecode(q['filters']!), {
      'label': ['com.docker.compose.project'],
      'status': ['exited', 'dead', 'created'],
    });
  });

  test('remove sends DELETE without v=1 (volumes kept) and reports Docker errors', () async {
    final daemon = await _Daemon.start((req) async {
      final id = req.uri.pathSegments.last;
      req.response.statusCode = switch (id) {
        'gone' => 404,
        'busy' => 409,
        _ => 204,
      };
      if (id == 'busy') {
        req.response.write(jsonEncode({'message': 'You cannot remove a running container busy'}));
      }
    });
    final engine = DockerEngineClient(socketPath: daemon.socketPath);
    addTearDown(() async {
      engine.close();
      await daemon.stop();
    });

    expect((await engine.remove('abc')).isOk, isTrue);
    expect(daemon.methods.first, 'DELETE');
    expect(daemon.requests.first.path, '/containers/abc');
    expect(daemon.requests.first.queryParameters.containsKey('v'), isFalse);

    expect((await engine.remove('gone')).errorOrNull, isA<NotFoundFailure>());
    expect((await engine.remove('busy')).errorOrNull?.message, 'You cannot remove a running container busy');
  });
}
