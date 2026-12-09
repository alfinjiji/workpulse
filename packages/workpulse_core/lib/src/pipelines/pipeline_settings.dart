import 'package:meta/meta.dart';

import '../models/pipelines.dart';
import 'capacity.dart';
import 'host_manage.dart' show reposForHost;
import 'overflow.dart' show defaultMonthlyMinutes;
import 'queue.dart';

// Settings → Pipelines (#60): what WorkPulse lets the user edit for each
// runner host, each project and the shared queue, how it is validated, and
// how it lands in the agent's config.json (see `buildAgentConfig`). Pure.

/// The `Settings` key the shared queue policy is stored under.
const kPipelineQueueSettingsKey = 'pipelines.queue';

/// Field → message, for the editors' `errorText`. Empty when valid.
typedef FieldErrors = Map<String, String>;

/// Most slots a host may be fixed to (a typo can't start hundreds of dind daemons).
const kMaxHostSlots = 64;

/// Most of a project's jobs at once (the agent caps each class at 16 slots per repo).
const kMaxProjectParallel = 16;

/// A host's own part of its config.json: slot sizing, per-job budget, host
/// reserve and gate thresholds (`capacity`), and the slots kept free per
/// priority class (`queue.reserved`). Stored in `runner_hosts.config_json`
/// under `settings`; null on a host never edited, whose config.json keeps
/// what it has.
@immutable
class HostSettings {
  const HostSettings({
    this.capacity = const CapacityConfig(slotsMode: SlotsMode.auto),
    this.reserved = const {stagingDeploy: 1},
  });

  final CapacityConfig capacity;

  /// Priority class → slots kept free for it (and the classes above it).
  final Map<String, int> reserved;

  HostSettings copyWith({CapacityConfig? capacity, Map<String, int>? reserved}) =>
      HostSettings(capacity: capacity ?? this.capacity, reserved: reserved ?? this.reserved);

  Map<String, Object?> toJson() => {'capacity': capacity.toJson(), 'reserved': reserved};

  /// Lenient: anything unreadable takes the default.
  factory HostSettings.fromJson(Map<String, Object?> j) {
    const d = HostSettings();
    CapacityConfig capacity;
    try {
      capacity = j['capacity'] is Map<String, Object?>
          ? CapacityConfig.fromJson(j['capacity']! as Map<String, Object?>)
          : d.capacity;
    } on FormatException {
      capacity = d.capacity;
    }
    final r = j['reserved'];
    return HostSettings(
      capacity: capacity,
      reserved: r is Map
          ? {
              for (final e in r.entries)
                if (e.key is String &&
                    priorityClasses.contains(e.key) &&
                    e.value is int &&
                    (e.value as int) >= 0)
                  e.key as String: e.value as int,
            }
          : d.reserved,
    );
  }

  /// The host's slot count under these settings: Fixed N, or the auto
  /// formula on [cores] / [ramGb]; null when it can't be known (fixed with
  /// no N, or auto on a host never probed).
  int? slotCount({int? cores, double? ramGb}) => switch (capacity.slotsMode) {
    SlotsMode.fixed => capacity.slots,
    SlotsMode.auto when cores != null && cores > 0 && ramGb != null && ramGb > 0 => autoSlots(
      cores: cores,
      ramGb: ramGb,
      config: capacity,
    ),
    SlotsMode.auto => null,
  };

  @override
  bool operator ==(Object other) =>
      other is HostSettings &&
      _mapEq(other.capacity.toJson(), capacity.toJson()) &&
      _mapEq(other.reserved, reserved);

  @override
  int get hashCode => Object.hash(capacity.toJson().toString(), reserved.toString());
}

/// The queue policy every host shares (Settings key [kPipelineQueueSettingsKey]):
/// dispatch mode, class order, per-class limits, the idle timeout, and the
/// hosted-minutes budget overflow spends (`dispatch`, `queue.order`,
/// `queue.limits`, `queue.idleTimeoutSeconds`, `overflow` in config.json).
@immutable
class PipelineQueueSettings {
  const PipelineQueueSettings({
    this.priorityDispatch = false,
    this.order = priorityClasses,
    this.limits = const {},
    this.idleTimeoutSeconds = 120,
    this.monthlyMinutes = defaultMonthlyMinutes,
    this.billingAccount,
  });

  /// `dispatch: priority` (one runner per queued job, by class) instead of `simple`.
  final bool priorityDispatch;

  /// Every one of [priorityClasses], highest priority first.
  final List<String> order;

  /// Class → most runners of it at once per host; missing = no limit.
  final Map<String, int> limits;
  final int idleTimeoutSeconds;

  /// Hosted minutes per month overflow may use.
  final int monthlyMinutes;

  /// Whose billing usage is read; null = each repo's owner.
  final String? billingAccount;

  PipelineQueueSettings copyWith({
    bool? priorityDispatch,
    List<String>? order,
    Map<String, int>? limits,
    int? idleTimeoutSeconds,
    int? monthlyMinutes,
    String? Function()? billingAccount,
  }) => PipelineQueueSettings(
    priorityDispatch: priorityDispatch ?? this.priorityDispatch,
    order: order ?? this.order,
    limits: limits ?? this.limits,
    idleTimeoutSeconds: idleTimeoutSeconds ?? this.idleTimeoutSeconds,
    monthlyMinutes: monthlyMinutes ?? this.monthlyMinutes,
    billingAccount: billingAccount == null ? this.billingAccount : billingAccount(),
  );

  Map<String, Object?> toJson() => {
    'priorityDispatch': priorityDispatch,
    'order': order,
    'limits': limits,
    'idleTimeoutSeconds': idleTimeoutSeconds,
    'monthlyMinutes': monthlyMinutes,
    'billingAccount': ?billingAccount,
  };

  /// Lenient: unknown classes are dropped, missing ones appended in their
  /// default order, unreadable values default.
  factory PipelineQueueSettings.fromJson(Map<String, Object?> j) {
    const d = PipelineQueueSettings();
    final given = <String>{
      for (final c in j['order'] is List ? j['order']! as List : const <Object?>[])
        if (c is String && priorityClasses.contains(c)) c,
    }.toList();
    final l = j['limits'];
    final billing = j['billingAccount'];
    return PipelineQueueSettings(
      priorityDispatch: j['priorityDispatch'] == true,
      order: [...given, ...priorityClasses.where((c) => !given.contains(c))],
      limits: l is Map
          ? {
              for (final e in l.entries)
                if (e.key is String && priorityClasses.contains(e.key) && e.value is int)
                  e.key as String: e.value as int,
            }
          : d.limits,
      idleTimeoutSeconds: j['idleTimeoutSeconds'] is int
          ? j['idleTimeoutSeconds']! as int
          : d.idleTimeoutSeconds,
      monthlyMinutes: j['monthlyMinutes'] is int ? j['monthlyMinutes']! as int : d.monthlyMinutes,
      billingAccount: billing is String && billing.isNotEmpty ? billing : null,
    );
  }

  @override
  bool operator ==(Object other) => other is PipelineQueueSettings && _mapEq(other.toJson(), toJson());

  @override
  int get hashCode => toJson().toString().hashCode;
}

bool _mapEq(Map<String, Object?> a, Map<String, Object?> b) => a.toString() == b.toString();

// --- Validation -----------------------------------------------------------------------

final _githubUser = RegExp(r'^[A-Za-z0-9-]+$');

/// A host's settings as the agent would accept them, plus WorkPulse's own
/// limits. [cores] / [ramGb] (from its status or probe) size Auto slots for
/// the reserved-slots check. Keys: `slots`, `cpuPerJob`, `ramPerJobGb`,
/// `reserveCpu`, `reserveRamGb`, `loadFactor`, `maxMemoryUsedPercent`,
/// `minDiskFreeGb`, `reserved`, `labels`.
FieldErrors validateHostSettings(HostSettings s, {required List<String> labels, int? cores, double? ramGb}) {
  final c = s.capacity;
  final e = <String, String>{};
  if (c.slotsMode == SlotsMode.fixed) {
    final n = c.slots;
    if (n == null || n < 1 || n > kMaxHostSlots) e['slots'] = 'Slots must be 1 to $kMaxHostSlots';
  }
  if (!(c.cpuPerJob > 0)) e['cpuPerJob'] = 'CPU per job must be more than 0';
  if (cores != null && cores > 0 && c.cpuPerJob > cores) {
    e['cpuPerJob'] = 'CPU per job is more than the host has ($cores cores)';
  }
  if (!(c.ramPerJobGb > 0)) e['ramPerJobGb'] = 'RAM per job must be more than 0';
  if (c.reserveCpu < 0) e['reserveCpu'] = "Reserve can't be negative";
  if (c.reserveRamGb < 0) e['reserveRamGb'] = "Reserve can't be negative";
  if (!(c.loadFactor > 0 && c.loadFactor <= 4)) e['loadFactor'] = 'Load factor must be above 0 and at most 4';
  if (!(c.maxMemoryUsedPercent > 0 && c.maxMemoryUsedPercent <= 100)) {
    e['maxMemoryUsedPercent'] = 'RAM threshold must be 1 to 100 %';
  }
  if (c.minDiskFreeGb < 0) e['minDiskFreeGb'] = "Disk threshold can't be negative";
  if (s.reserved.values.any((v) => v < 0)) {
    e['reserved'] = "Reserved slots can't be negative";
  } else {
    final total = s.reserved.values.fold(0, (a, b) => a + b);
    final slots = e.containsKey('slots') ? null : s.slotCount(cores: cores, ramGb: ramGb);
    if (slots != null && total > slots) {
      e['reserved'] = 'Reserved slots ($total) are more than the host has ($slots)';
    }
  }
  if (labels.isEmpty) {
    e['labels'] = 'Pick at least one runner class';
  } else if (labels.any((l) => !runnerClassPattern.hasMatch(l))) {
    e['labels'] = 'Runner classes look like wp-ci (wp- then a-z, 0-9, -)';
  }
  return e;
}

/// Keys: `order`, `limits`, `idleTimeoutSeconds`, `monthlyMinutes`, `billingAccount`.
FieldErrors validateQueueSettings(PipelineQueueSettings q) => {
  if (q.order.length != priorityClasses.length || !priorityClasses.every(q.order.contains))
    'order': 'List every class once',
  if (q.limits.values.any((v) => v < 1)) 'limits': 'A limit must be at least 1 (leave it empty for none)',
  if (q.idleTimeoutSeconds < 10) 'idleTimeoutSeconds': 'At least 10 seconds',
  if (q.monthlyMinutes < 0) 'monthlyMinutes': "Can't be negative",
  if (q.billingAccount case final a? when !_githubUser.hasMatch(a)) 'billingAccount': 'A GitHub user name',
};

/// Keys: `maxParallel`, `pinnedHostIds`, `hostLabels`, `waitMinutes`,
/// `minutesReserve`, `provider`. [hosts] are the runner hosts WorkPulse knows.
FieldErrors validatePipelineProject(PipelineProject p, List<RunnerHost> hosts) {
  final e = <String, String>{};
  if (p.provider != CiProviderKind.githubActions) e['provider'] = 'Only GitHub Actions for now';
  if (p.maxParallel < 1 || p.maxParallel > kMaxProjectParallel) {
    e['maxParallel'] = 'Max parallel must be 1 to $kMaxProjectParallel';
  }
  switch (p.hostMode) {
    case HostMode.pinned:
      final enabled = hosts.where((h) => h.enabled && p.pinnedHostIds.contains(h.id));
      if (enabled.isEmpty) e['pinnedHostIds'] = 'Pin at least one enabled host';
    case HostMode.labels:
      if (p.hostLabels.isEmpty) e['hostLabels'] = 'Pick at least one runner class';
    case HostMode.pool || HostMode.hostedOnly:
      break;
  }
  final wait = switch (p.overflow) {
    OverflowAfterWait(:final wait) => wait,
    NoHostOnlineOverflow(:final grace) => grace,
    _ => null,
  };
  if (wait != null && (wait.isNegative || wait.inMinutes > 24 * 60)) {
    e['waitMinutes'] = 'Wait 0 to 1440 minutes';
  }
  if (p.overflowMinutesReserve case final r? when r < 0) e['minutesReserve'] = "Can't be negative";
  return e;
}

// --- config.json ---------------------------------------------------------------------

/// The config.json keys [host] and [queue] own (the rest is up to
/// `buildAgentConfig`): `capacity` and `queue.reserved` from the host,
/// `dispatch`, `queue.order|limits|idleTimeoutSeconds` and `overflow` from
/// the queue policy. Either null: those keys stay as the host has them.
/// [currentQueue] is the host's present `queue` object (kept where nothing
/// overrides it).
Map<String, Object?> agentConfigOverrides({
  HostSettings? host,
  PipelineQueueSettings? queue,
  Map<String, Object?>? currentQueue,
}) {
  if (host == null && queue == null) return const {};
  final q = <String, Object?>{
    ...?currentQueue,
    if (queue != null) ...{
      'order': queue.order,
      'limits': queue.limits,
      'idleTimeoutSeconds': queue.idleTimeoutSeconds,
    },
    if (host != null) 'reserved': host.reserved,
  };
  return {
    if (host != null) 'capacity': host.capacity.toJson(),
    if (queue != null) 'dispatch': queue.priorityDispatch ? 'priority' : 'simple',
    'queue': q,
    if (queue != null)
      'overflow': {'monthlyMinutes': queue.monthlyMinutes, 'billingAccount': ?queue.billingAccount},
  };
}

/// The hosts [project] may run on ([RunnerHost.id]s), by [reposForHost]'s rules.
Set<String> hostsServing(PipelineProject project, List<RunnerHost> hosts) => {
  for (final h in hosts)
    if (reposForHost(h, [project]).isNotEmpty) h.id,
};
