import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart' as core;
import 'package:workpulse_runner_agent/workpulse_runner_agent.dart';

/// What WorkPulse's Settings → Pipelines (#60) generates is a config.json
/// this agent accepts, and every setting arrives where the agent reads it.
void main() {
  const host = core.RunnerHost(id: 'home', name: 'Home server', serverId: 'srv-home');
  const hostSettings = core.HostSettings(
    capacity: core.CapacityConfig(
      slotsMode: core.SlotsMode.fixed,
      slots: 3,
      cpuPerJob: 1.5,
      ramPerJobGb: 3,
      reserveCpu: 0.5,
      reserveRamGb: 1,
      loadFactor: 0.9,
      maxMemoryUsedPercent: 90,
      minDiskFreeGb: 20,
    ),
    reserved: {core.prodDeploy: 1, core.ciMain: 1},
  );
  const queue = core.PipelineQueueSettings(
    priorityDispatch: true,
    order: [core.prodDeploy, core.ciMain, core.stagingDeploy, core.ciPr, core.otherClass],
    limits: {core.ciPr: 2},
    idleTimeoutSeconds: 300,
    monthlyMinutes: 3000,
    billingAccount: 'alfinjiji',
  );
  const projects = [
    core.PipelineProject(
      projectId: 'be',
      repo: core.RepoRef('alfinjiji', 'nestofar-be'),
      enabled: true,
      maxParallel: 2,
      overflow: core.OverflowPolicy.afterWait(Duration(minutes: 15)),
      overflowMinutesReserve: 300,
    ),
    core.PipelineProject(
      projectId: 'fe',
      repo: core.RepoRef('alfinjiji', 'nestofar-fe'),
      enabled: true,
      hostMode: core.HostMode.labels,
      hostLabels: ['wp-ci'],
      overflow: core.OverflowPolicy.noHostOnline(Duration(minutes: 5)),
      overflowMinutesReserve: 500,
    ),
    core.PipelineProject(
      projectId: 'api',
      repo: core.RepoRef('alfinjiji', 'api'),
      enabled: true,
      hostMode: core.HostMode.pinned,
      pinnedHostIds: ['home'],
      overflowMinutesReserve: 400,
    ),
  ];

  AgentConfig generate({core.HostSettings? h = hostSettings, core.PipelineQueueSettings? q = queue}) {
    final json = core.buildAgentConfig(
      current: null,
      hostId: 'home',
      hostName: 'Home server',
      configVersion: 9,
      draining: true,
      repos: [for (final (_, r) in core.reposForHost(host, projects)) r],
      overrides: core.agentConfigOverrides(host: h, queue: q),
    );
    return AgentConfig.parse(core.encodeAgentConfig(json));
  }

  test('every host, queue and project setting round-trips through the agent parser', () {
    final c = generate();
    expect(c.configVersion, 9);
    expect(c.draining, isTrue);
    final cap = c.capacity!;
    expect(cap.slotsMode, core.SlotsMode.fixed);
    expect(cap.slots, 3);
    expect(cap.toJson(), hostSettings.capacity.toJson());
    expect(c.dispatch, DispatchMode.priority);
    expect(c.queue.order, queue.order);
    expect(c.queue.limits, {core.ciPr: 2});
    expect(c.queue.reserved, {core.prodDeploy: 1, core.ciMain: 1});
    expect(c.queue.idleTimeout, const Duration(seconds: 300));
    expect(c.overflow.monthlyMinutes, 3000);
    expect(c.overflow.billingAccount, 'alfinjiji');

    final repos = {for (final r in c.repos) r.repo: r};
    expect(repos.keys, ['alfinjiji/nestofar-be', 'alfinjiji/nestofar-fe', 'alfinjiji/api']);
    final be = repos['alfinjiji/nestofar-be']!;
    expect(be.slots, {'wp-ci': 2, 'wp-deploy': 1});
    expect(be.maxParallel, 2);
    expect(be.overflow.policy, const core.OverflowPolicy.afterWait(Duration(minutes: 15)));
    expect(be.overflow.minutesReserve, 300);
    final fe = repos['alfinjiji/nestofar-fe']!;
    expect(fe.slots, {'wp-ci': 1});
    expect(fe.overflow.policy, const core.OverflowPolicy.noHostOnline(Duration(minutes: 5)));
    final api = repos['alfinjiji/api']!;
    expect(api.overflow.enabled, isFalse);
    expect(api.overflow.minutesReserve, 400);
  });

  test('auto slots and simple dispatch parse too; nothing set gives the defaults', () {
    final c = generate(h: const core.HostSettings(), q: const core.PipelineQueueSettings());
    expect(c.capacity!.slotsMode, core.SlotsMode.auto);
    expect(c.dispatch, DispatchMode.simple);
    expect(c.queue.reserved, {core.stagingDeploy: 1});
    final bare = generate(h: null, q: null);
    expect(bare.capacity!.slotsMode, core.SlotsMode.auto);
    expect(bare.dispatch, DispatchMode.simple);
  });
}
