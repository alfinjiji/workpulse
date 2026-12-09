import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:workpulse_core/workpulse_core.dart' show CapacityConfig;

import 'package:workpulse_runner_agent/workpulse_runner_agent.dart';

const _usage =
    '''
wp-agent $agentVersion - keeps ephemeral GitHub Actions runners alive on this host.

Usage: wp_agent [--config PATH] [--status PATH]
       wp_agent --smoke-test [--image IMAGE]
       wp_agent --probe [--config PATH]

  --config  config.json (default: \$WP_AGENT_CONFIG or ~/.config/workpulse-agent/config.json)
  --status  status.json (default: \$WP_AGENT_STATUS or ~/.local/state/workpulse-agent/status.json);
            the agent keeps its own state.json (overflow) in the same directory

  --smoke-test  start one dind + runner pair without GitHub, run hello-world through dind,
                check there are no host mounts and the job limits, clean up
                (image default: workpulse-runner:22.04)
  --probe       print this host's CPUs, RAM, arch, Docker data-root disk, load and the slot count
                the capacity rules give (from config.json's capacity block if it has one) as JSON

The runner PAT is read from the WP_RUNNER_PAT environment variable. WP_GITHUB_API_URL overrides
the API base (default https://api.github.com; for GitHub Enterprise Server or local testing).
SIGTERM / SIGINT deregisters every runner and removes its containers before exiting.''';

Future<void> main(List<String> args) async {
  final home = Platform.environment['HOME'] ?? '/root';
  var configPath = Platform.environment['WP_AGENT_CONFIG'] ?? '$home/.config/workpulse-agent/config.json';
  var statusPath =
      Platform.environment['WP_AGENT_STATUS'] ?? '$home/.local/state/workpulse-agent/status.json';
  var smoke = false;
  var probe = false;
  var image = 'workpulse-runner:22.04';
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--smoke-test':
        smoke = true;
      case '--probe':
        probe = true;
      case '--image' when i + 1 < args.length:
        image = args[++i];
      case '--config' when i + 1 < args.length:
        configPath = args[++i];
      case '--status' when i + 1 < args.length:
        statusPath = args[++i];
      case '-h' || '--help':
        stdout.writeln(_usage);
        return;
      default:
        stderr.writeln('unknown argument: ${args[i]}\n\n$_usage');
        exitCode = 64;
        return;
    }
  }

  final log = Log();
  if (probe) {
    exitCode = await _probe(configPath);
    return;
  }
  if (smoke) {
    exitCode = await smokeTest(docker: CliDocker(), log: log, runnerImage: image);
    return;
  }
  final pat = (Platform.environment['WP_RUNNER_PAT'] ?? '').trim();
  final GitHubApi github;
  if (pat.isEmpty) {
    github = _NoTokenGitHubApi();
  } else {
    log.addSecret(pat, pinned: true);
    final api = Platform.environment['WP_GITHUB_API_URL'];
    github = HttpGitHubApi(token: pat, baseUri: api == null || api.isEmpty ? null : Uri.parse(api));
  }

  final sup = Supervisor(
    github: github,
    docker: CliDocker(),
    statusSink: FileStatusSink(statusPath),
    hostProbe: ProcHostProbe(),
    diskProbe: DockerDiskProbe(),
    // Overflow (#59): minutes counter, flipped repos and flip history survive restarts.
    stateStore: FileStateStore('${File(statusPath).parent.path}/state.json'),
    log: log,
  )..fallbackHostId = Platform.localHostname;
  if (pat.isEmpty) sup.recordError('WP_RUNNER_PAT is not set (put it in infra/runners/.env)');

  final configFile = File(configPath);
  DateTime? configMtime;
  AgentConfig? load({required bool initial}) {
    try {
      final stat = configFile.statSync();
      if (stat.type == FileSystemEntityType.notFound) {
        if (initial) sup.recordError('config.json not found at $configPath');
        return null;
      }
      if (!initial && stat.modified == configMtime) return null;
      configMtime = stat.modified;
      return AgentConfig.parse(configFile.readAsStringSync());
    } on ConfigException catch (e) {
      sup.recordError('$e${initial ? '' : ' (keeping the previous config)'}');
    } on FileSystemException catch (e) {
      sup.recordError('cannot read $configPath: ${e.message}');
    }
    return null;
  }

  final subs = [
    for (final sig in [ProcessSignal.sigterm, ProcessSignal.sigint])
      sig.watch().listen((s) {
        log.info('received $s');
        sup.stop();
      }),
  ];

  await sup.startup(load(initial: true));
  await sup.run(
    beforeTick: () async {
      final next = load(initial: false);
      if (next != null) await sup.applyConfig(next);
    },
  );
  for (final s in subs) {
    await s.cancel();
  }
  if (github is HttpGitHubApi) github.close();
}

Future<int> _probe(String configPath) async {
  var capacity = const CapacityConfig();
  String source = 'defaults (no config.json)';
  final file = File(configPath);
  if (file.existsSync()) {
    try {
      final c = AgentConfig.parse(file.readAsStringSync());
      if (c.capacity != null) {
        capacity = c.capacity!;
        source = configPath;
      } else {
        source = 'defaults ($configPath is schema 1: fixed slots, no gate, no limits)';
      }
    } on ConfigException catch (e) {
      stderr.writeln('$e (using defaults)');
      source = 'defaults (invalid config.json)';
    }
  }
  final report = await probeReport(
    host: ProcHostProbe(),
    disk: DockerDiskProbe(),
    capacity: capacity,
    capacitySource: source,
  );
  stdout.writeln(const JsonEncoder.withIndent('  ').convert(report));
  return 0;
}

class _NoTokenGitHubApi implements GitHubApi {
  Never _fail(String what) => throw GitHubException('$what: WP_RUNNER_PAT is not set');
  @override
  Future<RepoInfo> getRepo(String repo) async => _fail('read repo $repo');
  @override
  Future<String> registrationToken(String repo) async => _fail('registration token for $repo');
  @override
  Future<List<RunnerInfo>> listRunners(String repo) async => _fail('list runners of $repo');
  @override
  Future<void> deleteRunner(String repo, int id) async => _fail('delete runner of $repo');
  @override
  Future<Conditional<List<QueueRun>>> listRuns(String repo, {required String status, String? etag}) async =>
      _fail('$status runs of $repo');
  @override
  Future<Conditional<List<QueueJob>>> listRunJobs(String repo, int runId, {String? etag}) async =>
      _fail('jobs of run $runId of $repo');
  @override
  Future<String?> getVariable(String repo, String name) async => _fail('read $name of $repo');
  @override
  Future<void> putVariable(String repo, String name, String value) async => _fail('update $name of $repo');
  @override
  Future<void> deleteVariable(String repo, String name) async => _fail('delete $name of $repo');
  @override
  Future<int> actionsMinutesUsed(String account, {required int year, required int month}) async =>
      _fail('billing usage of $account');
}
