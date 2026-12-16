import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:workpulse/features/agents/data/ollama_local_model.dart';
import 'package:workpulse/features/agents/data/resource_governor.dart';
import 'package:workpulse_core/workpulse_core.dart';

const gb = 1024 * 1024 * 1024;

ResourceSnapshot snap({required int freeMb}) => ResourceSnapshot(
  memTotal: 8 * gb,
  memUsed: 8 * gb - freeMb * 1024 * 1024,
  memDocker: 0,
  diskTotal: 1,
  diskUsed: 0,
  diskDocker: 0,
  at: DateTime(2026),
);

void main() {
  group('ResourceGovernor', () {
    ResourceGovernor governor({
      int concurrency = 1,
      bool lowRam = true,
      bool battery = true,
      Stream<ResourceSnapshot>? resources,
      BatteryState? batteryState,
    }) => ResourceGovernor(
      concurrency: () => concurrency,
      pauseLowRam: () => lowRam,
      pauseOnBattery: () => battery,
      resources: resources,
      battery: () async => batteryState,
    );

    test('a second coding run waits for the slot at concurrency 1', () async {
      final g = governor();
      final release1 = await g.codingSlot();
      var second = false;
      final waiting = g.codingSlot().then((r) {
        second = true;
        return r;
      });
      await pumpEventQueue();
      expect((g.activeCoding, g.waitingCoding, second), (1, 1, false));
      release1();
      release1(); // releasing twice is harmless
      final release2 = await waiting;
      expect((g.activeCoding, g.waitingCoding, second), (1, 0, true));
      release2();
      expect(g.activeCoding, 0);
    });

    test('two coding runs at once at concurrency 2', () async {
      final g = governor(concurrency: 2);
      await g.codingSlot();
      await g.codingSlot();
      expect((g.activeCoding, g.waitingCoding), (2, 0));
    });

    test('checks and the local model never overlap', () async {
      final g = governor();
      final log = <String>[];
      final gate = Completer<void>();
      final checks = g.heavy(() async {
        log.add('checks start');
        await gate.future;
        log.add('checks end');
      });
      final model = g.heavy(() async => log.add('model'));
      await pumpEventQueue();
      expect(log, ['checks start']);
      expect(g.heavyBusy, isTrue);
      gate.complete();
      await Future.wait([checks, model]);
      expect(log, ['checks start', 'checks end', 'model']);
      expect(g.heavyBusy, isFalse);
    });

    test('a failing heavy job frees the slot', () async {
      final g = governor();
      await expectLater(g.heavy<void>(() async => throw StateError('x')), throwsStateError);
      expect(await g.heavy(() async => 1), 1);
    });

    test('pauses below 1.2 GB free memory, unless the setting is off', () async {
      final ctrl = StreamController<ResourceSnapshot>();
      final g = governor(resources: ctrl.stream);
      expect(await g.pauseReason(), isNull);
      ctrl.add(snap(freeMb: 900));
      await pumpEventQueue();
      expect(await g.pauseReason(), contains('1.2 GB'));
      ctrl.add(snap(freeMb: 3000));
      await pumpEventQueue();
      expect(await g.pauseReason(), isNull);
      ctrl.add(snap(freeMb: 900));
      await pumpEventQueue();
      final off = governor(lowRam: false, resources: Stream.value(snap(freeMb: 100)));
      await pumpEventQueue();
      expect(await off.pauseReason(), isNull);
      await ctrl.close();
    });

    test('pauses while the CPU stays above 90% for a minute, only when asked to', () async {
      ResourceSnapshot cpu(double pct, int sec) => ResourceSnapshot(
        memTotal: 8 * gb,
        memUsed: 2 * gb,
        memDocker: 0,
        diskTotal: 1,
        diskUsed: 0,
        diskDocker: 0,
        at: DateTime(2026).add(Duration(seconds: sec)),
        cpu: CpuLoad(total: pct / 100),
      );
      final busy = [for (var s = 0; s <= 60; s += 15) cpu(97, s)];
      final on = ResourceGovernor(
        concurrency: () => 1,
        pauseLowRam: () => false,
        pauseOnBattery: () => false,
        pauseHighCpu: () => true,
        resources: Stream.fromIterable(busy),
      );
      await pumpEventQueue();
      expect(await on.pauseReason(), contains('CPU above 90%'));

      final spike = ResourceGovernor(
        concurrency: () => 1,
        pauseLowRam: () => false,
        pauseOnBattery: () => false,
        pauseHighCpu: () => true,
        resources: Stream.fromIterable([cpu(97, 0), cpu(40, 30), cpu(97, 60)]),
      );
      await pumpEventQueue();
      expect(await spike.pauseReason(), isNull);

      final off = ResourceGovernor(
        concurrency: () => 1,
        pauseLowRam: () => false,
        pauseOnBattery: () => false,
        resources: Stream.fromIterable(busy),
      );
      await pumpEventQueue();
      expect(await off.pauseReason(), isNull);
    });

    test('pauses on battery below 30% while discharging', () async {
      expect(await governor(batteryState: (percent: 20, discharging: true)).pauseReason(), contains('30%'));
      expect(await governor(batteryState: (percent: 20, discharging: false)).pauseReason(), isNull);
      expect(await governor(batteryState: (percent: 80, discharging: true)).pauseReason(), isNull);
      expect(
        await governor(battery: false, batteryState: (percent: 5, discharging: true)).pauseReason(),
        isNull,
      );
    });

    test('reads the battery from /sys/class/power_supply', () async {
      final root = Directory.systemTemp.createTempSync('wp-power-');
      addTearDown(() => root.deleteSync(recursive: true));
      expect(await readBattery(root: root.path), isNull);
      Directory('${root.path}/AC').createSync();
      File('${root.path}/AC/type').writeAsStringSync('Mains\n');
      Directory('${root.path}/BAT0').createSync();
      File('${root.path}/BAT0/type').writeAsStringSync('Battery\n');
      File('${root.path}/BAT0/capacity').writeAsStringSync('27\n');
      File('${root.path}/BAT0/status').writeAsStringSync('Discharging\n');
      expect(await readBattery(root: root.path), (percent: 27, discharging: true));
    });
  });

  group('Ollama', () {
    late List<http.Request> requests;
    MockClient ollama({
      List<String> models = const ['qwen3:1.7b'],
      String reply = '{"size":"M","role":"dev"}',
    }) => MockClient((req) async {
      requests.add(req);
      if (req.url.path == '/api/tags') {
        return http.Response(
          jsonEncode({
            'models': [
              for (final m in models) {'name': m},
            ],
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({
          'message': {'role': 'assistant', 'content': reply},
        }),
        200,
      );
    });
    setUp(() => requests = []);

    test('present: a small, short-lived JSON chat, answer parsed', () async {
      final model = OllamaLocalModel(model: () => 'qwen3:1.7b', client: ollama());
      expect(await model.available(), isTrue);
      final r = await model.json(
        const LocalPrompt(system: 'Triage.', user: 'Bulk download', maxOutputTokens: 64),
      );
      expect((r as Ok<Map<String, Object?>, AppFailure>).value, {'size': 'M', 'role': 'dev'});
      final body = jsonDecode(requests.last.body) as Map<String, Object?>;
      expect(body['format'], 'json');
      expect(body['keep_alive'], '60s');
      expect(body['stream'], false);
      expect(body['options'], {'num_ctx': 2048, 'num_thread': 4, 'num_predict': 64});
    });

    test('a model that is not pulled is not available', () async {
      expect(await OllamaLocalModel(model: () => 'llama3.2:1b', client: ollama()).available(), isFalse);
    });

    test('absent: falls back to Haiku through Claude Code, text only', () async {
      final down = MockClient((_) async => throw const SocketException('refused'));
      final runtime = FakeAgentRuntime(
        script: (inv) => [
          const RunResult(text: 'Sure:\n```json\n{"size": "S"}\n```', sessionId: 's', usage: TokenUsage.zero),
        ],
      );
      final local = FallbackLocalModel(
        local: OllamaLocalModel(model: () => 'qwen3:1.7b', client: down),
        runtime: runtime,
      );
      expect(await local.available(), isFalse);
      final r = await local.json(const LocalPrompt(system: 'Triage.', user: 'Bulk download'));
      expect((r as Ok<Map<String, Object?>, AppFailure>).value, {'size': 'S'});
      final inv = runtime.invocations.single;
      expect((inv.model, inv.allowedTools.length, inv.maxTurns), (ModelTier.haiku, 0, 1));
    });

    test('present: Ollama answers and Haiku is not used', () async {
      final runtime = FakeAgentRuntime();
      final local = FallbackLocalModel(
        local: OllamaLocalModel(model: () => 'qwen3:1.7b', client: ollama()),
        runtime: runtime,
      );
      expect(await local.json(const LocalPrompt(system: 's', user: 'u')), isA<Ok<Object?, Object?>>());
      expect(runtime.invocations, isEmpty);
    });

    test('a reply that is not JSON is an error', () {
      expect(parseJsonReply('no idea'), isA<Err<Object?, Object?>>());
      expect((parseJsonReply('{"a":1}') as Ok<Object?, Object?>).value, {'a': 1});
    });
  });
}
