import 'dart:math' as math;

import 'package:meta/meta.dart';

// Server ops: agentless monitoring and maintenance of linked servers over
// SSH. Pure: the fixed probe script, its parser, health levels and the
// allow-list of maintenance commands. The app runs them with
// `SshConnector.exec`.
//
// Security: every command sent to a server is a constant from this file. The
// only variable part is a container name, which must match
// [isValidContainerName] and is single-quoted. Privileged steps use
// `sudo -n` (never prompts, never stores a password); Docker volumes are
// never pruned.

/// Output from a server is untrusted: anything past this many characters is
/// dropped before it is parsed or shown.
const kMaxServerOutput = 64 * 1024;

/// The probe: one read-only script printing `##section` blocks.
const kServerProbeScript = r'''
export LC_ALL=C
echo '##stat'; head -n 1 /proc/stat
echo '##mem'; grep -E '^(MemTotal|MemAvailable|Buffers|Cached|SwapTotal|SwapFree):' /proc/meminfo
echo '##load'; cat /proc/loadavg
echo '##uptime'; cat /proc/uptime
echo '##cpus'; nproc 2>/dev/null || grep -c '^processor' /proc/cpuinfo
echo '##df'; df -P -k / 2>/dev/null | tail -n 1
echo '##os'; ( . /etc/os-release 2>/dev/null && echo "$PRETTY_NAME" ); uname -r
echo '##sudo'; if [ "$(id -u)" = 0 ]; then echo root; elif sudo -n true 2>/dev/null; then echo yes; else echo no; fi
echo '##journal'; journalctl --disk-usage 2>/dev/null | grep -oE '[0-9.]+[KMGT]?i?B?' | head -n 1
D=docker; docker info >/dev/null 2>&1 || D='sudo -n docker'
if $D info >/dev/null 2>&1; then
  echo '##docker'
  timeout 10 $D stats --no-stream --format '{{.ID}}	{{.Name}}	{{.CPUPerc}}	{{.MemUsage}}	{{.MemPerc}}' 2>/dev/null
  echo '##stopped'; $D ps -a -q -f status=exited -f status=created 2>/dev/null | wc -l
  echo '##dockerdf'
  timeout 10 $D system df --format '{{.Type}}	{{.Size}}	{{.Reclaimable}}' 2>/dev/null
fi
''';

/// Cumulative CPU jiffies from `/proc/stat`'s first line.
@immutable
class ServerCpuTicks {
  const ServerCpuTicks({required this.idle, required this.total});
  final int idle;
  final int total;
}

/// Busy share (0–100) between two `/proc/stat` samples; null when the
/// samples can't be compared (same instant, counter reset).
double? cpuPercentBetween(ServerCpuTicks? prev, ServerCpuTicks? cur) {
  if (prev == null || cur == null) return null;
  final dt = cur.total - prev.total;
  final di = cur.idle - prev.idle;
  if (dt <= 0 || di < 0 || di > dt) return null;
  return (1 - di / dt) * 100;
}

/// One running container in `docker stats`.
@immutable
class ContainerUsage {
  const ContainerUsage({
    required this.id,
    required this.name,
    required this.cpuPercent,
    required this.memBytes,
    required this.memPercent,
  });
  final String id;
  final String name;
  final double cpuPercent;
  final int memBytes;
  final double memPercent;
}

/// One row of `docker system df`: what it takes and what a prune frees.
@immutable
class DockerUsage {
  const DockerUsage({required this.type, required this.sizeBytes, required this.reclaimableBytes});

  /// `Images`, `Containers`, `Local Volumes`, `Build Cache`.
  final String type;
  final int sizeBytes;
  final int reclaimableBytes;

  /// Volumes are never pruned, so their reclaimable space is not offered.
  bool get isVolumes => type.toLowerCase().contains('volume');
}

/// Whether the login can run privileged steps without a password.
enum SudoAccess {
  /// Logged in as root.
  root,

  /// `sudo -n` works.
  passwordless,

  /// `sudo -n true` fails: privileged actions will be refused (they may
  /// still work when sudoers allows exactly those commands).
  none,
}

/// A server's state at one moment, from [kServerProbeScript].
@immutable
class ServerStats {
  const ServerStats({
    required this.at,
    this.cpuTimes,
    this.cpuPercent,
    this.cpus,
    this.memTotal = 0,
    this.memAvailable = 0,
    this.swapTotal = 0,
    this.swapFree = 0,
    this.load1,
    this.load5,
    this.load15,
    this.uptime,
    this.diskTotal = 0,
    this.diskAvailable = 0,
    this.os,
    this.kernel,
    this.sudo = SudoAccess.none,
    this.journalBytes,
    this.hasDocker = false,
    this.containers = const [],
    this.stoppedContainers = 0,
    this.docker = const [],
  });

  final DateTime at;
  final ServerCpuTicks? cpuTimes;

  /// Busy share since the previous sample; null for the first one.
  final double? cpuPercent;
  final int? cpus;

  /// Bytes.
  final int memTotal;
  final int memAvailable;
  final int swapTotal;
  final int swapFree;
  final double? load1;
  final double? load5;
  final double? load15;
  final Duration? uptime;

  /// Bytes, of the filesystem holding `/`.
  final int diskTotal;
  final int diskAvailable;
  final String? os;
  final String? kernel;
  final SudoAccess sudo;
  final int? journalBytes;
  final bool hasDocker;

  /// Running containers, by memory use (largest first).
  final List<ContainerUsage> containers;
  final int stoppedContainers;
  final List<DockerUsage> docker;

  int get memUsed => math.max(0, memTotal - memAvailable);
  double get memPercent => memTotal == 0 ? 0 : memUsed / memTotal * 100;
  int get swapUsed => math.max(0, swapTotal - swapFree);
  int get diskUsed => math.max(0, diskTotal - diskAvailable);
  double get diskPercent => diskTotal == 0 ? 0 : diskUsed / diskTotal * 100;

  /// 1-minute load per core (1.0 = every core busy).
  double? get loadPerCore => load1 == null || cpus == null || cpus == 0 ? null : load1! / cpus!;

  /// What a Docker cleanup frees (volumes excluded).
  int get dockerReclaimable => docker.where((d) => !d.isVolumes).fold(0, (a, d) => a + d.reclaimableBytes);

  bool get canSudo => sudo != SudoAccess.none;

  ServerStats withCpuPercent(double? p) => ServerStats(
    at: at,
    cpuTimes: cpuTimes,
    cpuPercent: p,
    cpus: cpus,
    memTotal: memTotal,
    memAvailable: memAvailable,
    swapTotal: swapTotal,
    swapFree: swapFree,
    load1: load1,
    load5: load5,
    load15: load15,
    uptime: uptime,
    diskTotal: diskTotal,
    diskAvailable: diskAvailable,
    os: os,
    kernel: kernel,
    sudo: sudo,
    journalBytes: journalBytes,
    hasDocker: hasDocker,
    containers: containers,
    stoppedContainers: stoppedContainers,
    docker: docker,
  );
}

/// Parses [kServerProbeScript]'s output. Unknown or malformed lines are
/// skipped: whatever could be read is returned.
ServerStats parseServerStats(String output, {required DateTime at}) {
  final text = output.length > kMaxServerOutput ? output.substring(0, kMaxServerOutput) : output;
  final sections = <String, List<String>>{};
  List<String>? current;
  for (final raw in text.split('\n')) {
    final line = raw.trimRight();
    if (line.startsWith('##')) {
      current = sections[line.substring(2).trim()] = [];
    } else if (line.trim().isNotEmpty) {
      current?.add(line);
    }
  }
  List<String> sec(String name) => sections[name] ?? const [];

  ServerCpuTicks? cpu;
  final stat = sec('stat').firstOrNull?.split(RegExp(r'\s+'));
  if (stat != null && stat.length >= 5 && stat.first == 'cpu') {
    final n = stat.skip(1).take(8).map(int.tryParse).toList();
    if (n.every((v) => v != null)) {
      final v = n.cast<int>();
      final idle = v[3] + (v.length > 4 ? v[4] : 0);
      cpu = ServerCpuTicks(idle: idle, total: v.fold(0, (a, b) => a + b));
    }
  }

  final mem = <String, int>{};
  for (final l in sec('mem')) {
    final m = RegExp(r'^(\w+):\s+(\d+)\s*kB').firstMatch(l);
    if (m != null) mem[m.group(1)!] = int.parse(m.group(2)!) * 1024;
  }

  final load = sec('load').firstOrNull?.split(RegExp(r'\s+'));
  final up = double.tryParse(sec('uptime').firstOrNull?.split(RegExp(r'\s+')).first ?? '');

  var diskTotal = 0, diskAvail = 0;
  final df = sec('df').firstOrNull?.split(RegExp(r'\s+'));
  if (df != null && df.length >= 4) {
    diskTotal = (int.tryParse(df[1]) ?? 0) * 1024;
    diskAvail = (int.tryParse(df[3]) ?? 0) * 1024;
  }

  final os = sec('os');
  final sudo = switch (sec('sudo').firstOrNull?.trim()) {
    'root' => SudoAccess.root,
    'yes' => SudoAccess.passwordless,
    _ => SudoAccess.none,
  };

  final containers = <ContainerUsage>[
    for (final l in sec('docker'))
      if (l.split('\t') case [final id, final name, final cpuP, final usage, final memP]
          when isValidContainerName(name))
        ContainerUsage(
          id: id.trim(),
          name: name.trim(),
          cpuPercent: _percent(cpuP),
          memBytes: parseSize(usage.split('/').first) ?? 0,
          memPercent: _percent(memP),
        ),
  ]..sort((a, b) => b.memBytes.compareTo(a.memBytes));

  final dockerDf = <DockerUsage>[
    for (final l in sec('dockerdf'))
      if (l.split('\t') case [final type, final size, final reclaim])
        DockerUsage(
          type: type.trim(),
          sizeBytes: parseSize(size) ?? 0,
          reclaimableBytes: parseSize(reclaim.split('(').first) ?? 0,
        ),
  ];

  return ServerStats(
    at: at,
    cpuTimes: cpu,
    cpus: int.tryParse(sec('cpus').firstOrNull?.trim() ?? ''),
    memTotal: mem['MemTotal'] ?? 0,
    memAvailable: mem['MemAvailable'] ?? 0,
    swapTotal: mem['SwapTotal'] ?? 0,
    swapFree: mem['SwapFree'] ?? 0,
    load1: load == null || load.isEmpty ? null : double.tryParse(load[0]),
    load5: load == null || load.length < 2 ? null : double.tryParse(load[1]),
    load15: load == null || load.length < 3 ? null : double.tryParse(load[2]),
    uptime: up == null ? null : Duration(seconds: up.floor()),
    diskTotal: diskTotal,
    diskAvailable: diskAvail,
    os: os.isEmpty ? null : _clip(os.first),
    kernel: os.length < 2 ? null : _clip(os[1]),
    sudo: sudo,
    journalBytes: parseSize(sec('journal').firstOrNull ?? ''),
    hasDocker: sections.containsKey('docker'),
    containers: containers,
    stoppedContainers: int.tryParse(sec('stopped').firstOrNull?.trim() ?? '') ?? 0,
    docker: dockerDf,
  );
}

String _clip(String s) => s.length > 120 ? s.substring(0, 120) : s;

double _percent(String s) => double.tryParse(s.trim().replaceAll('%', '')) ?? 0;

/// `1.5GiB`, `800MB`, `12kB`, `0B`, `2.1G` → bytes; null when unreadable.
int? parseSize(String s) {
  final m = RegExp(r'^\s*([0-9]+(?:\.[0-9]+)?)\s*([kKMGTP]?)(i?)[bB]?\s*$').firstMatch(s);
  if (m == null) return null;
  final n = double.parse(m.group(1)!);
  final unit = m.group(2)!.toUpperCase();
  // Docker writes `MiB` (binary) in stats and `MB` (decimal) in system df.
  final base = m.group(3)!.isEmpty ? 1000 : 1024;
  final exp = switch (unit) {
    'K' => 1,
    'M' => 2,
    'G' => 3,
    'T' => 4,
    'P' => 5,
    _ => 0,
  };
  return (n * math.pow(base, exp)).round();
}

/// How a server is doing.
enum ServerHealthLevel { ok, warning, critical }

/// One reason a server isn't [ServerHealthLevel.ok].
@immutable
class HealthIssue {
  const HealthIssue(this.level, this.message);
  final ServerHealthLevel level;
  final String message;
}

/// The issues in [s] (memory, disk, load, swap), worst first.
List<HealthIssue> healthIssues(ServerStats s) {
  final out = <HealthIssue>[];
  void check(double? value, double warn, double crit, String what) {
    if (value == null) return;
    if (value >= crit) {
      out.add(HealthIssue(ServerHealthLevel.critical, what));
    } else if (value >= warn) {
      out.add(HealthIssue(ServerHealthLevel.warning, what));
    }
  }

  if (s.memTotal > 0) check(s.memPercent, 80, 92, 'Memory ${s.memPercent.round()}% used');
  if (s.diskTotal > 0) check(s.diskPercent, 80, 92, 'Disk ${s.diskPercent.round()}% full');
  final lpc = s.loadPerCore;
  if (lpc != null) check(lpc * 100, 100, 200, 'Load ${s.load1!.toStringAsFixed(2)} on ${s.cpus} cores');
  if (s.swapTotal > 0) {
    final swap = s.swapUsed / s.swapTotal * 100;
    check(swap, 50, 85, 'Swap ${swap.round()}% used');
  }
  out.sort((a, b) => b.level.index.compareTo(a.level.index));
  return out;
}

ServerHealthLevel healthOf(ServerStats s) => healthIssues(s).firstOrNull?.level ?? ServerHealthLevel.ok;

// --- Maintenance -------------------------------------------------------------

/// What can be done to free space or memory on a server.
enum MaintenanceKind {
  /// Stopped containers, dangling images, build cache, unused networks.
  /// Never volumes, never images a container uses.
  dockerCleanup,

  /// Frees the page cache (`vm.drop_caches=1`). Needs root.
  dropCaches,

  /// Shrinks the systemd journal to 200 MB. Needs root.
  journalVacuum,

  /// Empties apt's downloaded package cache. Needs root.
  aptClean,

  /// Restarts one container (frees what it leaked).
  restartContainer;

  bool get needsSudo => this == dropCaches || this == journalVacuum || this == aptClean;

  String get label => switch (this) {
    dockerCleanup => 'Docker cleanup',
    dropCaches => 'Drop page cache',
    journalVacuum => 'Shrink system journal',
    aptClean => 'Clean apt cache',
    restartContainer => 'Restart container',
  };

  String get description => switch (this) {
    dockerCleanup =>
      'Removes stopped containers, dangling images, build cache and unused networks. Volumes are kept.',
    dropCaches =>
      "Frees the kernel's page cache. Running apps keep their memory; the cache refills as files are read.",
    journalVacuum => 'Deletes the oldest systemd journal files until it takes at most 200 MB.',
    aptClean => "Deletes downloaded .deb packages from apt's cache.",
    restartContainer => 'Stops and starts the container, freeing memory it holds.',
  };
}

/// One maintenance action; [container] only for [MaintenanceKind.restartContainer].
@immutable
class MaintenanceAction {
  const MaintenanceAction(this.kind, {this.container});
  final MaintenanceKind kind;
  final String? container;

  @override
  bool operator ==(Object other) =>
      other is MaintenanceAction && other.kind == kind && other.container == container;

  @override
  int get hashCode => Object.hash(kind, container);
}

/// Docker container names: `[a-zA-Z0-9][a-zA-Z0-9_.-]*` (Docker's own rule),
/// at most 128 characters. Anything else is refused before it reaches a shell.
bool isValidContainerName(String name) => RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,127}$').hasMatch(name.trim());

const _sudo = r'''S=; [ "$(id -u)" = 0 ] || S='sudo -n';''';
const _docker = r'''D=docker; docker info >/dev/null 2>&1 || D='sudo -n docker';''';

/// The fixed command for [action]. Throws [ArgumentError] for a restart
/// without a valid container name.
String maintenanceCommand(MaintenanceAction action) => switch (action.kind) {
  MaintenanceKind.dockerCleanup =>
    '$_docker set -e; '
        r'$D container prune -f; $D image prune -f; $D builder prune -f; $D network prune -f',
  MaintenanceKind.dropCaches =>
    '$_sudo set -e; '
        r"grep MemAvailable /proc/meminfo; sync; echo 1 | $S tee /proc/sys/vm/drop_caches >/dev/null; "
        r'grep MemAvailable /proc/meminfo',
  MaintenanceKind.journalVacuum =>
    '$_sudo set -e; '
        r'$S journalctl --vacuum-size=200M',
  MaintenanceKind.aptClean =>
    '$_sudo '
        r"if command -v apt-get >/dev/null 2>&1; then $S apt-get clean && echo 'apt cache cleaned'; "
        r"else echo 'apt-get is not installed' >&2; exit 3; fi",
  MaintenanceKind.restartContainer => () {
    final name = action.container?.trim() ?? '';
    if (!isValidContainerName(name)) {
      throw ArgumentError.value(name, 'container', 'not a valid container name');
    }
    return "$_docker set -e; \$D restart '$name'";
  }(),
};

/// What a maintenance action printed and how it ended.
@immutable
class MaintenanceResult {
  const MaintenanceResult({required this.exitCode, required this.output});
  final int exitCode;

  /// stdout and stderr, at most the last 4000 characters.
  final String output;

  bool get ok => exitCode == 0;

  /// The action needed a password for sudo.
  bool get needsSudoPassword =>
      output.contains('a password is required') || output.contains('sudo: a terminal');

  /// A plain explanation of a failure; null when it succeeded.
  String? get failureHint {
    if (ok) return null;
    if (needsSudoPassword) {
      return 'This login needs passwordless sudo for this action. Add a sudoers rule for exactly '
          'this command, or connect as a user that has it. WorkPulse never stores sudo passwords.';
    }
    if (output.contains('permission denied') && output.contains('docker')) {
      return "This login can't use Docker: add it to the docker group or allow `sudo -n docker`.";
    }
    return 'The action failed (exit $exitCode).';
  }

  /// `Total reclaimed space: 1.2GB` lines from Docker, summed.
  int get dockerReclaimed => [
    for (final m in RegExp(r'Total reclaimed space:\s*(\S+)').allMatches(output)) parseSize(m.group(1)!) ?? 0,
  ].fold(0, (a, b) => a + b);

  /// MemAvailable before and after [MaintenanceKind.dropCaches], in bytes.
  (int, int)? get memAvailableDelta {
    final m = RegExp(r'MemAvailable:\s+(\d+)\s*kB').allMatches(output).toList();
    if (m.length < 2) return null;
    return (int.parse(m.first.group(1)!) * 1024, int.parse(m.last.group(1)!) * 1024);
  }

  static MaintenanceResult of({required int exitCode, required String output}) => MaintenanceResult(
    exitCode: exitCode,
    output: output.length > 4000 ? output.substring(output.length - 4000) : output,
  );
}
