import 'dart:convert';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../models/pipelines.dart';
import '../models/project.dart';
import 'host_probe.dart';

/// Managing a runner host over SSH (#51): install / update the wp-agent
/// stack, push its config, drain, disable and remove. The shell scripts
/// WorkPulse runs there, the config.json it writes and the tarball it
/// uploads. Secrets (the runner PAT) only ever travel on a command's stdin,
/// never in a command line, and never in what these build.

/// The wp-agent version this WorkPulse ships (the agent reports it as
/// `agentVersion` in status.json; a lower one offers "Update agent").
const kAgentVersion = '0.2.0';

/// infra/runners' compose project. A host set up by hand (#40) runs under the
/// same name, so installing from WorkPulse adopts its agent instead of
/// starting a second one.
const kAgentComposeProject = 'workpulse-runners';

/// Relative to the host user's home.
const kAgentConfigDir = '.config/workpulse-agent';
const kAgentConfigPath = '$kAgentConfigDir/config.json';

/// The runner PAT, written by WorkPulse (0600). The agent prefers it over
/// `WP_RUNNER_PAT` from infra/runners/.env and rereads it when it changes.
const kAgentTokenPath = '$kAgentConfigDir/github.token';

/// Where WorkPulse unpacks the stack (`infra/runners` plus the agent's
/// sources) and runs `make up`.
const kAgentStackDir = '.local/share/workpulse-agent/stack';
const kAgentStateDir = '.local/state/workpulse-agent';
const kAgentInstallLog = '$kAgentStateDir/install.log';
const kAgentInstallExit = '$kAgentStateDir/install.exit';

/// GitHub limits runner names to 64 characters (`<namePrefix>-<repo>-<class>-<n>`).
const kMaxRunnerNameLength = 64;

/// Compares dotted numeric versions (`0.10.0` > `0.9.1`); anything after a
/// `-` or `+` is ignored, missing parts count as 0.
int compareAgentVersions(String a, String b) {
  List<int> parts(String v) => [
    for (final p in v.trim().split(RegExp('[-+]')).first.split('.')) int.tryParse(p) ?? 0,
  ];
  final x = parts(a), y = parts(b);
  for (var i = 0; i < x.length || i < y.length; i++) {
    final d = (i < x.length ? x[i] : 0).compareTo(i < y.length ? y[i] : 0);
    if (d != 0) return d;
  }
  return 0;
}

/// Whether the agent reporting [running] is older than the one shipped with
/// the app. Unknown versions are not "outdated" (nothing to compare).
bool agentOutdated(String? running, {String shipped = kAgentVersion}) =>
    running != null && running.isNotEmpty && compareAgentVersions(running, shipped) < 0;

/// [s] as one single-quoted shell word.
String shQuote(String s) => "'${s.replaceAll("'", r"'\''")}'";

const _marker = '@@wp:';
const _findProject =
    'docker ps -a --filter label=com.docker.compose.project=$kAgentComposeProject '
    '--format \'{{.Label "com.docker.compose.project.working_dir"}}\' 2>/dev/null | head -n 1';

/// Read-only look at a host before installing: which tools it has, whether a
/// `workpulse-runners` stack runs there already (`project`: its compose
/// working dir; WorkPulse's own [kAgentStackDir] or one set up by hand),
/// where the runner PAT is (`token`: `file` and/or `env`, never the value)
/// and the current config.json. Prints sections like [hostProbeScript].
const hostInspectScript =
    '''
echo "${_marker}tools"
for t in docker make tar; do command -v "\$t" >/dev/null 2>&1 && echo "\$t"; done
docker compose version >/dev/null 2>&1 && echo compose
docker info >/dev/null 2>&1 && echo docker-ok
echo "${_marker}project"
wd=\$($_findProject)
echo "\$wd"
echo "${_marker}token"
[ -s "\$HOME/$kAgentTokenPath" ] && echo file
for e in "\$HOME/$kAgentStackDir/infra/runners/.env" "\$wd/.env"; do
  if [ -n "\$e" ] && [ -f "\$e" ] && grep -Eq '^WP_RUNNER_PAT=.+' "\$e" 2>/dev/null; then echo env; break; fi
done
echo "${_marker}config"
cat "\$HOME/$kAgentConfigPath" 2>/dev/null
''';

/// What [hostInspectScript] found.
@immutable
class HostInspection {
  const HostInspection({
    this.tools = const {},
    this.projectDir,
    this.tokenOnHost = false,
    this.envToken = false,
    this.config,
  });

  /// `docker`, `make`, `tar`, `compose` (the plugin), `docker-ok` (the SSH
  /// user may use the daemon).
  final Set<String> tools;

  /// Working dir of a running or stopped `workpulse-runners` stack.
  final String? projectDir;

  /// `~/.config/workpulse-agent/github.token` exists and isn't empty.
  final bool tokenOnHost;

  /// An infra/runners/.env with `WP_RUNNER_PAT` (a host set up by hand).
  final bool envToken;

  /// The current config.json, when it parses as an object.
  final Map<String, Object?>? config;

  /// A stack set up by hand (#40), not from WorkPulse's [kAgentStackDir].
  bool get handSetUp => projectDir != null && !projectDir!.endsWith('/$kAgentStackDir/infra/runners');

  bool get hasPat => tokenOnHost || envToken;

  /// What the host lacks to run the stack; null when nothing.
  String? get missing {
    final need = [
      if (!tools.contains('docker')) 'Docker',
      if (tools.contains('docker') && !tools.contains('compose')) 'the Docker compose plugin',
      if (!tools.contains('make')) 'make',
      if (!tools.contains('tar')) 'tar',
    ];
    if (need.isNotEmpty) return 'The host needs ${need.join(', ')} (install, then try again)';
    if (!tools.contains('docker-ok')) {
      return "The SSH user can't use Docker: add it to the docker group (sudo usermod -aG docker \$USER), "
          'then sign in again';
    }
    return null;
  }
}

HostInspection parseHostInspection(String output) {
  final s = splitSections(output);
  final lines = const LineSplitter().convert;
  final token = lines(s['token'] ?? '').map((l) => l.trim()).toSet();
  final dir = (s['project'] ?? '').trim();
  Map<String, Object?>? config;
  try {
    final j = jsonDecode(s['config'] ?? '');
    if (j is Map<String, Object?>) config = j;
  } on FormatException {
    config = null;
  }
  return HostInspection(
    tools: lines(s['tools'] ?? '').map((l) => l.trim()).where((l) => l.isNotEmpty).toSet(),
    projectDir: dir.isEmpty ? null : dir,
    tokenOnHost: token.contains('file'),
    envToken: token.contains('env'),
    config: config,
  );
}

/// Writes stdin to `~/[path]` atomically: a temp file in the same directory
/// (created 0600 under umask 077), then `mv`. The agent sees a whole new
/// file or the old one, never half of one.
String writeHomeFileScript(String path) =>
    '''
set -e
umask 077
f="\$HOME/$path"
mkdir -p "\$(dirname "\$f")"
tmp="\$f.tmp.\$\$"
trap 'rm -f "\$tmp"' EXIT
cat > "\$tmp"
chmod 600 "\$tmp"
mv -f "\$tmp" "\$f"
trap - EXIT
echo written
''';

/// Unpacks the stack tarball from stdin into [kAgentStackDir] (replacing the
/// previous one), keeps a `.env` (the PAT of a host set up by hand, from the
/// previous stack or [adoptDir]) next to its compose file, and starts
/// `make up` detached: it goes on when the SSH connection or the app goes
/// away. Progress: [installProgressScript].
String installScript({String? adoptDir}) =>
    '''
set -e
base="\$HOME/${kAgentStackDir.substring(0, kAgentStackDir.lastIndexOf('/'))}"
state="\$HOME/$kAgentStateDir"
adopt=${shQuote(adoptDir ?? '')}
mkdir -p "\$base" "\$state"
rm -rf "\$base/stack.new" "\$base/stack.old"
mkdir "\$base/stack.new"
tar xzf - -C "\$base/stack.new"
envsrc=""
if [ -f "\$base/stack/infra/runners/.env" ]; then envsrc="\$base/stack/infra/runners/.env"
elif [ -n "\$adopt" ] && [ -f "\$adopt/.env" ]; then envsrc="\$adopt/.env"; fi
if [ -n "\$envsrc" ]; then (umask 077 && cp "\$envsrc" "\$base/stack.new/infra/runners/.env"); fi
if [ -d "\$base/stack" ]; then mv "\$base/stack" "\$base/stack.old"; fi
mv "\$base/stack.new" "\$base/stack"
rm -rf "\$base/stack.old"
rm -f "\$state/install.exit"
cd "\$base/stack/infra/runners"
nohup sh -c 'make up; echo \$? > "\$1"' sh "\$state/install.exit" > "\$state/install.log" 2>&1 < /dev/null &
echo started
''';

/// `exit`: `make up`'s exit code once it finished (empty while it runs);
/// `log`: the last lines of its output.
const installProgressScript =
    '''
echo "${_marker}exit"
cat "\$HOME/$kAgentInstallExit" 2>/dev/null
echo "${_marker}log"
tail -n 40 "\$HOME/$kAgentInstallLog" 2>/dev/null
''';

/// Where a detached install is.
@immutable
class InstallProgress {
  const InstallProgress({this.exitCode, this.log = ''});

  /// Null while `make up` runs.
  final int? exitCode;
  final String log;

  bool get done => exitCode != null;

  /// The last non-empty log line (shown while installing).
  String? get lastLine => const LineSplitter()
      .convert(log)
      .lastWhere((l) => l.trim().isNotEmpty, orElse: () => '')
      .trim()
      .nullIfEmpty;
}

InstallProgress parseInstallProgress(String output) {
  final s = splitSections(output);
  return InstallProgress(exitCode: int.tryParse((s['exit'] ?? '').trim()), log: s['log'] ?? '');
}

/// Stops the stack and removes what WorkPulse put on the host. `docker
/// compose down` sends the agent SIGTERM: it deregisters every runner from
/// GitHub and removes its containers (given up to 2 min, like
/// `stop_grace_period`; `-p` alone doesn't know the compose file's value).
/// Then any labelled leftovers go (like `make down`; tool caches stay), and
/// the runner PAT file and WorkPulse's stack directory are deleted.
/// config.json, status.json and a stack set up by hand are left alone.
const removeHostScript =
    '''
if command -v docker >/dev/null 2>&1; then
  docker compose -p $kAgentComposeProject down --timeout 120 || exit 1
  ids=\$(docker ps -aq --filter label=workpulse.agent=1)
  [ -z "\$ids" ] || docker rm -f -v \$ids >/dev/null
  nets=\$(docker network ls -q --filter label=workpulse.agent=1)
  [ -z "\$nets" ] || docker network rm \$nets >/dev/null
  vols=\$(docker volume ls -q --filter label=workpulse.agent=1 --filter label=workpulse.kind=cache)
  for v in \$(docker volume ls -q --filter label=workpulse.agent=1); do
    case " \$(echo \$vols) " in *" \$v "*) ;; *) docker volume rm -f "\$v" >/dev/null ;; esac
  done
fi
rm -f "\$HOME/$kAgentTokenPath"
rm -rf "\$HOME/$kAgentStackDir"
echo removed
''';

// --- config.json -------------------------------------------------------------------

/// One repo of a pushed config.
@immutable
class AgentRepoSpec {
  const AgentRepoSpec({
    required this.repo,
    required this.slots,
    this.maxParallel,
    this.overflow,
    this.minutesReserve,
  });
  final String repo;

  /// Runner class → most runners of it.
  final Map<String, int> slots;
  final int? maxParallel;

  /// The project's overflow policy; null, or never without
  /// [minutesReserve]: whatever the host has.
  final OverflowPolicy? overflow;

  /// Set once the project's overflow was edited in WorkPulse (#60): then
  /// WorkPulse writes the repo's whole `overflow` block, `off` included.
  final int? minutesReserve;
}

/// The repos [host] serves: projects with pipelines on that run on
/// WorkPulse hosts (the pool, or pinned to this host) and ask for a class the
/// host serves. `wp-deploy` gets one slot, other classes the project's
/// `maxParallel`.
List<(PipelineProject, AgentRepoSpec)> reposForHost(RunnerHost host, List<PipelineProject> projects) => [
  for (final p in projects)
    if (p.enabled &&
        p.provider == CiProviderKind.githubActions &&
        switch (p.hostMode) {
          HostMode.pool || HostMode.labels => true,
          HostMode.pinned => p.pinnedHostIds.contains(host.id),
          HostMode.hostedOnly => false,
        })
      if (p.hostLabels.where(host.labels.contains).toList() case final labels when labels.isNotEmpty)
        (
          p,
          AgentRepoSpec(
            repo: p.repo.fullName,
            slots: {for (final l in labels) l: l == 'wp-deploy' ? 1 : p.maxParallel.clamp(1, 16)},
            maxParallel: p.maxParallel < 1 ? null : p.maxParallel,
            overflow: p.overflow,
            minutesReserve: p.overflowMinutesReserve,
          ),
        ),
];

/// Self-hosted runners must never serve a public repo (a fork PR could run
/// code on the host). Returns why [repos] can't be pushed, or null. A repo
/// whose visibility WorkPulse doesn't know is refused too.
String? publicRepoProblem(List<(PipelineProject, AgentRepoSpec)> repos, List<Project> projects) {
  for (final (p, spec) in repos) {
    final project =
        projects.where((x) => x.id == p.projectId).firstOrNull ??
        projects.where((x) => x.repo?.fullName.toLowerCase() == spec.repo.toLowerCase()).firstOrNull;
    switch (project?.isPrivate) {
      case true:
        continue;
      case false:
        return '${spec.repo} is public: self-hosted runners never serve public repos (a fork PR could run '
            'code on the host). Make the repo private or set its pipelines to GitHub-hosted only.';
      case null:
        return "Couldn't confirm ${spec.repo} is private (WorkPulse hasn't recorded its visibility). Refresh "
            'the projects (Settings → Projects) and try again.';
    }
  }
  return null;
}

/// `home-server` from "Home server": the agent's `hostId` pattern
/// (`^[a-z0-9][a-z0-9-]*$`), at most 16 characters.
String agentHostId(String name) {
  var s = name.toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
  if (s.length > 16) s = s.substring(0, 16).replaceAll(RegExp(r'-+$'), '');
  return s.isEmpty ? 'host' : s;
}

/// The config.json WorkPulse writes. WorkPulse owns `configVersion`,
/// `draining` and `repos` (slots, `maxParallel`, the overflow mode); the
/// rest of [current] (a hand-written config: `hostId`, `namePrefix`,
/// `capacity`, `dispatch`, `queue`, `overflow`, extra per-repo keys) is kept,
/// so adopting a host doesn't rename its runners or change its tuning. A new
/// host gets schema 2 with `capacity.slotsMode: auto`.
///
/// [overrides] (`agentConfigOverrides`: what the user set in Settings →
/// Pipelines, #60) replace those top-level keys and make the file schema 2.
Map<String, Object?> buildAgentConfig({
  required Map<String, Object?>? current,
  required String hostId,
  required String hostName,
  required int configVersion,
  required bool draining,
  required List<AgentRepoSpec> repos,
  Map<String, Object?> overrides = const {},
}) {
  final cur = current ?? const <String, Object?>{};
  final schema = cur['version'] == 1 && overrides.isEmpty ? 1 : 2;
  final id = cur['hostId'] is String && (cur['hostId']! as String).isNotEmpty
      ? cur['hostId']! as String
      : hostId;
  final oldRepos = {
    for (final r
        in (cur['repos'] is List ? cur['repos']! as List : const <Object?>[])
            .whereType<Map<String, Object?>>())
      if (r['repo'] is String) (r['repo']! as String).toLowerCase(): r,
  };
  return {
    ...cur,
    'version': schema,
    'configVersion': configVersion,
    'hostId': id,
    'hostName': cur['hostName'] ?? hostName,
    'runnerImage': cur['runnerImage'] ?? 'workpulse-runner:22.04',
    'namePrefix': cur['namePrefix'] ?? 'wp-$id',
    if (schema == 2) 'capacity': cur['capacity'] ?? {'slotsMode': 'auto'},
    ...overrides,
    'draining': draining,
    'repos': [
      for (final r in repos)
        () {
          final old = oldRepos[r.repo.toLowerCase()] ?? const <String, Object?>{};
          final overflow = switch (r.overflow) {
            final p? when r.minutesReserve != null && schema == 2 => {
              ...?(old['overflow'] as Map<String, Object?>?),
              ..._overflowJson(p),
              'minutesReserve': r.minutesReserve,
            },
            null || NeverOverflow() => old['overflow'],
            final p when schema == 2 => {...?(old['overflow'] as Map<String, Object?>?), ..._overflowJson(p)},
            _ => null,
          };
          return {
            ...old,
            'repo': r.repo,
            'slots': r.slots,
            'maxParallel': r.maxParallel,
            'overflow': overflow,
          }..removeWhere((k, v) => v == null);
        }(),
    ],
  };
}

Map<String, Object?> _overflowJson(OverflowPolicy p) => switch (p) {
  NeverOverflow() => {'mode': 'off'},
  AlwaysOverflow() => {'mode': 'always'},
  OverflowAfterWait(:final wait) => {'mode': 'wait', 'waitMinutes': (wait.inSeconds / 60).ceil()},
  NoHostOnlineOverflow(:final grace) => {
    'mode': 'no-host-online',
    'waitMinutes': (grace.inSeconds / 60).ceil(),
  },
};

/// A runner name in [config] longer than GitHub allows (the agent would
/// refuse the whole file), or null.
String? runnerNameProblem(Map<String, Object?> config) {
  final prefix = config['namePrefix'];
  for (final r
      in (config['repos'] as List?)?.whereType<Map<String, Object?>>() ?? const <Map<String, Object?>>[]) {
    final name = (r['repo'] as String? ?? '').split('/').last;
    for (final e in (r['slots'] as Map<String, Object?>? ?? const {}).entries) {
      final n = '$prefix-$name-${e.key}-${e.value}';
      if (n.length > kMaxRunnerNameLength) {
        return 'Runner name "$n" would be longer than $kMaxRunnerNameLength characters: shorten namePrefix '
            'in the host\'s config.json';
      }
    }
  }
  return null;
}

/// config.json as WorkPulse writes it (2-space indent, trailing newline).
String encodeAgentConfig(Map<String, Object?> config) =>
    '${const JsonEncoder.withIndent('  ').convert(config)}\n';

// --- tar ----------------------------------------------------------------------------

/// One file of a [buildTar] archive.
@immutable
class TarEntry {
  const TarEntry(this.path, this.bytes, {this.mode = 420}); // 0644
  final String path;
  final List<int> bytes;
  final int mode;
}

/// A POSIX ustar archive of [entries] (regular files; parent directories
/// are created by `tar x`). Owner 0, mtime 0, so the same files give the
/// same bytes.
Uint8List buildTar(List<TarEntry> entries) {
  final out = BytesBuilder(copy: false);
  for (final e in entries) {
    final header = Uint8List(512);
    var name = e.path, prefix = '';
    if (utf8.encode(name).length > 100) {
      // ustar: up to 155 bytes of directories in `prefix`, the rest in `name`.
      final split = [
        for (var i = 0; i < name.length; i++)
          if (name[i] == '/') i,
      ].where((i) => i <= 155 && utf8.encode(name.substring(i + 1)).length <= 100).firstOrNull;
      if (split == null) throw ArgumentError('path too long for tar: ${e.path}');
      prefix = name.substring(0, split);
      name = name.substring(split + 1);
    }
    void put(int offset, int length, String value) {
      final b = utf8.encode(value);
      header.setRange(offset, offset + (b.length < length ? b.length : length), b);
    }

    String octal(int v, int width) => '${v.toRadixString(8).padLeft(width - 1, '0')}\x00';
    put(0, 100, name);
    put(100, 8, octal(e.mode, 8));
    put(108, 8, octal(0, 8));
    put(116, 8, octal(0, 8));
    put(124, 12, octal(e.bytes.length, 12));
    put(136, 12, octal(0, 12));
    header.fillRange(148, 156, 0x20); // checksum counts as spaces
    header[156] = 0x30; // '0': regular file
    put(257, 6, 'ustar\x00');
    put(263, 2, '00');
    put(345, 155, prefix);
    final sum = header.fold<int>(0, (a, b) => a + b);
    put(148, 8, '${sum.toRadixString(8).padLeft(6, '0')}\x00 ');
    out
      ..add(header)
      ..add(e.bytes);
    final pad = (512 - e.bytes.length % 512) % 512;
    if (pad > 0) out.add(Uint8List(pad));
  }
  out.add(Uint8List(1024));
  return out.takeBytes();
}

extension on String {
  String? get nullIfEmpty => isEmpty ? null : this;
}
