import 'dart:convert';
import 'dart:io';

import 'package:workpulse_core/workpulse_core.dart' show ClassSlots, DispatchJob;

/// status.json schema written by this agent.
const statusSchemaVersion = 1;

/// `runners[].state` values (see the wp-agent file contract).
enum RunnerState { starting, idle, busy, restarting, error, stopped }

class HostCapability {
  HostCapability({
    required this.cpus,
    required this.memoryMb,
    required this.arch,
    required this.os,
    this.diskFreeGb,
  });
  final int cpus;
  final int memoryMb;
  final String arch;
  final String os;

  /// Free GiB on the Docker data root; null when not measured.
  final double? diskFreeGb;

  double get memoryGb => memoryMb / 1024;

  HostCapability withDisk(double? diskFreeGb) =>
      HostCapability(cpus: cpus, memoryMb: memoryMb, arch: arch, os: os, diskFreeGb: diskFreeGb);
}

class HostLoad {
  HostLoad({this.load1, this.cpuPercent, this.memoryUsedPercent, this.diskFreeGb});
  final double? load1;
  final double? cpuPercent;
  final double? memoryUsedPercent;
  final double? diskFreeGb;

  HostLoad withDisk(double? diskFreeGb) => HostLoad(
    load1: load1,
    cpuPercent: cpuPercent,
    memoryUsedPercent: memoryUsedPercent,
    diskFreeGb: diskFreeGb,
  );

  Map<String, Object?> toJson() => {
    'load1': load1,
    'cpuPercent': cpuPercent,
    'memoryUsedPercent': memoryUsedPercent,
    'diskFreeGb': diskFreeGb,
  };
}

/// `status.json` → `capacity` (config schema 2 only).
class CapacityStatus {
  CapacityStatus({
    required this.slotsMode,
    required this.slotLimit,
    required this.activeSlots,
    required this.cpusPerJob,
    required this.memoryMbPerJob,
  });
  final String slotsMode;
  final int? slotLimit;
  final int activeSlots;
  final double? cpusPerJob;
  final int? memoryMbPerJob;

  Map<String, Object?> toJson() => {
    'slotsMode': slotsMode,
    'slotLimit': slotLimit,
    'activeSlots': activeSlots,
    'cpusPerJob': cpusPerJob,
    'memoryMbPerJob': memoryMbPerJob,
  };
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
    this.priorityClass,
    this.job,
    this.startedAt,
  });
  final String name;
  final String slotId;
  final String repo;
  final String cls;
  final RunnerState state;
  final DateTime since;
  final int jobsCompleted;
  final String? lastError;

  /// Priority dispatch: the class and queued job it was registered for, and when it started.
  final String? priorityClass;
  final DispatchJob? job;
  final DateTime? startedAt;

  Map<String, Object?> toJson() => {
    'name': name,
    'slotId': slotId,
    'repo': repo,
    'class': cls,
    'state': state.name,
    'since': isoUtc(since),
    'jobsCompleted': jobsCompleted,
    'lastError': lastError,
    'priorityClass': priorityClass,
    'job': job == null ? null : {'id': job!.jobId, 'runId': job!.runId, 'name': job!.name},
    'startedAt': startedAt == null ? null : isoUtc(startedAt!),
  };
}

/// `status.json` → `queuedJobs[]`.
class QueuedJobStatus {
  QueuedJobStatus(this.job, {required this.dispatched, this.reason});
  final DispatchJob job;
  final bool dispatched;
  final String? reason;

  Map<String, Object?> toJson(DateTime now) => {
    'repo': job.repo,
    'runId': job.runId,
    'jobId': job.jobId,
    'name': job.name,
    'class': job.runnerLabel,
    'priority': job.priorityClass,
    'queuedAt': isoUtc(job.createdAt),
    'waitSeconds': now.difference(job.createdAt).inSeconds,
    'dispatched': dispatched,
    'reason': reason,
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
    this.gate,
    this.capacity,
    required this.slots,
    required this.runners,
    required this.refusedRepos,
    required this.errors,
    this.dispatch = 'simple',
    this.classSlots = const [],
    this.queuedJobs = const [],
    this.overflow,
    this.draining = false,
  });

  /// config.json says `draining: true`: no new runners, busy ones finish.
  final bool draining;

  /// Overflow to GitHub-hosted runners (#59): minutes, per-repo state and the flip history; null
  /// when no repo has overflow configured.
  final Map<String, Object?>? overflow;

  /// `simple` or `priority`.
  final String dispatch;

  /// Priority dispatch only.
  final List<ClassSlots> classSlots;
  final List<QueuedJobStatus> queuedJobs;

  final String hostId;
  final String hostName;
  final String agentVersion;
  final int? appliedConfigVersion;
  final DateTime updatedAt;
  final DateTime startedAt;
  final HostCapability capability;
  final List<String> classes;
  final HostLoad load;

  /// Why no new runner starts right now; null when the host accepts work.
  final String? gate;

  /// Null for config schema 1 (fixed slots, no gate).
  final CapacityStatus? capacity;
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
      'diskFreeGb': capability.diskFreeGb,
    },
    'load': load.toJson(),
    'gate': gate,
    'draining': draining,
    'capacity': capacity?.toJson(),
    'slots': slots,
    'runners': [for (final r in runners) r.toJson()],
    'dispatch': dispatch,
    'classSlots': [for (final c in classSlots) c.toJson()],
    'queuedJobs': [for (final q in queuedJobs) q.toJson(updatedAt)],
    'overflow': overflow,
    'refusedRepos': [
      for (final e in refusedRepos.entries) {'repo': e.key, 'reason': e.value},
    ],
    'errors': [for (final e in errors) e.toJson()],
    'lastError': errors.isEmpty ? null : errors.last.message,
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
