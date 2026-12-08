import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:workpulse_core/workpulse_core.dart'
    show
        CapacityConfig,
        autoSlots,
        gateReason,
        LoadSample,
        parseCpuCount,
        parseDf,
        parseLoadavg,
        parseMeminfo;

import 'docker.dart';
import 'status.dart';

const _gib = 1024 * 1024 * 1024;

/// Reads host size and load from `/proc`.
///
/// Inside the agent container `/proc/cpuinfo`, `/proc/loadavg` and `/proc/meminfo` are the host
/// kernel's files (they are not namespaced and there is no lxcfs), so this reports the host, not
/// the agent container's cgroup limits.
abstract interface class HostProbe {
  HostCapability capability();
  HostLoad load();
}

class ProcHostProbe implements HostProbe {
  ProcHostProbe({this.procRoot = '/proc'});
  final String procRoot;

  @override
  HostCapability capability() {
    final cpus = parseCpuCount(_read('cpuinfo') ?? '');
    final mem = parseMeminfo(_read('meminfo') ?? '');
    return HostCapability(
      cpus: cpus > 0 ? cpus : Platform.numberOfProcessors,
      memoryMb: mem.total ~/ (1024 * 1024),
      arch: hostArch(),
      os: Platform.operatingSystem,
    );
  }

  @override
  HostLoad load() {
    final load1 = parseLoadavg(_read('loadavg') ?? '')?.load1;
    final mem = parseMeminfo(_read('meminfo') ?? '');
    final used = mem.total > 0 ? (mem.used * 1000 / mem.total).round() / 10 : null;
    return HostLoad(load1: load1, memoryUsedPercent: used);
  }

  String? _read(String name) {
    try {
      return File('$procRoot/$name').readAsStringSync();
    } on FileSystemException {
      return null;
    }
  }

  static String hostArch() {
    final abi = Abi.current();
    if (abi == Abi.linuxX64 || abi == Abi.macosX64 || abi == Abi.windowsX64) return 'x64';
    if (abi == Abi.linuxArm64 || abi == Abi.macosArm64 || abi == Abi.windowsArm64) return 'arm64';
    return abi.toString().split('_').last;
  }
}

/// Size and free space of the filesystem that holds the Docker data root.
class DockerDisk {
  DockerDisk({required this.rootDir, required this.totalBytes, required this.freeBytes});
  final String? rootDir;
  final int totalBytes;
  final int freeBytes;

  double get totalGb => _round1(totalBytes / _gib);
  double get freeGb => _round1(freeBytes / _gib);
}

/// Measures free space on the Docker data root; null when it cannot be measured (the gate then
/// ignores disk).
abstract interface class DiskProbe {
  Future<DockerDisk?> measure();
}

/// How [DockerDiskProbe] measures, for `--probe` and the README.
const diskProbeMethod = 'df -Pk / in a throwaway labelled container (no mounts, --network none)';

/// The agent talks to the host daemon through its socket and cannot stat host paths. A container's
/// root filesystem on the overlay2 / overlayfs storage drivers reports the filesystem that holds
/// the data root (`<DockerRootDir>/overlay2`), so `df /` inside a short-lived helper container is
/// the data root's free space, without any host mount. The helper uses the slots' dind image
/// (already pulled), is labelled `workpulse.agent=1` / `workpulse.role=probe` and removed at once.
///
/// Other storage drivers (btrfs, zfs, devicemapper) report the container's own snapshot instead;
/// on such hosts set `capacity.minDiskFreeGb` to 0 if the number is not meaningful.
class DockerDiskProbe implements DiskProbe {
  DockerDiskProbe({this.executable = 'docker', this.helperImage = 'docker:dind'});
  final String executable;
  final String helperImage;

  @override
  Future<DockerDisk?> measure() async {
    final info = await Process.run(executable, [
      'info',
      '--format',
      '{{.DockerRootDir}}',
    ], stdoutEncoding: utf8);
    final rootDir = info.exitCode == 0 ? (info.stdout as String).trim() : null;
    final r = await Process.run(executable, [
      'run',
      '--rm',
      '--label',
      '$agentLabel=1',
      '--label',
      'workpulse.role=probe',
      '--network',
      'none',
      '--log-driver',
      'none',
      '--entrypoint',
      'df',
      helperImage,
      '-Pk',
      '/',
    ], stdoutEncoding: utf8);
    if (r.exitCode != 0) {
      throw DockerException('disk probe: ${(r.stderr as String).trim()}');
    }
    final df = parseDf(r.stdout as String, blockSize: 1024);
    if (df.isEmpty) throw DockerException('disk probe: unexpected df output');
    return DockerDisk(
      rootDir: rootDir == null || rootDir.isEmpty ? null : rootDir,
      totalBytes: df.first.size,
      freeBytes: df.first.available,
    );
  }
}

/// `wp_agent --probe`: what this host offers and what the capacity rules make of it.
Future<Map<String, Object?>> probeReport({
  required HostProbe host,
  required DiskProbe disk,
  required CapacityConfig capacity,
  String? capacitySource,
}) async {
  final cap = host.capability();
  final load = host.load();
  DockerDisk? d;
  String? diskError;
  try {
    d = await disk.measure();
  } on Object catch (e) {
    diskError = '$e';
  }
  final ramGb = cap.memoryMb / 1024;
  return {
    'cpus': cap.cpus,
    'memoryMb': cap.memoryMb,
    'memoryGb': _round1(ramGb),
    'arch': cap.arch,
    'os': cap.os,
    'disk': {
      'dockerRootDir': d?.rootDir,
      'totalGb': d?.totalGb,
      'freeGb': d?.freeGb,
      'method': diskProbeMethod,
      'error': ?diskError,
    },
    'load': load.withDisk(d?.freeGb).toJson(),
    'capacity': {
      'source': capacitySource ?? 'defaults',
      ...capacity.toJson(),
      'autoSlots': autoSlots(cores: cap.cpus, ramGb: ramGb, config: capacity),
      'slotLimit': capacity.slotLimit(cores: cap.cpus, ramGb: ramGb),
      // The --cpus / --memory every runner and dind container gets.
      'jobCpus': capacity.jobCpus(cap.cpus),
      'jobMemoryMb': capacity.jobMemoryMb,
    },
    'gate': gateReason(
      cores: cap.cpus,
      load: LoadSample(load1: load.load1, memoryUsedPercent: load.memoryUsedPercent, diskFreeGb: d?.freeGb),
      config: capacity,
    ),
  };
}

double _round1(double v) => (v * 10).round() / 10;
