import 'dart:async';
import 'dart:math' as math;

import 'package:workpulse_core/workpulse_core.dart'
    show
        CapacityConfig,
        DispatchJob,
        DispatchPlan,
        DispatchRepo,
        DispatchRunner,
        LoadSample,
        PlannedJob,
        diskBelowThreshold,
        dispatchOffset,
        expiredIdle,
        gateReason,
        kAgentVersion,
        planDispatch;

import 'capability.dart';
import 'config.dart';
import 'docker.dart';
import 'github_api.dart';
import 'log.dart';
import 'overflow.dart';
import 'queue_poller.dart';
import 'status.dart';

/// Reported as `agentVersion` in status.json; WorkPulse offers "Update agent" when it ships a newer
/// one. Lives in core so the app and the agent agree.
const agentVersion = kAgentVersion;

/// Where things live inside the runner container (see infra/runners/runner.Dockerfile).
const runnerWorkDir = '/home/runner/_work';
const runnerToolCache = '/opt/hostedtoolcache';
const dindSocketDir = '/dind-sock';

/// gid of the `docker` group in the runner image; dind hands its unix socket to this group.
const runnerDockerGid = 2375;
const dindImage = 'docker:dind';

/// Volume names of a slot. All but [toolCache] are recycled with the slot after every job.
class SlotVolumes {
  SlotVolumes(String slotId)
    : dindData = 'wp-dind-$slotId',
      certs = 'wp-certs-$slotId',
      socket = 'wp-sock-$slotId',
      work = 'wp-work-$slotId',
      toolCache = 'wp-toolcache-$slotId';
  final String dindData;
  final String certs;
  final String socket;
  final String work;
  final String toolCache;

  List<String> get recycled => [dindData, certs, socket, work];
}

/// What the agent knows about one slot.
class _Slot {
  _Slot(this.spec, DateTime now) : since = now, nextAttempt = now;
  final SlotSpec spec;
  RunnerState state = RunnerState.starting;
  DateTime since;
  int jobsCompleted = 0;
  String? lastError;

  /// The runner + dind pair currently exists.
  bool active = false;
  int failures = 0;
  DateTime nextAttempt;

  /// Priority dispatch: the queued job this runner was registered for, its class and when.
  DispatchJob? job;
  DateTime? startedAt;

  void clearJob() {
    job = null;
    startedAt = null;
  }

  void set(RunnerState s, DateTime now) {
    if (s != state) since = now;
    state = s;
  }
}

/// Keeps one ephemeral runner + dind pair alive per configured slot.
///
/// Single-threaded polling design: [tick] does everything (create, detect exits, recycle, poll
/// GitHub, write status). [run] calls it every [tickInterval] until [stop].
class Supervisor {
  Supervisor({
    required this.github,
    required this.docker,
    required this.statusSink,
    required this.hostProbe,
    required this.log,
    this.diskProbe,
    StateStore? stateStore,
    DateTime Function()? clock,
    this.tickInterval = const Duration(seconds: 5),
    this.githubPollInterval = const Duration(seconds: 15),
    this.visibilityRecheckInterval = const Duration(seconds: 60),
    this.minBackoff = const Duration(seconds: 5),
    this.maxBackoff = const Duration(minutes: 5),
    this.diskProbeInterval = const Duration(seconds: 60),
  }) : _clock = clock ?? DateTime.now {
    _startedAt = _clock();
    overflow = OverflowController(
      github: github,
      log: log,
      store: stateStore,
      clock: _clock,
      onError: recordError,
    );
  }

  /// Overflow to GitHub-hosted runners (#59).
  late final OverflowController overflow;

  final GitHubApi github;
  final Docker docker;
  final StatusSink statusSink;
  final HostProbe hostProbe;

  /// Free space on the Docker data root, for the gate; null = never measured (disk is ignored).
  final DiskProbe? diskProbe;
  final Log log;
  final DateTime Function() _clock;
  final Duration tickInterval;
  final Duration githubPollInterval;
  final Duration visibilityRecheckInterval;
  final Duration minBackoff;
  final Duration maxBackoff;
  final Duration diskProbeInterval;

  late final DateTime _startedAt;
  AgentConfig? _config;
  String _fallbackHostId = 'unknown';
  final Map<String, _Slot> _slots = {};

  /// repo -> refusal reason.
  final Map<String, String> _refused = {};
  final Map<String, DateTime> _repoCheckedAt = {};
  final Map<String, Map<String, RunnerInfo>> _ghRunners = {};
  final Map<String, DateTime> _ghPolledAt = {};
  final List<AgentError> _errors = [];
  final Completer<void> _stop = Completer<void>();

  /// Live-load gate (schema 2 only): why no new runner starts; null = open.
  String? _gate;

  /// Host-wide cap on runner + dind pairs; null = every configured slot.
  int? _slotLimit;
  double? _diskFreeGb;
  DateTime? _diskAt;
  String? _diskError;
  bool _stopped = false;

  /// repo -> default branch (from the visibility check), for `ci-main`.
  final Map<String, String> _defaultBranch = {};
  late final QueuePoller queuePoller = QueuePoller(github: github, log: log, clock: _clock);

  /// The last priority-dispatch plan (for status.json); null in simple mode.
  DispatchPlan? _plan;

  /// The last `docker ps` worked (overflow counts a dead Docker as offline).
  bool _dockerOk = true;

  /// Queued jobs priority dispatch read this tick (overflow reuses them).
  List<DispatchJob>? _queuedThisTick;
  final Map<String, DateTime> _othersPolledAt = {};

  bool get _priority => _config?.dispatch == DispatchMode.priority;

  bool get stopping => _stop.isCompleted;

  /// Current gate reason (null when open or on schema 1 configs).
  String? get gate => _gate;
  AgentConfig? get config => _config;

  /// For a status file when there is no valid config yet.
  set fallbackHostId(String id) => _fallbackHostId = id;

  /// Records an error in status.json and the log.
  void recordError(String message) {
    final m = log.redact(message);
    log.error(m);
    _errors.add(AgentError(_clock(), m));
    if (_errors.length > 20) _errors.removeAt(0);
  }

  /// Clean up leftovers of a previous run. Call once before the first [applyConfig].
  Future<void> startup(AgentConfig? config) async {
    log.info('wp-agent $agentVersion starting');
    await _sweep(config);
    await overflow.load();
    if (config != null) await applyConfig(config);
    await writeStatus();
  }

  /// Applies a (new) config: removes slots that disappeared, adds new ones.
  Future<void> applyConfig(AgentConfig config) async {
    final old = _config;
    _config = config;
    final wanted = {for (final s in config.slotSpecs) s.slotId: s};
    for (final id in _slots.keys.toList()) {
      final cur = _slots[id]!;
      final next = wanted[id];
      if (next == null || next.repo != cur.spec.repo || next.runnerName != cur.spec.runnerName) {
        log.info('slot $id removed from config');
        await _teardownSlot(cur, deregister: true);
        _slots.remove(id);
      }
    }
    for (final s in wanted.values) {
      _slots.putIfAbsent(s.slotId, () => _Slot(s, _clock()));
    }
    _refused.removeWhere((repo, _) => !config.repos.any((r) => r.repo == repo));
    if (config.dispatch != DispatchMode.priority) _plan = null;
    if (old == null || old.configVersion != config.configVersion) {
      log.info(
        'applied configVersion ${config.configVersion}: ${_slots.length} slot(s) on '
        '${config.repos.length} repo(s), ${config.dispatch.name} dispatch',
      );
    }
  }

  /// One pass of the control loop.
  Future<void> tick() async {
    if (stopping) return;
    final now = _clock();
    List<ContainerStatus> containers;
    try {
      containers = await docker.listContainers();
    } on DockerException catch (e) {
      recordError('docker: $e');
      _dockerOk = false;
      await _overflowTick();
      await writeStatus();
      return;
    }
    _dockerOk = true;
    _queuedThisTick = null;
    final byName = {for (final c in containers) c.name: c};

    await _pollGitHub(now);

    for (final slot in _slots.values.toList()) {
      if (stopping) break;
      if (_refused.containsKey(slot.spec.repo) && slot.active) {
        await _teardownSlot(slot, deregister: true);
      }
      if (slot.active) {
        await _checkActive(slot, byName, now);
      }
    }

    // Capacity (schema 2): host-wide slot cap and the live-load gate decide which of the
    // inactive slots may register a runner now. The rest wait; their jobs queue on GitHub.
    await _updateCapacity(now);
    if (_logDrain(_config?.draining ?? false)) {
      await _drain(now);
      await _overflowTick();
      await writeStatus();
      return;
    }
    final limit = _slotLimit;
    var active = _slots.values.where((s) => s.active).length;
    if (limit != null && active > limit) {
      active -= await _trimIdle(active - limit, now);
    }
    if (_priority) {
      await _dispatch(now);
      await _overflowTick();
      await writeStatus();
      return;
    }
    for (final slot in _creationOrder()) {
      if (stopping) break;
      if (slot.active || _clock().isBefore(slot.nextAttempt)) continue;
      if (_gate != null || (limit != null && active >= limit)) {
        _hold(slot, now);
        continue;
      }
      await _create(slot);
      if (slot.active) active++;
    }
    await _overflowTick();
    await writeStatus();
  }

  /// Overflow (#59): what this host sees of every repo with overflow on, then the controller
  /// decides and flips / restores. In simple dispatch the queue is polled here (ETags: an
  /// unchanged queue costs nothing); priority dispatch has polled it already this tick.
  Future<void> _overflowTick() async {
    final config = _config;
    if (config == null || stopping) return;
    final enabled = {
      for (final r in config.repos)
        if (r.overflow.enabled) r.repo,
    };
    final allowed = <String>{};
    for (final repo in enabled) {
      if (await _checkVisibility(repo) == null) allowed.add(repo);
    }
    var queued = _queuedThisTick;
    if (queued == null && allowed.isNotEmpty) {
      queued = await queuePoller.poll(allowed.toList(), (r) => _defaultBranch[r], trackHosted: allowed);
    }
    final views = {
      for (final repo in enabled) repo: _overflowView(repo, allowed.contains(repo), queued ?? const []),
    };
    await overflow.tick(
      config: config,
      views: views,
      otherRunnerOnline: _otherRunnerOnline,
      finished: queuePoller.drainFinishedHosted(),
    );
  }

  OverflowRepoView _overflowView(String repo, bool allowed, List<DispatchJob> queued) {
    final slots = _slots.values.where((s) => s.spec.repo == repo).toList();
    final limit = _slotLimit;
    final online =
        _dockerOk &&
        allowed &&
        _gate == null &&
        !(_config?.draining ?? false) &&
        (limit == null || limit > 0) &&
        slots.any((s) => s.state != RunnerState.error);
    final active = _slots.values.where((s) => s.active).length;
    final waitingRunner = slots.any(
      (s) => s.active && s.job == null && (s.state == RunnerState.idle || s.state == RunnerState.starting),
    );
    final freeSlot = slots.any((s) => !s.active) && (limit == null || active < limit);
    DateTime? oldest;
    for (final j in queued) {
      if (j.repo == repo && (oldest == null || j.createdAt.isBefore(oldest))) oldest = j.createdAt;
    }
    return OverflowRepoView(
      allowed: allowed,
      online: online,
      hasRoom: online && (waitingRunner || freeSlot),
      oldestQueuedAt: oldest,
      hostedActive: queuePoller.hostedActive(repo),
    );
  }

  /// A runner of another host (not our name prefix) is online for [repo]; the runner list is
  /// read at most once a minute, only while this host is offline for a `no-host-online` repo.
  Future<bool> _otherRunnerOnline(String repo) async {
    final now = _clock();
    final last = _othersPolledAt[repo];
    if (last == null || now.difference(last) >= visibilityRecheckInterval) {
      _othersPolledAt[repo] = now;
      try {
        final list = await github.listRunners(repo);
        _ghRunners[repo] = {for (final r in list) r.name: r};
      } on GitHubException catch (e) {
        log.warn('runner list of $repo: ${e.message}');
      }
    }
    final prefix = '${_config!.namePrefix}-';
    return (_ghRunners[repo]?.values ?? const <RunnerInfo>[]).any(
      (r) => r.online && !r.name.startsWith(prefix),
    );
  }

  /// Priority dispatch (#58): removes runners idle for too long, reads the queued jobs of the
  /// allowed repos, plans with core's [planDispatch] and registers one runner per chosen job.
  Future<void> _dispatch(DateTime now) async {
    final config = _config!;
    await _retireIdle(now, config.queue.idleTimeout);

    final repos = <String>[];
    for (final r in config.repos) {
      final problem = await _checkVisibility(r.repo);
      if (problem == null) repos.add(r.repo);
    }
    final queued = await queuePoller.poll(
      repos,
      (r) => _defaultBranch[r],
      trackHosted: {
        for (final r in config.repos)
          if (r.overflow.enabled && repos.contains(r.repo)) r.repo,
      },
    );
    _queuedThisTick = queued;
    final slotLimit = _slotLimit ?? config.slotTotals.values.fold<int>(0, (a, b) => a + b);
    final active = _slots.values.where((s) => s.active).toList();
    final plan = planDispatch(
      slotLimit: slotLimit,
      gateOpen: _gate == null,
      config: config.queue,
      runners: [
        for (final s in active)
          DispatchRunner(
            repo: s.spec.repo,
            runnerLabel: s.spec.cls,
            priorityClass: s.job?.priorityClass,
            busy: s.state == RunnerState.busy,
          ),
      ],
      queued: queued,
      repos: [
        for (final r in config.repos)
          if (repos.contains(r.repo))
            DispatchRepo(repo: r.repo, labelSlots: r.slots, maxParallel: r.maxParallel),
      ],
    );
    _plan = plan;

    for (final reg in plan.registrations) {
      if (stopping) break;
      final slot = _slots.values
          .where((s) => !s.active && s.spec.repo == reg.repo && s.spec.cls == reg.runnerLabel)
          .where((s) => !_clock().isBefore(s.nextAttempt))
          .firstOrNull;
      if (slot == null) continue; // every slot of that repo and label is backing off
      slot.job = reg.job;
      await _create(slot);
      if (slot.active) {
        slot.startedAt = _clock();
        final waited = _clock().difference(reg.job.createdAt).inSeconds;
        log.info(
          'dispatch: ${slot.spec.runnerName} (${reg.runnerLabel}) for ${reg.priorityClass} job '
          '"${reg.job.name}" #${reg.job.jobId} of ${reg.repo}, queued ${waited}s',
        );
      } else {
        slot.clearJob();
      }
    }
    for (final s in _slots.values) {
      if (!s.active && s.state != RunnerState.error) s.set(RunnerState.stopped, now);
    }
  }

  bool _draining = false;

  /// Logs entering and leaving drain; returns [draining].
  bool _logDrain(bool draining) {
    if (draining && !_draining) {
      log.warn('draining: no new runners; idle ones are removed, busy ones finish their job');
    } else if (!draining && _draining) {
      log.info('drain lifted: runners register again');
    }
    return _draining = draining;
  }

  /// Drain (config `draining: true`): deregisters and removes every runner that isn't running a
  /// job (checked against GitHub once more, so one that just took a job is left alone); busy ones
  /// finish and, when their runner exits, are not replaced. Nothing new registers.
  Future<void> _drain(DateTime now) async {
    _plan = null;
    final idle = [
      for (final s in _slots.values)
        if (s.active && s.state != RunnerState.busy) s,
    ];
    final fresh = <String, Map<String, RunnerInfo>?>{};
    for (final slot in idle) {
      final repo = slot.spec.repo;
      if (!fresh.containsKey(repo)) {
        try {
          final list = await github.listRunners(repo);
          fresh[repo] = _ghRunners[repo] = {for (final r in list) r.name: r};
          _ghPolledAt[repo] = now;
        } on GitHubException catch (e) {
          // Without a fresh list we can't tell idle from just-busy: try again next tick.
          log.warn('runner list of $repo: ${e.message}');
          fresh[repo] = null;
        }
      }
      final runners = fresh[repo];
      if (runners == null) continue;
      if (runners[slot.spec.runnerName]?.busy ?? false) {
        slot.set(RunnerState.busy, now);
        continue;
      }
      log.info('${slot.spec.runnerName}: draining; removing idle runner');
      await _teardownSlot(slot, deregister: true);
      slot.clearJob();
      slot.set(RunnerState.stopped, now);
    }
    for (final s in _slots.values) {
      if (!s.active) s.set(RunnerState.stopped, now);
    }
  }

  /// Deregisters and removes runners that have not been busy for [timeout] (a job they were
  /// registered for went to another runner or host, or was cancelled). Checks GitHub once more
  /// first so a runner that just took a job is left alone.
  Future<void> _retireIdle(DateTime now, Duration timeout) async {
    final idleSince = {
      for (final s in _slots.values)
        if (s.active) s: (s.state == RunnerState.idle || s.state == RunnerState.starting) ? s.since : null,
    };
    final expired = expiredIdle(idleSince, now, timeout);
    if (expired.isEmpty) return;
    final fresh = <String, Map<String, RunnerInfo>>{};
    for (final slot in expired) {
      final repo = slot.spec.repo;
      if (!fresh.containsKey(repo)) {
        try {
          final list = await github.listRunners(repo);
          fresh[repo] = _ghRunners[repo] = {for (final r in list) r.name: r};
          _ghPolledAt[repo] = now;
        } on GitHubException catch (e) {
          log.warn('runner list of $repo: ${e.message}');
          continue;
        }
      }
      if (fresh[repo]?[slot.spec.runnerName]?.busy ?? false) {
        slot.set(RunnerState.busy, now);
        continue;
      }
      log.info('${slot.spec.runnerName}: idle for ${timeout.inSeconds}s without a job; removing it');
      await _teardownSlot(slot, deregister: true);
      slot.clearJob();
      slot.set(RunnerState.stopped, now);
    }
  }

  /// Inactive slots in the order they get capacity: the first slot of every repo/class (config
  /// order), then every second one, and so on, so one repo cannot take the whole host.
  List<_Slot> _creationOrder() {
    final list = _slots.values.toList();
    final index = {for (final (i, s) in list.indexed) s: i};
    return list..sort((a, b) {
      final byN = a.spec.n.compareTo(b.spec.n);
      return byN != 0 ? byN : index[a]!.compareTo(index[b]!);
    });
  }

  /// A slot that may not start a runner yet (gate closed or host at its slot limit).
  void _hold(_Slot slot, DateTime now) {
    if (slot.state == RunnerState.error) return;
    slot.set(RunnerState.stopped, now);
  }

  /// When the slot limit dropped below what is running (config edit): removes up to [excess]
  /// idle runners, last in creation order first. Busy ones finish their job. Returns how many.
  Future<int> _trimIdle(int excess, DateTime now) async {
    var removed = 0;
    for (final slot in _creationOrder().reversed) {
      if (removed >= excess) break;
      if (!slot.active || slot.state != RunnerState.idle) continue;
      log.info('${slot.spec.runnerName}: above the host slot limit ($_slotLimit); removing idle runner');
      await _teardownSlot(slot, deregister: true);
      _hold(slot, now);
      removed++;
    }
    return removed;
  }

  /// Recomputes [_slotLimit] and [_gate] from the config and the live load. When disk is at or
  /// below the threshold, first prunes what finished slots left behind and measures again.
  Future<void> _updateCapacity(DateTime now) async {
    final capacity = _config?.capacity;
    if (capacity == null) {
      _slotLimit = null;
      _setGate(null);
      return;
    }
    final cap = hostProbe.capability();
    _slotLimit = capacity.slotLimit(cores: cap.cpus, ramGb: cap.memoryGb);
    await _measureDisk(now);
    var sample = _sample(capacity);
    if (diskBelowThreshold(sample, capacity)) {
      await _pruneForDisk();
      await _measureDisk(now, force: true);
      sample = _sample(capacity);
    }
    _setGate(gateReason(cores: cap.cpus, load: sample, config: capacity));
  }

  LoadSample _sample(CapacityConfig capacity) {
    final load = hostProbe.load();
    return LoadSample(load1: load.load1, memoryUsedPercent: load.memoryUsedPercent, diskFreeGb: _diskFreeGb);
  }

  /// Logs transitions only (the reason's numbers change every tick; status.json has them).
  void _setGate(String? reason) {
    if (reason != null && _gate == null) {
      log.warn('gate closed: $reason (no new runners until it reopens)');
    } else if (reason == null && _gate != null) {
      log.info('gate open again (was: $_gate)');
    }
    _gate = reason;
  }

  Future<void> _measureDisk(DateTime now, {bool force = false}) async {
    final probe = diskProbe;
    if (probe == null) return;
    final last = _diskAt;
    if (!force && last != null && now.difference(last) < diskProbeInterval) return;
    _diskAt = now;
    try {
      final d = await probe.measure();
      _diskFreeGb = d?.freeGb;
      _diskError = null;
    } on Object catch (e) {
      _diskFreeGb = null;
      final msg = 'disk probe failed, the gate ignores disk until it works: $e';
      if (_diskError != msg) recordError(msg);
      _diskError = msg;
    }
  }

  /// Low disk: removes the leftovers of finished slots: labelled containers, networks and
  /// volumes (dind data with its images, work dirs, tool caches) of every slot that has no
  /// runner + dind pair right now. Never touches active slots or unlabelled resources.
  Future<void> _pruneForDisk() async {
    final activeIds = {
      for (final s in _slots.values)
        if (s.active) s.spec.slotId,
    };
    bool finished(Map<String, String> labels) {
      final id = labels[slotLabel];
      return id != null && !activeIds.contains(id);
    }

    try {
      final containers = [
        for (final c in await docker.listContainers())
          if (finished(c.labels)) c.name,
      ];
      await docker.removeContainers(containers);
      final volumes = [
        for (final v in await docker.listVolumes())
          if (finished(v.labels)) v.name,
      ];
      await docker.removeVolumes(volumes);
      final networks = [
        for (final n in await docker.listNetworks())
          if (finished(n.labels)) n.name,
      ];
      await docker.removeNetworks(networks);
      log.warn(
        'low disk: pruned ${containers.length} container(s), ${volumes.length} volume(s) and '
        '${networks.length} network(s) of finished slots',
      );
    } on DockerException catch (e) {
      recordError('disk cleanup: $e');
    }
  }

  /// Runs [tick] until [stop], then deregisters and removes everything. [beforeTick] can e.g.
  /// reload the config.
  Future<void> run({Future<void> Function()? beforeTick}) async {
    final c = _config;
    if (c != null && c.dispatch == DispatchMode.priority) {
      // Several hosts serving the same repos: poll and register at different moments.
      await Future.any([Future<void>.delayed(dispatchOffset(c.hostId, tickInterval)), _stop.future]);
    }
    while (!stopping) {
      if (beforeTick != null) await beforeTick();
      await tick();
      await Future.any([Future<void>.delayed(tickInterval), _stop.future]);
    }
    await shutdown();
  }

  void stop() {
    if (!_stop.isCompleted) _stop.complete();
  }

  /// Deregisters every runner, removes all labelled containers, recycled volumes and networks.
  /// Tool-cache volumes are kept (they are only removed by `make clean`).
  Future<void> shutdown() async {
    if (_stopped) return;
    _stopped = true;
    stop();
    log.info('shutting down: removing runners and deregistering them from GitHub');
    await _sweep(_config);
    final now = _clock();
    for (final s in _slots.values) {
      s.active = false;
      s.set(RunnerState.stopped, now);
    }
    await writeStatus();
    log.info('stopped');
  }

  Future<void> writeStatus() async {
    final c = _config;
    final cap = hostProbe.capability().withDisk(_diskFreeGb);
    final capacity = c?.capacity;
    final totals = c?.slotTotals ?? const <String, int>{};
    final status = AgentStatus(
      hostId: c?.hostId ?? _fallbackHostId,
      hostName: c?.hostName ?? _fallbackHostId,
      agentVersion: agentVersion,
      appliedConfigVersion: c?.configVersion,
      updatedAt: _clock(),
      startedAt: _startedAt,
      capability: cap,
      classes: [
        for (final e in totals.entries)
          if (e.value > 0) e.key,
      ]..sort(),
      load: hostProbe.load().withDisk(_diskFreeGb),
      gate: _gate,
      draining: c?.draining ?? false,
      capacity: capacity == null
          ? null
          : CapacityStatus(
              slotsMode: capacity.slotsMode.name,
              slotLimit: _slotLimit,
              activeSlots: _slots.values.where((s) => s.active).length,
              cpusPerJob: capacity.jobCpus(cap.cpus),
              memoryMbPerJob: capacity.jobMemoryMb,
            ),
      slots: totals,
      runners: [
        for (final s in _slots.values)
          RunnerStatus(
            name: s.spec.runnerName,
            slotId: s.spec.slotId,
            repo: s.spec.repo,
            cls: s.spec.cls,
            state: s.state,
            since: s.since,
            jobsCompleted: s.jobsCompleted,
            lastError: s.lastError,
            priorityClass: s.job?.priorityClass,
            job: s.job,
            startedAt: s.startedAt,
          ),
      ],
      refusedRepos: Map.of(_refused),
      errors: List.of(_errors),
      dispatch: (c?.dispatch ?? DispatchMode.simple).name,
      classSlots: _plan?.classSlots ?? const [],
      overflow: overflow.statusJson(_clock()),
      queuedJobs: [
        for (final j in _plan?.jobs ?? const <PlannedJob>[])
          QueuedJobStatus(j.job, dispatched: j.dispatched, reason: j.reason),
      ],
    );
    try {
      await statusSink.write(status);
    } on Object catch (e) {
      log.error('cannot write status.json: $e');
    }
  }

  // --- slot lifecycle ---

  Future<void> _checkActive(_Slot slot, Map<String, ContainerStatus> byName, DateTime now) async {
    final runner = byName[slot.spec.runnerContainer];
    final dind = byName[slot.spec.dindContainer];
    if (runner != null && runner.running && dind != null && dind.running) {
      final gh = _ghRunners[slot.spec.repo]?[slot.spec.runnerName];
      if (gh == null) {
        // Not registered yet (or GitHub not polled yet): container up counts as idle once polled.
        slot.set(_ghRunners.containsKey(slot.spec.repo) ? RunnerState.starting : RunnerState.idle, now);
      } else if (gh.busy) {
        slot.set(RunnerState.busy, now);
      } else {
        slot.set(gh.online ? RunnerState.idle : RunnerState.starting, now);
      }
      return;
    }

    // The pair is broken or the runner finished its one job: recycle it.
    String? error;
    if (runner == null) {
      error = 'runner container disappeared';
    } else if (runner.running) {
      error = 'dind container stopped';
    } else if (runner.exitCode == 0) {
      slot.jobsCompleted++;
      log.info(
        '${slot.spec.runnerName}: runner exited after its job; '
        '${_priority ? 'removing it (a new runner registers for the next queued job)' : 'recycling'}',
      );
    } else {
      error = 'runner exited with code ${runner.exitCode}';
      final tail = await docker.logsTail(slot.spec.runnerContainer, 15);
      if (tail.isNotEmpty) log.warn('${slot.spec.runnerContainer} output:\n$tail');
    }
    await _teardownSlot(slot, deregister: error != null);
    if (_priority) slot.clearJob();
    if (error == null) {
      slot.failures = 0;
      slot.lastError = null;
      // Priority dispatch registers a new runner only for the next queued job.
      slot.set(_priority ? RunnerState.stopped : RunnerState.restarting, now);
      slot.nextAttempt = now;
    } else {
      _fail(slot, error);
    }
  }

  Future<void> _create(_Slot slot) async {
    final spec = slot.spec;
    final config = _config!;
    final now = _clock();
    if (slot.state != RunnerState.error) {
      slot.set(slot.jobsCompleted > 0 ? RunnerState.restarting : RunnerState.starting, now);
    }

    // 1. Never put a runner on a repo that is not private.
    final problem = await _checkVisibility(spec.repo, force: true);
    if (problem != null) {
      if (problem.refused) {
        slot.lastError = problem.reason;
        slot.set(RunnerState.error, now);
        slot.nextAttempt = now.add(maxBackoff);
      } else {
        _fail(slot, problem.reason);
      }
      return;
    }

    // 2. Registration token (short-lived, single use).
    String token;
    try {
      token = await github.registrationToken(spec.repo);
      log.addSecret(token);
    } on GitHubException catch (e) {
      _fail(slot, e.message);
      return;
    }

    // 3. Network, volumes, dind, runner.
    final vols = SlotVolumes(spec.slotId);
    final labels = {agentLabel: '1', slotLabel: spec.slotId};
    try {
      await docker.createNetwork(spec.network, labels);
      for (final v in vols.recycled) {
        await docker.createVolume(v, labels);
      }
      await docker.createVolume(vols.toolCache, {...labels, kindLabel: kindCache});
      final limits = jobLimits(config, hostProbe.capability().cpus);
      await docker.run(dindSpec(spec, limits: limits));
      await docker.run(runnerSpec(spec, config.runnerImage, token, limits: limits));
    } on DockerException catch (e) {
      await _teardownSlot(slot, deregister: false);
      _fail(slot, 'docker: $e');
      return;
    }
    slot.active = true;
    slot.lastError = null;
    slot.set(RunnerState.starting, _clock());
    log.info('${spec.runnerName}: started ${spec.runnerContainer} + ${spec.dindContainer}');
  }

  /// `docker:dind` with TLS on tcp/2376 (entrypoint default) plus a unix socket in a per-slot
  /// volume that the runner container exposes as /var/run/docker.sock.
  /// The per-job budget as container limits (each of runner and dind gets it); null for
  /// schema 1 configs (unlimited, as before).
  static JobLimits? jobLimits(AgentConfig config, int cores) {
    final c = config.capacity;
    if (c == null) return null;
    return JobLimits(cpus: c.jobCpus(cores), memoryMb: c.jobMemoryMb);
  }

  static ContainerSpec dindSpec(SlotSpec spec, {JobLimits? limits}) {
    final vols = SlotVolumes(spec.slotId);
    return ContainerSpec(
      name: spec.dindContainer,
      image: dindImage,
      labels: {agentLabel: '1', slotLabel: spec.slotId, 'workpulse.role': 'dind'},
      hostname: spec.dindContainer,
      network: spec.network,
      networkAliases: ['docker'],
      privileged: true,
      limits: limits,
      env: {'DOCKER_TLS_CERTDIR': '/certs'},
      mounts: [
        VolumeMount(vols.dindData, '/var/lib/docker'),
        VolumeMount(vols.certs, '/certs'),
        VolumeMount(vols.socket, dindSocketDir),
        // Same path as in the runner so `docker run -v $PWD:...` from a job sees the checkout.
        VolumeMount(vols.work, runnerWorkDir),
      ],
      // Extra flags are appended to the entrypoint's defaults (unix + TLS tcp hosts).
      command: ['--host=unix://$dindSocketDir/docker.sock', '--group=$runnerDockerGid'],
    );
  }

  static ContainerSpec runnerSpec(SlotSpec spec, String image, String token, {JobLimits? limits}) {
    final vols = SlotVolumes(spec.slotId);
    return ContainerSpec(
      name: spec.runnerContainer,
      image: image,
      labels: {agentLabel: '1', slotLabel: spec.slotId, 'workpulse.role': 'runner'},
      hostname: spec.runnerContainer,
      network: spec.network,
      limits: limits,
      env: {
        'RUNNER_URL': 'https://github.com/${spec.repo}',
        'RUNNER_NAME': spec.runnerName,
        'RUNNER_LABELS': spec.customLabels,
        'RUNNER_TOOL_CACHE': runnerToolCache,
        'AGENT_TOOLSDIRECTORY': runnerToolCache,
        'WP_DIND_HOST': spec.dindContainer,
      },
      secretEnv: {'RUNNER_TOKEN': token},
      mounts: [
        VolumeMount(vols.socket, dindSocketDir),
        VolumeMount(vols.certs, '/certs', readOnly: true),
        VolumeMount(vols.work, runnerWorkDir),
        VolumeMount(vols.toolCache, runnerToolCache),
      ],
    );
  }

  void _fail(_Slot slot, String message) {
    slot.failures++;
    final delay = backoff(slot.failures, minBackoff, maxBackoff);
    slot.lastError = log.redact(message);
    slot.set(RunnerState.error, _clock());
    slot.nextAttempt = _clock().add(delay);
    recordError('${slot.spec.runnerName}: $message (retry in ${delay.inSeconds}s)');
  }

  /// Exponential backoff: min, 2*min, 4*min ... capped at max.
  static Duration backoff(int failures, Duration min, Duration max) {
    final factor = math.pow(2, math.max(0, math.min(failures - 1, 20))).toInt();
    final d = min * factor;
    return d > max ? max : d;
  }

  /// Removes a slot's containers, recycled volumes and network; optionally deletes its GitHub
  /// registration. The tool-cache volume is kept.
  Future<void> _teardownSlot(_Slot slot, {required bool deregister}) async {
    final spec = slot.spec;
    try {
      await docker.removeContainers([spec.runnerContainer, spec.dindContainer]);
      await docker.removeVolumes(SlotVolumes(spec.slotId).recycled);
      await docker.removeNetworks([spec.network]);
    } on DockerException catch (e) {
      recordError('cleanup of ${spec.slotId}: $e');
    }
    slot.active = false;
    if (deregister) await _deregister(spec.repo, {spec.runnerName});
  }

  /// Removes everything labelled by the agent (except tool caches) and deregisters every runner
  /// name the config defines.
  Future<void> _sweep(AgentConfig? config) async {
    try {
      final containers = await docker.listContainers();
      await docker.removeContainers([for (final c in containers) c.name]);
    } on DockerException catch (e) {
      recordError('cleanup: $e');
    }
    if (config != null) {
      for (final r in config.repos) {
        final names = {
          for (final s in config.slotSpecs)
            if (s.repo == r.repo) s.runnerName,
        };
        if (names.isNotEmpty) await _deregister(r.repo, names);
      }
    }
    try {
      final vols = await docker.listVolumes();
      await docker.removeVolumes([
        for (final v in vols)
          if (v.labels[kindLabel] != kindCache) v.name,
      ]);
      final nets = await docker.listNetworks();
      await docker.removeNetworks([for (final n in nets) n.name]);
    } on DockerException catch (e) {
      recordError('cleanup: $e');
    }
  }

  Future<void> _deregister(String repo, Set<String> names) async {
    try {
      final runners = await github.listRunners(repo);
      for (final r in runners.where((r) => names.contains(r.name))) {
        await github.deleteRunner(repo, r.id);
        log.info('deregistered ${r.name} from $repo');
      }
    } on GitHubException catch (e) {
      if (e.statusCode == 404) {
        // Repo gone or invisible to the PAT: nothing of ours can be registered there.
        log.warn('deregister runners of $repo: ${e.message}');
      } else {
        recordError('deregister runners of $repo: ${e.message}');
      }
    }
  }

  /// Null when [repo] may get runners. Otherwise the reason; `refused` when the repo itself is
  /// not allowed (public / invisible), false for transient errors. Records refusals.
  Future<({String reason, bool refused})?> _checkVisibility(String repo, {bool force = false}) async {
    final now = _clock();
    final last = _repoCheckedAt[repo];
    if (!force && last != null && now.difference(last) < visibilityRecheckInterval) {
      final r = _refused[repo];
      return r == null ? null : (reason: r, refused: true);
    }
    try {
      final info = await github.getRepo(repo);
      _repoCheckedAt[repo] = now;
      if (info.defaultBranch case final b?) _defaultBranch[repo] = b;
      if (!info.private || (info.visibility != null && info.visibility != 'private')) {
        const reason = 'public repository: self-hosted runners are only allowed on private repos';
        if (!_refused.containsKey(repo)) {
          recordError('REFUSED $repo: $reason (visibility: ${info.visibility ?? 'public'})');
        }
        _refused[repo] = reason;
        return (reason: reason, refused: true);
      }
      _refused.remove(repo);
      return null;
    } on GitHubException catch (e) {
      if (e.statusCode == 404) {
        const reason = 'repository not found or the PAT cannot see it';
        if (_refused[repo] != reason) recordError('REFUSED $repo: $reason');
        _refused[repo] = reason;
        return (reason: reason, refused: true);
      }
      // Unknown (network, 401...): do not start a runner, but do not mark the repo refused.
      return (reason: 'cannot check repository visibility: ${e.message}', refused: false);
    }
  }

  /// Refreshes runner busy/online state and re-checks visibility of repos that have runners.
  Future<void> _pollGitHub(DateTime now) async {
    final repos = {
      for (final s in _slots.values)
        if (s.active) s.spec.repo,
    };
    for (final repo in repos) {
      await _checkVisibility(repo);
      final last = _ghPolledAt[repo];
      if (last != null && now.difference(last) < githubPollInterval) continue;
      _ghPolledAt[repo] = now;
      try {
        final list = await github.listRunners(repo);
        _ghRunners[repo] = {for (final r in list) r.name: r};
      } on GitHubException catch (e) {
        _ghRunners.remove(repo);
        log.warn('runner list of $repo: ${e.message}');
      }
    }
  }
}
