import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

/// status.json schema written by this agent.
const statusSchemaVersion = 1;

/// `runners[].state` values (see the wp-agent file contract).
enum RunnerState { starting, idle, busy, restarting, error, stopped }

class HostCapability {
  HostCapability({required this.cpus, required this.memoryMb, required this.arch, required this.os});
  final int cpus;
  final int memoryMb;
  final String arch;
  final String os;
}

class HostLoad {
  HostLoad({this.load1, this.cpuPercent, this.memoryUsedPercent});
  final double? load1;
  final double? cpuPercent;
  final double? memoryUsedPercent;

  Map<String, Object?> toJson() => {
    'load1': load1,
    'cpuPercent': cpuPercent,
    'memoryUsedPercent': memoryUsedPercent,
  };
}

/// Reads host size and load. Inside the agent container `/proc/loadavg` and `/proc/meminfo` are the
/// host kernel's values (they are not namespaced), so this reports the host.
abstract interface class HostProbe {
  HostCapability capability();
  HostLoad load();
}

class ProcHostProbe implements HostProbe {
  ProcHostProbe({this.procRoot = '/proc'});
  final String procRoot;

  @override
  HostCapability capability() {
    final mem = _meminfo();
    return HostCapability(
      cpus: Platform.numberOfProcessors,
      memoryMb: (mem['MemTotal'] ?? 0) ~/ 1024,
      arch: _arch(),
      os: Platform.operatingSystem,
    );
  }

  @override
  HostLoad load() {
    double? load1;
    try {
      load1 = double.tryParse(File('$procRoot/loadavg').readAsStringSync().split(' ').first);
    } on FileSystemException {
      load1 = null;
    }
    final mem = _meminfo();
    final total = mem['MemTotal'];
    final avail = mem['MemAvailable'];
    double? used;
    if (total != null && avail != null && total > 0) {
      used = ((total - avail) * 1000 / total).round() / 10;
    }
    return HostLoad(load1: load1, memoryUsedPercent: used);
  }

  /// kB values from /proc/meminfo.
  Map<String, int> _meminfo() {
    try {
      final out = <String, int>{};
      for (final line in File('$procRoot/meminfo').readAsLinesSync()) {
        final m = RegExp(r'^(\w+):\s+(\d+)').firstMatch(line);
        if (m != null) out[m.group(1)!] = int.parse(m.group(2)!);
      }
      return out;
    } on FileSystemException {
      return const {};
    }
  }

  static String _arch() {
    final abi = Abi.current();
    if (abi == Abi.linuxX64 || abi == Abi.macosX64 || abi == Abi.windowsX64) return 'x64';
    if (abi == Abi.linuxArm64 || abi == Abi.macosArm64 || abi == Abi.windowsArm64) return 'arm64';
    return abi.toString().split('_').last;
  }
}

class RunnerStatus {
  RunnerStatus({
    required this.name,
    required this.slotId,
    required this.repo,
    required this.cls,
    required this.state,
    required this.since,
    required this.jobsCompleted,
    this.lastError,
  });
  final String name;
  final String slotId;
  final String repo;
  final String cls;
  final RunnerState state;
  final DateTime since;
  final int jobsCompleted;
  final String? lastError;

  Map<String, Object?> toJson() => {
    'name': name,
    'slotId': slotId,
    'repo': repo,
    'class': cls,
    'state': state.name,
    'since': isoUtc(since),
    'jobsCompleted': jobsCompleted,
    'lastError': lastError,
  };
}

class AgentError {
  AgentError(this.at, this.message);
  final DateTime at;
  final String message;
  Map<String, Object?> toJson() => {'at': isoUtc(at), 'message': message};
}

class AgentStatus {
  AgentStatus({
    required this.hostId,
    required this.hostName,
    required this.agentVersion,
    required this.appliedConfigVersion,
    required this.updatedAt,
    required this.startedAt,
    required this.capability,
    required this.classes,
    required this.load,
    required this.slots,
    required this.runners,
    required this.refusedRepos,
    required this.errors,
  });

  final String hostId;
  final String hostName;
  final String agentVersion;
  final int? appliedConfigVersion;
  final DateTime updatedAt;
  final DateTime startedAt;
  final HostCapability capability;
  final List<String> classes;
  final HostLoad load;
  final Map<String, int> slots;
  final List<RunnerStatus> runners;

  /// repo -> reason.
  final Map<String, String> refusedRepos;
  final List<AgentError> errors;

  Map<String, Object?> toJson() => {
    'schemaVersion': statusSchemaVersion,
    'hostId': hostId,
    'hostName': hostName,
    'agentVersion': agentVersion,
    'appliedConfigVersion': appliedConfigVersion,
    'updatedAt': isoUtc(updatedAt),
    'startedAt': isoUtc(startedAt),
    'capability': {
      'cpus': capability.cpus,
      'memoryMb': capability.memoryMb,
      'arch': capability.arch,
      'os': capability.os,
      'classes': classes,
    },
    'load': load.toJson(),
    // Auto capacity gating is #57; the skeleton always accepts work.
    'gate': null,
    'slots': slots,
    'runners': [for (final r in runners) r.toJson()],
    // Priority dispatch is #58.
    'queuedJobs': const <Object>[],
    'refusedRepos': [
      for (final e in refusedRepos.entries) {'repo': e.key, 'reason': e.value},
    ],
    'errors': [for (final e in errors) e.toJson()],
  };
}

/// `2026-12-08T10:00:00Z` (UTC, whole seconds).
String isoUtc(DateTime t) {
  final s = t.toUtc().toIso8601String();
  final dot = s.indexOf('.');
  return '${dot == -1 ? s.replaceAll('Z', '') : s.substring(0, dot)}Z';
}

abstract interface class StatusSink {
  Future<void> write(AgentStatus status);
}

/// Writes status.json atomically (tmp file + rename in the same directory).
class FileStatusSink implements StatusSink {
  FileStatusSink(this.path);
  final String path;

  @override
  Future<void> write(AgentStatus status) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    final tmp = File('$path.tmp');
    await tmp.writeAsString('${const JsonEncoder.withIndent('  ').convert(status.toJson())}\n', flush: true);
    await tmp.rename(path);
  }
}
