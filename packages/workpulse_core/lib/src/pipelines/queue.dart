import 'package:meta/meta.dart';

// Priority dispatch of a runner host (wp-agent `dispatch: priority`): which
// queued job across the host's repos gets the next runner.
//
// GitHub Actions can't reorder its own queue, but a job only starts when a
// runner with matching labels exists in its repo. The agent registers ONE
// ephemeral runner per chosen job, so picking the job is picking the order.
// Inside one repo GitHub still chooses which of its queued jobs with those
// labels takes the runner.
//
// Everything here is pure (no I/O) so the app can preview a host's dispatch.

/// Priority classes, highest first (the default order).
const prodDeploy = 'prod-deploy';
const stagingDeploy = 'staging-deploy';
const ciMain = 'ci-main';
const ciPr = 'ci-pr';
const otherClass = 'other';
const priorityClasses = [prodDeploy, stagingDeploy, ciMain, ciPr, otherClass];

/// Runner class labels the agent registers with.
const deployLabel = 'wp-deploy';
const ciLabel = 'wp-ci';

/// Labels every WorkPulse runner has besides its class label (GitHub adds
/// `self-hosted`, `linux`, `x64` itself).
const baseRunnerLabels = ['self-hosted', 'linux', 'x64', 'workpulse'];

final _classLabel = RegExp(r'^wp-[a-z0-9-]+$');
final _prodWord = RegExp(r'(^|[^a-z0-9])(prod|production)([^a-z0-9]|$)', caseSensitive: false);
final _versionTag = RegExp(r'^v?\d+(\.\d+)*([-+.][0-9A-Za-z.-]+)?$');

/// Whether [cls] is a deploy class (registers `wp-deploy` runners).
bool isDeployClass(String cls) => cls == prodDeploy || cls == stagingDeploy;

/// The class label a runner for a job with [jobLabels] registers with: the
/// job's `wp-*` label, or `wp-ci` for a job without one. Null when a
/// WorkPulse runner can't take the job at all (see [canServe]).
String? runnerLabelFor(List<String> jobLabels) {
  final lower = [for (final l in jobLabels) l.toLowerCase()];
  final classes = lower.where(_classLabel.hasMatch).toSet();
  if (classes.length > 1) return null;
  final label = classes.isEmpty ? ciLabel : classes.single;
  return canServe(jobLabels, label) ? label : null;
}

/// Whether a runner with `self-hosted, linux, x64, workpulse, <runnerLabel>`
/// can take a job with [jobLabels]: GitHub needs every job label on the
/// runner (case-insensitive). Jobs without `self-hosted` or `workpulse` are
/// never ours (a hosted image, or another self-hosted pool).
bool canServe(List<String> jobLabels, String runnerLabel) {
  final have = {...baseRunnerLabels, runnerLabel.toLowerCase()};
  final want = {for (final l in jobLabels) l.toLowerCase()};
  if (want.isEmpty || !(want.contains('self-hosted') || want.contains('workpulse'))) return false;
  return have.containsAll(want);
}

/// The priority class of a queued job.
///
/// - `wp-deploy` jobs are deploys. The REST API has no `environment` on a
///   job or `inputs` on a run, so the environment is read from [hints] (the
///   run's `display_title`, i.e. `run-name`, the job name, the workflow name):
///   a word `prod` / `production` makes it [prodDeploy]; everything else,
///   including an unknown environment, is [stagingDeploy].
/// - Otherwise by the run's [event]: a `push` to [defaultBranch] or of a
///   version tag (`v1.2.3`, `1.2`) is [ciMain]; any other push, a
///   `pull_request(_target)` or `merge_group` is [ciPr]; `schedule`,
///   `workflow_dispatch` and everything else is [otherClass].
String classifyJob({
  required List<String> labels,
  required String event,
  String? headBranch,
  String? defaultBranch,
  List<String?> hints = const [],
}) {
  if (labels.any((l) => l.toLowerCase() == deployLabel)) {
    return hints.any((h) => h != null && _prodWord.hasMatch(h)) ? prodDeploy : stagingDeploy;
  }
  switch (event) {
    case 'push':
      final b = headBranch ?? '';
      if ((defaultBranch != null && b == defaultBranch) || _versionTag.hasMatch(b)) return ciMain;
      return ciPr;
    case 'pull_request' || 'pull_request_target' || 'merge_group':
      return ciPr;
    default:
      return otherClass;
  }
}

/// config.json → `queue` (only used with `dispatch: priority`).
@immutable
class PriorityQueueConfig {
  const PriorityQueueConfig({
    this.order = priorityClasses,
    this.reserved = const {stagingDeploy: 1},
    this.limits = const {},
    this.idleTimeout = const Duration(seconds: 120),
  });

  /// Classes highest priority first; always all of [priorityClasses] (ones
  /// the config leaves out keep their default relative order at the end).
  final List<String> order;

  /// Class → slots kept free for it. A reservation can also be used by every
  /// class ranked above it, so the default (one `staging-deploy` slot) is one
  /// slot for any deploy. See [effectiveReserved].
  final Map<String, int> reserved;

  /// Class → most runners of that class at once; missing = no limit.
  final Map<String, int> limits;

  /// A runner that has not started a job for this long is removed.
  final Duration idleTimeout;

  int rank(String cls) {
    final i = order.indexOf(cls);
    return i < 0 ? order.length : i;
  }

  /// [reserved] capped so the host keeps at least one slot that every class
  /// can use: on a host with [slotLimit] slots at most `slotLimit - 1` are
  /// reserved, higher classes keep theirs first.
  Map<String, int> effectiveReserved(int slotLimit) {
    var budget = slotLimit - 1;
    final out = <String, int>{};
    for (final c in order) {
      final want = reserved[c] ?? 0;
      final take = want < budget ? want : (budget < 0 ? 0 : budget);
      if (take > 0) out[c] = take;
      budget -= take;
    }
    return out;
  }

  /// Parses the `queue` object; missing keys default, a wrong one throws a
  /// [FormatException] naming it.
  factory PriorityQueueConfig.fromJson(Map<String, Object?> j) {
    const d = PriorityQueueConfig();
    var order = d.order;
    final orderRaw = j['order'];
    if (orderRaw != null) {
      if (orderRaw is! List || orderRaw.any((c) => c is! String || !priorityClasses.contains(c))) {
        throw FormatException(
          'queue.order must list classes from ${priorityClasses.join(', ')}, got $orderRaw',
        );
      }
      final given = orderRaw.cast<String>().toSet().toList();
      order = [...given, ...priorityClasses.where((c) => !given.contains(c))];
    }
    Map<String, int> counts(String key, Map<String, int> def, {required int min}) {
      final raw = j[key];
      if (raw == null) return def;
      if (raw is! Map) throw FormatException('queue.$key must be an object of class → number');
      final out = <String, int>{};
      for (final e in raw.entries) {
        if (!priorityClasses.contains(e.key)) {
          throw FormatException('queue.$key: unknown class "${e.key}" (use ${priorityClasses.join(', ')})');
        }
        final v = e.value;
        if (v is! int || v < min) throw FormatException('queue.$key["${e.key}"] must be an integer >= $min');
        out[e.key as String] = v;
      }
      return out;
    }

    final idleRaw = j['idleTimeoutSeconds'];
    if (idleRaw != null && (idleRaw is! int || idleRaw < 10)) {
      throw FormatException('queue.idleTimeoutSeconds must be an integer >= 10, got $idleRaw');
    }
    return PriorityQueueConfig(
      order: order,
      reserved: counts('reserved', d.reserved, min: 0),
      limits: counts('limits', d.limits, min: 1),
      idleTimeout: idleRaw == null ? d.idleTimeout : Duration(seconds: idleRaw as int),
    );
  }

  Map<String, Object?> toJson() => {
    'order': order,
    'reserved': reserved,
    'limits': limits,
    'idleTimeoutSeconds': idleTimeout.inSeconds,
  };
}

/// A queued job a host could run.
@immutable
class DispatchJob {
  const DispatchJob({
    required this.repo,
    required this.runId,
    required this.jobId,
    required this.name,
    required this.priorityClass,
    required this.runnerLabel,
    required this.createdAt,
  });
  final String repo;
  final int runId;
  final int jobId;
  final String name;
  final String priorityClass;

  /// The class label its runner registers with (`wp-deploy`, `wp-ci`).
  final String runnerLabel;

  /// When it was queued (the job's `created_at`).
  final DateTime createdAt;

  @override
  String toString() => '$repo#$jobId($priorityClass)';
}

/// A runner (+ dind) the host has right now.
@immutable
class DispatchRunner {
  const DispatchRunner({
    required this.repo,
    required this.runnerLabel,
    this.priorityClass,
    this.busy = false,
  });
  final String repo;
  final String runnerLabel;

  /// The class it was registered for; null for runners from simple dispatch.
  final String? priorityClass;

  /// Running a job. A runner that isn't (starting or idle) will take the next
  /// queued job of its repo and label.
  final bool busy;
}

/// What the host may run for one repo.
@immutable
class DispatchRepo {
  const DispatchRepo({required this.repo, required this.labelSlots, this.maxParallel});
  final String repo;

  /// Runner label → most runners of it for this repo (config `slots`); a
  /// label that is missing or 0 isn't served for this repo.
  final Map<String, int> labelSlots;

  /// Most runners of this repo at once; null = no limit.
  final int? maxParallel;
}

/// Register one ephemeral runner for [job]'s repo and label.
@immutable
class Registration {
  const Registration(this.job);
  final DispatchJob job;
  String get repo => job.repo;
  String get priorityClass => job.priorityClass;
  String get runnerLabel => job.runnerLabel;

  @override
  String toString() => 'Registration($job)';
}

/// A queued job and what is happening to it.
@immutable
class PlannedJob {
  const PlannedJob(this.job, {required this.dispatched, this.reason});
  final DispatchJob job;

  /// A runner of its repo and label exists or is being registered for it.
  final bool dispatched;

  /// Why it waits (null when [dispatched]).
  final String? reason;
}

/// Slots of one class (`status.json` → `classSlots[]`).
@immutable
class ClassSlots {
  const ClassSlots({
    required this.priorityClass,
    required this.used,
    required this.free,
    required this.reserved,
    required this.queued,
    this.limit,
  });
  final String priorityClass;

  /// Runners registered for it.
  final int used;

  /// Runners it could still get right now (host capacity minus reservations
  /// of higher classes, capped by its limit).
  final int free;

  /// Slots kept for it (after [PriorityQueueConfig.effectiveReserved]).
  final int reserved;

  /// Its jobs waiting on GitHub (dispatched or not).
  final int queued;
  final int? limit;

  /// Tolerant: missing numbers are 0 / null.
  factory ClassSlots.fromJson(Map<String, Object?> j) {
    int n(String k) => j[k] is num ? (j[k]! as num).toInt() : 0;
    return ClassSlots(
      priorityClass: j['class'] is String ? j['class']! as String : '',
      used: n('used'),
      free: n('free'),
      reserved: n('reserved'),
      queued: n('queued'),
      limit: j['limit'] is num ? (j['limit']! as num).toInt() : null,
    );
  }

  Map<String, Object?> toJson() => {
    'class': priorityClass,
    'used': used,
    'free': free,
    'reserved': reserved,
    'limit': limit,
    'queued': queued,
  };

  @override
  bool operator ==(Object other) =>
      other is ClassSlots &&
      other.priorityClass == priorityClass &&
      other.used == used &&
      other.free == free &&
      other.reserved == reserved &&
      other.queued == queued &&
      other.limit == limit;

  @override
  int get hashCode => Object.hash(priorityClass, used, free, reserved, queued, limit);

  @override
  String toString() => 'ClassSlots($priorityClass used $used free $free reserved $reserved queued $queued)';
}

/// The result of [planDispatch].
@immutable
class DispatchPlan {
  const DispatchPlan({required this.registrations, required this.jobs, required this.classSlots});

  /// Runners to register now, in priority order.
  final List<Registration> registrations;

  /// Every queued job in dispatch order.
  final List<PlannedJob> jobs;

  /// One entry per class in priority order, counting [registrations] as used.
  final List<ClassSlots> classSlots;
}

/// Which queued jobs get a runner now.
///
/// 1. Jobs are ordered by class ([PriorityQueueConfig.order]), then
///    round-robin across repos (every repo's oldest job of the class, then
///    every repo's second oldest …), then oldest first.
/// 2. Every runner that isn't busy will take the next queued job of its repo
///    and label, so it covers one such job (no second registration for it).
/// 3. Each other job gets a runner while the host has a free slot (total
///    [slotLimit] minus [runners]; none while the gate is closed), unless
///    that would eat into a reservation of a higher class, exceed its repo's
///    `maxParallel` or label slots, or its class limit. A job that is blocked
///    doesn't stop lower ones that aren't.
DispatchPlan planDispatch({
  required int slotLimit,
  required List<DispatchRunner> runners,
  required List<DispatchJob> queued,
  required List<DispatchRepo> repos,
  PriorityQueueConfig config = const PriorityQueueConfig(),
  bool gateOpen = true,
}) {
  final repoOf = {for (final r in repos) r.repo: r};
  final reserved = config.effectiveReserved(slotLimit);
  final byClass = <String, int>{};
  final byRepo = <String, int>{};
  final byRepoLabel = <String, int>{};
  final idleByRepoLabel = <String, int>{};
  String key(String repo, String label) => '$repo\u0000$label';
  void inc(Map<String, int> m, String k) => m[k] = (m[k] ?? 0) + 1;
  for (final r in runners) {
    if (r.priorityClass case final c?) inc(byClass, c);
    inc(byRepo, r.repo);
    inc(byRepoLabel, key(r.repo, r.runnerLabel));
    if (!r.busy) inc(idleByRepoLabel, key(r.repo, r.runnerLabel));
  }
  var free = gateOpen ? slotLimit - runners.length : 0;
  if (free < 0) free = 0;

  final ordered = _order(queued, config);
  int unmetAbove(String cls) {
    var sum = 0;
    final rank = config.rank(cls);
    for (final e in reserved.entries) {
      if (config.rank(e.key) >= rank) continue;
      final unmet = e.value - (byClass[e.key] ?? 0);
      if (unmet > 0) sum += unmet;
    }
    return sum;
  }

  final registrations = <Registration>[];
  final planned = <PlannedJob>[];
  for (final job in ordered) {
    final k = key(job.repo, job.runnerLabel);
    final idle = idleByRepoLabel[k] ?? 0;
    if (idle > 0) {
      idleByRepoLabel[k] = idle - 1;
      planned.add(PlannedJob(job, dispatched: true));
      continue;
    }
    String? reason;
    final repo = repoOf[job.repo];
    final labelMax = repo?.labelSlots[job.runnerLabel] ?? 0;
    final classLimit = config.limits[job.priorityClass];
    if (repo == null) {
      reason = 'repo not configured on this host';
    } else if (labelMax <= 0) {
      reason = 'repo has no ${job.runnerLabel} slots';
    } else if (!gateOpen) {
      reason = 'gate closed';
    } else if (free <= 0) {
      reason = 'no free slot';
    } else if ((byRepoLabel[k] ?? 0) >= labelMax) {
      reason = '${job.runnerLabel} slots of the repo in use ($labelMax)';
    } else if (repo.maxParallel != null && (byRepo[job.repo] ?? 0) >= repo.maxParallel!) {
      reason = 'repo maxParallel ${repo.maxParallel} reached';
    } else if (classLimit != null && (byClass[job.priorityClass] ?? 0) >= classLimit) {
      reason = '${job.priorityClass} limit $classLimit reached';
    } else if (free - 1 < unmetAbove(job.priorityClass)) {
      reason = 'last free slot(s) reserved for higher classes';
    }
    if (reason != null) {
      planned.add(PlannedJob(job, dispatched: false, reason: reason));
      continue;
    }
    registrations.add(Registration(job));
    planned.add(PlannedJob(job, dispatched: true));
    free--;
    inc(byClass, job.priorityClass);
    inc(byRepo, job.repo);
    inc(byRepoLabel, k);
  }

  final classSlots = <ClassSlots>[
    for (final c in config.order)
      () {
        final used = byClass[c] ?? 0;
        var f = free - unmetAbove(c);
        final limit = config.limits[c];
        if (limit != null && limit - used < f) f = limit - used;
        return ClassSlots(
          priorityClass: c,
          used: used,
          free: f < 0 ? 0 : f,
          reserved: reserved[c] ?? 0,
          limit: limit,
          queued: queued.where((j) => j.priorityClass == c).length,
        );
      }(),
  ];
  return DispatchPlan(registrations: registrations, jobs: planned, classSlots: classSlots);
}

/// [queued] in dispatch order (see [planDispatch]).
List<DispatchJob> _order(List<DispatchJob> queued, PriorityQueueConfig config) {
  int byAge(DispatchJob a, DispatchJob b) {
    final t = a.createdAt.compareTo(b.createdAt);
    if (t != 0) return t;
    final r = a.repo.compareTo(b.repo);
    return r != 0 ? r : a.jobId.compareTo(b.jobId);
  }

  final oldestFirst = [...queued]..sort(byAge);
  final turn = <DispatchJob, int>{};
  final seen = <String, int>{};
  for (final j in oldestFirst) {
    final k = '${j.priorityClass}\u0000${j.repo}';
    turn[j] = seen[k] = (seen[k] ?? 0) + 1;
  }
  return oldestFirst..sort((a, b) {
    final c = config.rank(a.priorityClass).compareTo(config.rank(b.priorityClass));
    if (c != 0) return c;
    final t = turn[a]!.compareTo(turn[b]!);
    return t != 0 ? t : byAge(a, b);
  });
}

/// Keys of runners that haven't been busy for [timeout] by [now] (given the
/// time each became idle, null = busy): to deregister and remove.
List<K> expiredIdle<K>(Map<K, DateTime?> idleSince, DateTime now, Duration timeout) => [
  for (final e in idleSince.entries)
    if (e.value case final since? when now.difference(since) >= timeout) e.key,
];

/// A host-specific offset inside [period] (stable per [hostId]), so several
/// hosts serving the same repos don't poll and register at the same moment.
Duration dispatchOffset(String hostId, Duration period) {
  var h = 0x811c9dc5;
  for (final c in hostId.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xffffffff;
  }
  final ms = period.inMilliseconds;
  return ms <= 0 ? Duration.zero : Duration(milliseconds: h % ms);
}
