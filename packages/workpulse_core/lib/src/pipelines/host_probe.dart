import 'dart:convert';

import 'package:meta/meta.dart';

import '../models/pipelines.dart';
import '../system/proc_parsers.dart';
import 'capacity.dart';

/// Reading a runner host over SSH: the read-only shell scripts WorkPulse runs
/// there and the parsers for what they print. Each script prints sections,
/// one `@@wp:<name>` line before each.

const _marker = '@@wp:';

/// Where the agent writes its status, relative to the host user's home.
const kAgentStatusPath = '.local/state/workpulse-agent/status.json';

/// Finds the running agent container started by infra/runners (compose
/// project `workpulse-runners`, service `agent`).
const _findAgent =
    'docker ps -q --filter label=com.docker.compose.project=workpulse-runners '
    '--filter label=com.docker.compose.service=agent 2>/dev/null';

/// Runs [script] with `sh` whatever the user's login shell is.
String shScript(String script) => "sh -c '${script.replaceAll("'", r"'\''")}'";

/// Whether the agent container runs (`agent`) and `status.json` (`status`,
/// or a bare `nostatus` section when there is none). Changes nothing.
const hostStatusScript =
    '''
echo "${_marker}agent"
if command -v docker >/dev/null 2>&1 && ids=\$($_findAgent); then echo docker-ok; echo "\$ids"; fi
echo "${_marker}status"
cat "\$HOME/$kAgentStatusPath" 2>/dev/null || echo "${_marker}nostatus"
''';

/// What the host offers. `agent`: `wp_agent --probe` in the running agent
/// container, else in a throwaway one from the `workpulse-agent:local` image
/// (like `make probe`); empty without the agent. Then the kernel's view:
/// `nproc`, `meminfo`, `loadavg`, `arch`, `os` and `df` of the Docker data
/// root (or `$HOME`), with `dfpath` naming it and `dfk` for a `df` without
/// `-B1` (1K blocks). Changes nothing on the host.
const hostProbeScript =
    '''
echo "${_marker}agent"
if command -v docker >/dev/null 2>&1; then
  c=\$($_findAgent | head -n 1)
  if [ -n "\$c" ]; then
    docker exec "\$c" wp_agent --probe 2>/dev/null
  elif docker image inspect workpulse-agent:local >/dev/null 2>&1; then
    cfg=""
    if [ -d "\$HOME/.config/workpulse-agent" ]; then cfg="-v \$HOME/.config/workpulse-agent:/config:ro"; fi
    docker run --rm --user "\$(id -u):\$(stat -c %g /var/run/docker.sock)" -v /var/run/docker.sock:/var/run/docker.sock \$cfg workpulse-agent:local --probe 2>/dev/null
  fi
fi
echo "${_marker}nproc"; nproc 2>/dev/null
echo "${_marker}meminfo"; cat /proc/meminfo 2>/dev/null
echo "${_marker}loadavg"; cat /proc/loadavg 2>/dev/null
echo "${_marker}arch"; uname -m 2>/dev/null
echo "${_marker}os"; uname -s 2>/dev/null
for d in /var/lib/docker "\$HOME"; do
  if df -P -B1 "\$d" >/dev/null 2>&1; then echo "${_marker}dfpath"; echo "\$d"; echo "${_marker}df"; df -P -B1 "\$d"; break; fi
  if df -Pk "\$d" >/dev/null 2>&1; then echo "${_marker}dfpath"; echo "\$d"; echo "${_marker}dfk"; df -Pk "\$d"; break; fi
done
''';

/// Splits a script's output into its `@@wp:<name>` sections (text before
/// the first marker is dropped).
Map<String, String> splitSections(String output) {
  final out = <String, String>{};
  String? name;
  final buf = StringBuffer();
  void flush() {
    if (name != null) out[name] = buf.toString().trim();
    buf.clear();
  }

  for (final line in const LineSplitter().convert(output)) {
    if (line.startsWith(_marker)) {
      flush();
      name = line.substring(_marker.length).trim();
    } else if (name != null) {
      buf.writeln(line);
    }
  }
  flush();
  return out;
}

/// [hostProbeScript]'s output as a probe: the agent's report when it
/// printed one, else the kernel's numbers with [autoSlots] (default rules)
/// as the suggestion. Throws a [FormatException] when neither gives a CPU
/// count.
RunnerHostProbe parseHostProbe(String output) {
  final s = splitSections(output);
  final agent = s['agent'] ?? '';
  if (agent.startsWith('{')) {
    try {
      final j = jsonDecode(agent);
      if (j is Map<String, Object?>) return RunnerHostProbe.fromAgentReport(j);
    } on FormatException {
      // Fall back to the kernel's view below.
    }
  }
  final cpus = int.tryParse((s['nproc'] ?? '').trim()) ?? 0;
  if (cpus <= 0) {
    throw const FormatException("Couldn't read the CPU count (nproc) on the host");
  }
  final mem = parseMeminfo(s['meminfo'] ?? '');
  final memoryMb = mem.total ~/ (1024 * 1024);
  final df = s.containsKey('df')
      ? parseDf(s['df']!)
      : s.containsKey('dfk')
      ? parseDf(s['dfk']!, blockSize: 1024)
      : const <DfEntry>[];
  const gb = 1024 * 1024 * 1024;
  final disk = df.firstOrNull;
  return RunnerHostProbe(
    source: ProbeSource.system,
    cpus: cpus,
    memoryMb: memoryMb,
    arch: s['arch'] ?? '',
    os: (s['os'] ?? '').toLowerCase(),
    diskTotalGb: disk == null ? null : _round1(disk.size / gb),
    diskFreeGb: disk == null ? null : _round1(disk.available / gb),
    diskPath: disk == null ? null : s['dfpath'],
    load1: parseLoadavg(s['loadavg'] ?? '')?.load1,
    suggestedSlots: autoSlots(cores: cpus, ramGb: memoryMb / 1024),
    note: disk == null ? "Couldn't read the free disk space (df)" : null,
  );
}

/// What one read of a host ([hostStatusScript]) found.
@immutable
class HostStatusRead {
  const HostStatusRead({this.status, this.agentRunning, this.error});

  /// The parsed `status.json`; null when missing or unreadable ([error]).
  final HostStatus? status;

  /// Whether the agent container runs; null when Docker can't be asked
  /// (not installed, or the SSH user may not use it).
  final bool? agentRunning;
  final String? error;
}

/// Parses [hostStatusScript]'s output.
HostStatusRead parseHostStatusRead(String output) {
  final s = splitSections(output);
  final agentLines = const LineSplitter().convert(s['agent'] ?? '').map((l) => l.trim()).toList();
  final agentRunning = agentLines.contains('docker-ok')
      ? agentLines.any((l) => l.isNotEmpty && l != 'docker-ok')
      : null;
  if (s.containsKey('nostatus')) {
    return HostStatusRead(
      agentRunning: agentRunning,
      error: 'No ~/$kAgentStatusPath on the host: wp-agent is not installed or has never run there',
    );
  }
  try {
    final j = jsonDecode(s['status'] ?? '');
    if (j is! Map<String, Object?>) throw const FormatException('not a JSON object');
    return HostStatusRead(status: HostStatus.fromJson(j), agentRunning: agentRunning);
  } on FormatException catch (e) {
    return HostStatusRead(agentRunning: agentRunning, error: "Couldn't read status.json: ${e.message}");
  }
}

double _round1(double v) => (v * 10).round() / 10;
