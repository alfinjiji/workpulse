import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  group('autoSlots', () {
    test('defaults: 2 cores and 4 GB per job, 1 core and 2 GB reserved', () {
      // cpu: (16-1)/2 = 7.5, ram: (64-2)/4 = 15.5 -> 7
      expect(autoSlots(cores: 16, ramGb: 64), 7);
      // cpu: (8-1)/2 = 3.5, ram: (32-2)/4 = 7.5 -> 3
      expect(autoSlots(cores: 8, ramGb: 32), 3);
      // RAM bound: cpu (32-1)/2 = 15.5, ram (16-2)/4 = 3.5 -> 3
      expect(autoSlots(cores: 32, ramGb: 16), 3);
    });

    test('floors the smaller bound and never goes below 1', () {
      expect(autoSlots(cores: 8, ramGb: 7.6), 1); // ram (7.6-2)/4 = 1.4
      expect(autoSlots(cores: 2, ramGb: 4), 1); // cpu 0.5, ram 0.5
      expect(autoSlots(cores: 1, ramGb: 1), 1); // negative bounds
      expect(autoSlots(cores: 0, ramGb: 0), 1);
    });

    test('reserves and per-job budget are configurable', () {
      const c = CapacityConfig(cpuPerJob: 1, ramPerJobGb: 2, reserveCpu: 0, reserveRamGb: 0);
      expect(autoSlots(cores: 8, ramGb: 32, config: c), 8);
      const big = CapacityConfig(reserveCpu: 4, reserveRamGb: 8);
      expect(autoSlots(cores: 16, ramGb: 64, config: big), 6); // cpu 6, ram 14
    });
  });

  group('CapacityConfig', () {
    test('missing keys default; unknown keys are ignored', () {
      final c = CapacityConfig.fromJson({'futureKey': true});
      expect(c.slotsMode, SlotsMode.fixed);
      expect(c.slots, isNull);
      expect((c.cpuPerJob, c.ramPerJobGb, c.reserveCpu, c.reserveRamGb), (2.0, 4.0, 1.0, 2.0));
      expect((c.loadFactor, c.maxMemoryUsedPercent, c.minDiskFreeGb), (0.8, 85.0, 15.0));
      expect(c.jobMemoryMb, 4096);
    });

    test('parses every key and round-trips', () {
      final j = {
        'slotsMode': 'auto',
        'slots': 3,
        'cpuPerJob': 1.5,
        'ramPerJobGb': 3,
        'reserveCpu': 2,
        'reserveRamGb': 4,
        'loadFactor': 0.9,
        'maxMemoryUsedPercent': 90,
        'minDiskFreeGb': 20,
      };
      final c = CapacityConfig.fromJson(j);
      expect(c.slotsMode, SlotsMode.auto);
      expect(c.cpuPerJob, 1.5);
      expect(c.jobMemoryMb, 3072);
      expect(CapacityConfig.fromJson(c.toJson()).toJson(), c.toJson());
    });

    test('rejects wrong types and out-of-range values', () {
      for (final bad in <Map<String, Object?>>[
        {'slotsMode': 'dynamic'},
        {'slots': 0},
        {'slots': '2'},
        {'cpuPerJob': 0},
        {'ramPerJobGb': -1},
        {'reserveCpu': -1},
        {'loadFactor': 'high'},
        {'maxMemoryUsedPercent': 120},
      ]) {
        expect(() => CapacityConfig.fromJson(bad), throwsFormatException, reason: '$bad');
      }
    });

    test('slotLimit: fixed override wins, fixed without slots is uncapped, auto uses the hardware', () {
      expect(const CapacityConfig().slotLimit(cores: 16, ramGb: 64), isNull);
      expect(const CapacityConfig(slots: 2).slotLimit(cores: 16, ramGb: 64), 2);
      expect(const CapacityConfig(slotsMode: SlotsMode.auto).slotLimit(cores: 16, ramGb: 64), 7);
      // auto ignores a stale `slots` value
      expect(const CapacityConfig(slotsMode: SlotsMode.auto, slots: 1).slotLimit(cores: 16, ramGb: 64), 7);
    });

    test('per-job cpus are capped at the host cores', () {
      expect(const CapacityConfig(cpuPerJob: 4).jobCpus(2), 2);
      expect(const CapacityConfig().jobCpus(8), 2);
    });
  });

  group('gateReason', () {
    const c = CapacityConfig();

    test('open under normal load and when values are unknown', () {
      expect(
        gateReason(
          cores: 8,
          load: const LoadSample(load1: 2, memoryUsedPercent: 40, diskFreeGb: 100),
          config: c,
        ),
        isNull,
      );
      expect(gateReason(cores: 8, load: const LoadSample(), config: c), isNull);
    });

    test('closes on load >= factor x cores, memory >= 85 % and disk free <= 15 GB', () {
      expect(
        gateReason(cores: 8, load: const LoadSample(load1: 6.4), config: c),
        'load 6.40 >= 6.40 (0.80 x 8 cores)',
      );
      expect(gateReason(cores: 8, load: const LoadSample(load1: 6.39), config: c), isNull);
      expect(
        gateReason(cores: 8, load: const LoadSample(memoryUsedPercent: 85), config: c),
        'memory 85% >= 85%',
      );
      expect(
        gateReason(cores: 8, load: const LoadSample(diskFreeGb: 15), config: c),
        'disk free 15 GB <= 15 GB',
      );
      expect(gateReason(cores: 8, load: const LoadSample(diskFreeGb: 15.5), config: c), isNull);
    });

    test('joins several reasons; thresholds are configurable', () {
      expect(
        gateReason(cores: 4, load: const LoadSample(load1: 4, memoryUsedPercent: 91.5), config: c),
        'load 4 >= 3.20 (0.80 x 4 cores); memory 91.50% >= 85%',
      );
      const loose = CapacityConfig(loadFactor: 2, maxMemoryUsedPercent: 95, minDiskFreeGb: 5);
      expect(
        gateReason(
          cores: 4,
          load: const LoadSample(load1: 4, memoryUsedPercent: 91.5, diskFreeGb: 10),
          config: loose,
        ),
        isNull,
      );
      expect(diskBelowThreshold(const LoadSample(diskFreeGb: 10), c), isTrue);
      expect(diskBelowThreshold(const LoadSample(diskFreeGb: 10), loose), isFalse);
    });
  });

  group('proc parsers', () {
    test('parseLoadavg', () {
      final l = parseLoadavg('0.81 0.50 0.40 1/200 1234\n')!;
      expect((l.load1, l.load5, l.load15), (0.81, 0.5, 0.4));
      expect(parseLoadavg(''), isNull);
      expect(parseLoadavg('a b c'), isNull);
    });

    test('parseCpuCount counts processor blocks', () {
      expect(parseCpuCount('processor\t: 0\nmodel name\t: x\n\nprocessor\t: 1\nmodel name\t: x\n'), 2);
      expect(parseCpuCount('garbage'), 0);
    });

    test('parseDf scales 1K blocks', () {
      final e = parseDf(
        'Filesystem 1024-blocks Used Available Capacity Mounted on\noverlay 100 60 40 60% /\n',
        blockSize: 1024,
      ).single;
      expect((e.size, e.used, e.available), (102400, 61440, 40960));
    });
  });
}
