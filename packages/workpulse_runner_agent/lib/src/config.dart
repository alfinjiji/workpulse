import 'dart:convert';

import 'package:workpulse_core/workpulse_core.dart'
    show CapacityConfig, OverflowSettings, PriorityQueueConfig, defaultMonthlyMinutes;

/// Thrown when config.json is missing, malformed or fails validation.
class ConfigException implements Exception {
  ConfigException(this.message);
  final String message;
  @override
  String toString() => 'config.json: $message';
}

/// config.json schemas this agent understands. 1: fixed slots, no gate, no limits (the #40
/// behaviour). 2: adds the optional `capacity` block (slot sizing, per-job limits, load gate) and
/// the optional `dispatch` / `queue` keys and `repos[].maxParallel` (priority dispatch, #58) and
/// `overflow` / `repos[].overflow` (GitHub-hosted overflow, #59).
const supportedConfigSchemas = {1, 2};

final _classPattern = RegExp(r'^wp-[a-z0-9-]+$');
final _repoPattern = RegExp(r'^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$');
final _idPattern = RegExp(r'^[a-z0-9][a-z0-9-]*$');

/// GitHub limits runner names to 64 characters.
const maxRunnerNameLength = 64;

/// Hard cap per class and repo so a typo cannot start hundreds of privileged dind daemons.
const maxSlotsPerClass = 16;

/// One repo and how many runner slots of each class it gets.
class RepoConfig {
  RepoConfig({
    required this.repo,
    required this.slots,
    this.maxParallel,
    this.overflow = const OverflowSettings(),
  });
  final String repo;
  final Map<String, int> slots;

  /// When to point the repo's `RUNS_ON*` variables at GitHub-hosted runners (#59); off by default.
  final OverflowSettings overflow;

  /// Priority dispatch: most runners of this repo at once; null = no limit.
  final int? maxParallel;

  String get owner => repo.split('/').first;
  String get name => repo.split('/').last;
}

/// A single runner slot: one runner container plus its own dind daemon.
class SlotSpec {
  SlotSpec({required this.repo, required this.cls, required this.n, required this.namePrefix});
  final String repo;
  final String cls;
  final int n;
  final String namePrefix;

  String get repoName => repo.split('/').last;

  /// `<repoName>-<class>-<n>`; used in container, volume and network names.
  String get slotId => '$repoName-$cls-$n';

  /// Name the runner registers with on GitHub.
  String get runnerName => '$namePrefix-$slotId';
  String get runnerContainer => 'runner-$slotId';
  String get dindContainer => 'dind-$slotId';
  String get network => 'wp-net-$slotId';

  /// Labels passed to `config.sh --labels`. GitHub always adds `self-hosted`, `linux` and `x64`
  /// itself, so the effective label set is `self-hosted,linux,x64,workpulse,<class>`.
  String get customLabels => 'workpulse,$cls';
  List<String> get effectiveLabels => ['self-hosted', 'linux', 'x64', 'workpulse', cls];
}

/// How the agent decides which runners exist (`dispatch` in config.json).
enum DispatchMode {
  /// Every configured slot (up to the capacity) keeps a runner registered (#40 / #57).
  simple,

  /// One runner per queued job, highest priority class first, across repos (#58).
  priority,
}

/// Top-level `overflow` block: the hosted-minutes budget shared by the repos.
class OverflowAccount {
  const OverflowAccount({this.monthlyMinutes = defaultMonthlyMinutes, this.billingAccount});

  /// Hosted minutes per month: the plan's included minutes (GitHub Free 2000, Pro 3000) or a
  /// lower budget of your own.
  final int monthlyMinutes;

  /// The user whose billing usage is read; null = each repo's owner.
  final String? billingAccount;

  String accountFor(String repo) => billingAccount ?? repo.split('/').first;
}

/// Parsed `~/.config/workpulse-agent/config.json` (schema 1 or 2).
class AgentConfig {
  AgentConfig({
    required this.configVersion,
    required this.hostId,
    required this.hostName,
    required this.runnerImage,
    required this.namePrefix,
    required this.repos,
    this.capacity,
    this.dispatch = DispatchMode.simple,
    this.queue = const PriorityQueueConfig(),
    this.overflow = const OverflowAccount(),
    this.draining = false,
  });

  final OverflowAccount overflow;

  /// `draining: true` (any schema; set by WorkPulse's Drain / Disable, #51): no new runner
  /// registers, idle ones are deregistered and removed, busy ones finish their job and are not
  /// replaced.
  final bool draining;

  /// Schema 1 is always [DispatchMode.simple].
  final DispatchMode dispatch;

  /// Class order, reservations, limits and idle timeout for [DispatchMode.priority].
  final PriorityQueueConfig queue;

  final int configVersion;
  final String hostId;
  final String hostName;
  final String runnerImage;
  final String namePrefix;
  final List<RepoConfig> repos;

  /// Schema 2 `capacity` block (defaults when the block is missing). Null for schema 1 files,
  /// which keep the #40 behaviour: every configured slot, no load gate, no container limits.
  final CapacityConfig? capacity;

  /// Every slot, in config order (repo, then class, then n from 1).
  List<SlotSpec> get slotSpecs => [
    for (final r in repos)
      for (final e in r.slots.entries)
        for (var n = 1; n <= e.value; n++) SlotSpec(repo: r.repo, cls: e.key, n: n, namePrefix: namePrefix),
  ];

  /// Class -> total configured slots on this host (summed across repos).
  Map<String, int> get slotTotals {
    final out = <String, int>{};
    for (final r in repos) {
      for (final e in r.slots.entries) {
        out[e.key] = (out[e.key] ?? 0) + e.value;
      }
    }
    return out;
  }

  static AgentConfig parse(String source) {
    final Object? raw;
    try {
      raw = jsonDecode(source);
    } on FormatException catch (e) {
      throw ConfigException('not valid JSON (${e.message})');
    }
    if (raw is! Map<String, Object?>) throw ConfigException('top level must be an object');

    final version = raw['version'];
    if (!supportedConfigSchemas.contains(version)) {
      throw ConfigException(
        'unsupported schema "version": ${jsonEncode(version)} '
        '(this agent understands ${supportedConfigSchemas.join(', ')})',
      );
    }
    final configVersion = raw['configVersion'];
    if (configVersion is! int || configVersion < 0) {
      throw ConfigException('"configVersion" must be a non-negative integer');
    }
    final hostId = _string(raw, 'hostId');
    if (!_idPattern.hasMatch(hostId)) {
      throw ConfigException('"hostId" must match ${_idPattern.pattern}');
    }
    final hostName = raw['hostName'] is String ? raw['hostName']! as String : hostId;
    final runnerImage = raw['runnerImage'] is String && (raw['runnerImage']! as String).isNotEmpty
        ? raw['runnerImage']! as String
        : 'workpulse-runner:22.04';
    final namePrefix = raw['namePrefix'] is String ? raw['namePrefix']! as String : 'wp-$hostId';
    if (!_idPattern.hasMatch(namePrefix)) {
      throw ConfigException('"namePrefix" must match ${_idPattern.pattern}');
    }

    final reposRaw = raw['repos'];
    if (reposRaw is! List<Object?>) throw ConfigException('"repos" must be a list');
    final repos = <RepoConfig>[];
    final seenNames = <String, String>{};
    for (final (i, r) in reposRaw.indexed) {
      if (r is! Map<String, Object?>) throw ConfigException('repos[$i] must be an object');
      final repo = r['repo'];
      if (repo is! String || !_repoPattern.hasMatch(repo)) {
        throw ConfigException('repos[$i].repo must be "owner/name", got ${jsonEncode(repo)}');
      }
      final name = repo.split('/').last.toLowerCase();
      if (seenNames.containsKey(name)) {
        throw ConfigException(
          'repos[$i]: "$repo" and "${seenNames[name]}" share the repo name "$name"; slot ids would collide',
        );
      }
      seenNames[name] = repo;
      final slotsRaw = r['slots'];
      if (slotsRaw is! Map<String, Object?>) throw ConfigException('repos[$i].slots must be an object');
      final slots = <String, int>{};
      for (final e in slotsRaw.entries) {
        if (!_classPattern.hasMatch(e.key)) {
          throw ConfigException(
            'repos[$i].slots: class "${e.key}" must match ${_classPattern.pattern} (e.g. "wp-ci")',
          );
        }
        final v = e.value;
        if (v is! int || v < 0 || v > maxSlotsPerClass) {
          throw ConfigException('repos[$i].slots["${e.key}"] must be an integer 0..$maxSlotsPerClass');
        }
        slots[e.key] = v;
      }
      final maxParallel = r['maxParallel'];
      if (maxParallel != null && (maxParallel is! int || maxParallel < 1)) {
        throw ConfigException('repos[$i].maxParallel must be an integer >= 1');
      }
      var overflow = const OverflowSettings();
      final o = r['overflow'];
      if (o != null) {
        if (version != 2) throw ConfigException('repos[$i].overflow needs "version": 2');
        if (o is! Map<String, Object?>) throw ConfigException('repos[$i].overflow must be an object');
        try {
          overflow = OverflowSettings.fromJson(o, at: 'repos[$i].overflow');
        } on FormatException catch (e) {
          throw ConfigException(e.message);
        }
      }
      repos.add(RepoConfig(repo: repo, slots: slots, maxParallel: maxParallel as int?, overflow: overflow));
    }

    CapacityConfig? capacity;
    var dispatch = DispatchMode.simple;
    var queue = const PriorityQueueConfig();
    var overflow = const OverflowAccount();
    if (version == 2) {
      final o = raw['overflow'];
      if (o != null) {
        if (o is! Map<String, Object?>) throw ConfigException('"overflow" must be an object');
        final m = o['monthlyMinutes'] ?? defaultMonthlyMinutes;
        if (m is! int || m < 0) throw ConfigException('overflow.monthlyMinutes must be an integer >= 0');
        final a = o['billingAccount'];
        if (a != null && (a is! String || !RegExp(r'^[A-Za-z0-9-]+$').hasMatch(a))) {
          throw ConfigException('overflow.billingAccount must be a GitHub user name');
        }
        overflow = OverflowAccount(monthlyMinutes: m, billingAccount: a as String?);
      }
      final d = raw['dispatch'];
      if (d != null) {
        dispatch = DispatchMode.values.firstWhere(
          (m) => m.name == d,
          orElse: () =>
              throw ConfigException('"dispatch" must be "simple" or "priority", got ${jsonEncode(d)}'),
        );
      }
      final q = raw['queue'];
      if (q != null && q is! Map<String, Object?>) throw ConfigException('"queue" must be an object');
      try {
        queue = PriorityQueueConfig.fromJson(q as Map<String, Object?>? ?? const {});
      } on FormatException catch (e) {
        throw ConfigException(e.message);
      }
      final c = raw['capacity'];
      if (c != null && c is! Map<String, Object?>) throw ConfigException('"capacity" must be an object');
      try {
        capacity = CapacityConfig.fromJson(c as Map<String, Object?>? ?? const {});
      } on FormatException catch (e) {
        throw ConfigException(e.message);
      }
    }

    final draining = raw['draining'] ?? false;
    if (draining is! bool) throw ConfigException('"draining" must be true or false');

    final config = AgentConfig(
      draining: draining,
      capacity: capacity,
      dispatch: dispatch,
      queue: queue,
      overflow: overflow,
      configVersion: configVersion,
      hostId: hostId,
      hostName: hostName,
      runnerImage: runnerImage,
      namePrefix: namePrefix,
      repos: repos,
    );
    for (final s in config.slotSpecs) {
      if (s.runnerName.length > maxRunnerNameLength) {
        throw ConfigException(
          'runner name "${s.runnerName}" is longer than $maxRunnerNameLength characters; use a shorter namePrefix',
        );
      }
    }
    return config;
  }

  static String _string(Map<String, Object?> m, String key) {
    final v = m[key];
    if (v is! String || v.isEmpty) throw ConfigException('"$key" must be a non-empty string');
    return v;
  }
}
