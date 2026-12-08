import 'dart:async';
import 'dart:io';

import 'package:workpulse_runner_agent/workpulse_runner_agent.dart';

const _usage =
    '''
wp-agent $agentVersion - keeps ephemeral GitHub Actions runners alive on this host.

Usage: wp_agent [--config PATH] [--status PATH]
       wp_agent --smoke-test [--image IMAGE]

  --config  config.json (default: \$WP_AGENT_CONFIG or ~/.config/workpulse-agent/config.json)
  --status  status.json (default: \$WP_AGENT_STATUS or ~/.local/state/workpulse-agent/status.json)

  --smoke-test  start one dind + runner pair without GitHub, run hello-world through dind,
                check there are no host mounts, clean up (image default: workpulse-runner:22.04)

The runner PAT is read from the WP_RUNNER_PAT environment variable.
SIGTERM / SIGINT deregisters every runner and removes its containers before exiting.''';

Future<void> main(List<String> args) async {
  final home = Platform.environment['HOME'] ?? '/root';
  var configPath = Platform.environment['WP_AGENT_CONFIG'] ?? '$home/.config/workpulse-agent/config.json';
  var statusPath =
      Platform.environment['WP_AGENT_STATUS'] ?? '$home/.local/state/workpulse-agent/status.json';
  var smoke = false;
  var image = 'workpulse-runner:22.04';
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--smoke-test':
        smoke = true;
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
    github = HttpGitHubApi(token: pat);
  }

  final sup = Supervisor(
    github: github,
    docker: CliDocker(),
    statusSink: FileStatusSink(statusPath),
    hostProbe: ProcHostProbe(),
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
}
