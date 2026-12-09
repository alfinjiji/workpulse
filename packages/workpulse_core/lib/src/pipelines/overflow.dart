import 'dart:convert';

import 'package:meta/meta.dart';

import '../models/pipelines.dart';

// Overflow of a runner host (wp-agent, #59): when no WorkPulse host can take a
// repo's jobs, point the repo's `RUNS_ON` / `RUNS_ON_DEPLOY` variables at a
// GitHub-hosted image while hosted minutes stay above a reserve, and put the
// self-hosted labels back when capacity returns.
//
// Everything here is pure (no I/O): the policy decision, the lease that lets
// one host per repo flip, and the minutes arithmetic.

/// The repo variables workflows read their `runs-on` from (docs/pipelines).
const runsOnVar = 'RUNS_ON';
const runsOnDeployVar = 'RUNS_ON_DEPLOY';

/// The repo variable a host writes before it flips (see [OverflowLease]).
const overflowOwnerVar = 'WP_OVERFLOW_OWNER';

const defaultHostedImage = 'ubuntu-24.04';

/// Release / deploy jobs build on the older image (glibc of the artifacts).
const defaultHostedDeployImage = 'ubuntu-22.04';

/// GitHub Free's included Actions minutes for private repos per month.
const defaultMonthlyMinutes = 2000;

/// The value to write into a `RUNS_ON*` variable for a hosted [image]: the
/// workflows do `fromJSON(vars.RUNS_ON)`, so it is a JSON string.
String hostedRunsOn(String image) => jsonEncode(image);

/// Whether a `RUNS_ON*` value selects self-hosted runners (what overflow may
/// replace). Unset, unparsable and hosted values are not ours to flip.
bool isSelfHostedRunsOn(String? value) {
  if (value == null) return false;
  try {
    final v = jsonDecode(value);
    final labels = v is List ? v : [v];
    return labels.any((l) => l is String && l.toLowerCase() == 'self-hosted');
  } on FormatException {
    return false;
  }
}

/// The per-repo `overflow` block of a runner host's config.json.
@immutable
class OverflowSettings {
  const OverflowSettings({
    this.policy = const OverflowPolicy.never(),
    this.minutesReserve = 500,
    this.image = defaultHostedImage,
    this.deployImage = defaultHostedDeployImage,
  });

  /// `off` ([NeverOverflow]), `no-host-online` ([NoHostOnlineOverflow]) or
  /// `wait` ([OverflowAfterWait]); `always` is accepted too.
  final OverflowPolicy policy;

  /// Never flip (and restore) when this many hosted minutes or fewer are left
  /// this month.
  final int minutesReserve;

  /// Hosted image for `RUNS_ON` (CI) and `RUNS_ON_DEPLOY` (deploy / release).
  final String image;
  final String deployImage;

  bool get enabled => policy is! NeverOverflow;

  /// The value each variable gets while overflowing.
  Map<String, String> get hostedValues => {
    runsOnVar: hostedRunsOn(image),
    runsOnDeployVar: hostedRunsOn(deployImage),
  };

  String get modeName => switch (policy) {
    NeverOverflow() => 'off',
    NoHostOnlineOverflow() => 'no-host-online',
    OverflowAfterWait() => 'wait',
    AlwaysOverflow() => 'always',
  };

  Duration get wait => switch (policy) {
    NoHostOnlineOverflow(:final grace) => grace,
    OverflowAfterWait(:final wait) => wait,
    _ => Duration.zero,
  };

  static const _modes = ['off', 'never', 'no-host-online', 'wait', 'wait-over-n-min', 'always'];
  static final _image = RegExp(r'^[a-z0-9][a-z0-9.-]*$');

  /// Parses `repos[].overflow`. Missing keys default (mode `off`, wait 10
  /// minutes, reserve 500); a wrong one throws a [FormatException] naming it.
  factory OverflowSettings.fromJson(Map<String, Object?> j, {String at = 'overflow'}) {
    const d = OverflowSettings();
    final mode = j['mode'] ?? 'off';
    if (mode is! String || !_modes.contains(mode)) {
      throw FormatException('$at.mode must be "off", "no-host-online" or "wait", got ${jsonEncode(mode)}');
    }
    int count(String key, int def) {
      final v = j[key];
      if (v == null) return def;
      if (v is! int || v < 0) throw FormatException('$at.$key must be an integer >= 0, got ${jsonEncode(v)}');
      return v;
    }

    String image(String key, String def) {
      final v = j[key];
      if (v == null) return def;
      if (v is! String || !_image.hasMatch(v)) {
        throw FormatException('$at.$key must be a GitHub-hosted image label like "ubuntu-24.04"');
      }
      return v;
    }

    final wait = Duration(minutes: count('waitMinutes', 10));
    return OverflowSettings(
      policy: switch (mode) {
        'no-host-online' => OverflowPolicy.noHostOnline(wait),
        'wait' || 'wait-over-n-min' => OverflowPolicy.afterWait(wait),
        'always' => const OverflowPolicy.always(),
        _ => const OverflowPolicy.never(),
      },
      minutesReserve: count('minutesReserve', d.minutesReserve),
      image: image('image', d.image),
      deployImage: image('deployImage', d.deployImage),
    );
  }

  Map<String, Object?> toJson() => {
    'mode': modeName,
    'waitMinutes': wait.inMinutes,
    'minutesReserve': minutesReserve,
    'image': image,
    'deployImage': deployImage,
  };
}

// --- decision ---------------------------------------------------------------

enum OverflowAction {
  /// Keep things as they are.
  none,

  /// Point the variables at the hosted image.
  flip,

  /// Put the self-hosted values back.
  restore,
}

@immutable
class OverflowDecision {
  const OverflowDecision(this.action, this.reason);
  final OverflowAction action;

  /// Why (shown in status.json).
  final String reason;

  @override
  String toString() => '${action.name}: $reason';
}

/// What one host sees of one repo, for [decideOverflow].
@immutable
class OverflowInput {
  const OverflowInput({
    required this.settings,
    required this.now,
    required this.flipped,
    required this.online,
    required this.hasRoom,
    this.offlineSince,
    this.oldestQueuedAt,
    this.otherRunnerOnline = false,
    this.minutesRemaining,
    this.quietSince,
  });

  final OverflowSettings settings;
  final DateTime now;

  /// This host flipped the repo's variables (and still owns the lease).
  final bool flipped;

  /// This host can take the repo's jobs: gate open, Docker reachable, slots
  /// configured, not refused, not every slot failing.
  final bool online;

  /// ... and it has a free slot for them right now.
  final bool hasRoom;

  /// Since when [online] has been false (null while online).
  final DateTime? offlineSince;

  /// When the oldest queued job a WorkPulse runner could take was queued
  /// (null: nothing queued).
  final DateTime? oldestQueuedAt;

  /// A runner of another host is registered and online for the repo.
  final bool otherRunnerOnline;

  /// Hosted minutes left this month; null when unknown.
  final int? minutesRemaining;

  /// Since when the host has been online with room and nothing queued (null
  /// when it isn't).
  final DateTime? quietSince;
}

/// How long capacity must be back with an empty queue before restoring
/// (avoids flapping).
const overflowRestoreAfter = Duration(minutes: 2);

/// The overflow policy as a pure function.
///
/// Not flipped: `off` never flips. `no-host-online` flips once this host has
/// been unable to take the repo's jobs for `waitMinutes` and no other host's
/// runner is online for it. `wait` flips once the oldest queued job a
/// WorkPulse runner could take has waited `waitMinutes`. `always` flips as
/// soon as a job is queued and there is no free slot. Every flip needs more
/// than `minutesReserve` hosted minutes left (unknown counts as not enough).
///
/// Flipped: restores when overflow was turned off, when the minutes dropped to
/// the reserve, or once the host has been online with a free slot and an
/// empty queue for [restoreAfter].
OverflowDecision decideOverflow(OverflowInput i, {Duration restoreAfter = overflowRestoreAfter}) {
  final s = i.settings;
  final left = i.minutesRemaining;
  if (i.flipped) {
    if (!s.enabled) return const OverflowDecision(OverflowAction.restore, 'overflow is off');
    if (left != null && left <= s.minutesReserve) {
      return OverflowDecision(
        OverflowAction.restore,
        '$left hosted minutes left, at or below the reserve of ${s.minutesReserve}',
      );
    }
    final quiet = i.quietSince;
    if (quiet != null && i.now.difference(quiet) >= restoreAfter) {
      return OverflowDecision(
        OverflowAction.restore,
        'capacity is back and the queue has been empty for ${_dur(i.now.difference(quiet))}',
      );
    }
    return OverflowDecision(
      OverflowAction.none,
      !i.online
          ? 'on GitHub-hosted: this host is still offline for the repo'
          : !i.hasRoom
          ? 'on GitHub-hosted: no free slot yet'
          : i.oldestQueuedAt != null
          ? 'on GitHub-hosted: self-hosted jobs still queued'
          : 'on GitHub-hosted: capacity is back, restoring after ${_dur(restoreAfter)} without queued jobs',
    );
  }

  final String trigger;
  switch (s.policy) {
    case NeverOverflow():
      return const OverflowDecision(OverflowAction.none, 'overflow is off');
    case NoHostOnlineOverflow(:final grace):
      if (i.online) return const OverflowDecision(OverflowAction.none, 'this host is online');
      if (i.otherRunnerOnline) {
        return const OverflowDecision(OverflowAction.none, "another host's runner is online");
      }
      final off = i.now.difference(i.offlineSince ?? i.now);
      if (off < grace) {
        return OverflowDecision(
          OverflowAction.none,
          'no host online for ${_dur(off)}; overflow after ${_dur(grace)}',
        );
      }
      trigger = 'no host online for ${_dur(off)}';
    case OverflowAfterWait(:final wait):
      final q = i.oldestQueuedAt;
      if (q == null) return const OverflowDecision(OverflowAction.none, 'no queued jobs');
      final waited = i.now.difference(q);
      if (waited < wait) {
        return OverflowDecision(
          OverflowAction.none,
          'oldest queued job waited ${_dur(waited)}; overflow after ${_dur(wait)}',
        );
      }
      trigger = 'oldest queued job waited ${_dur(waited)}';
    case AlwaysOverflow():
      if (i.oldestQueuedAt == null) return const OverflowDecision(OverflowAction.none, 'no queued jobs');
      if (i.hasRoom) return const OverflowDecision(OverflowAction.none, 'a slot is free');
      trigger = 'a job is queued and no slot is free';
  }
  if (left == null) {
    return OverflowDecision(OverflowAction.none, '$trigger, but hosted minutes are unknown');
  }
  if (left <= s.minutesReserve) {
    return OverflowDecision(
      OverflowAction.none,
      '$trigger, but only $left hosted minutes left (reserve ${s.minutesReserve})',
    );
  }
  return OverflowDecision(OverflowAction.flip, trigger);
}

String _dur(Duration d) {
  if (d.inSeconds < 60) return '${d.inSeconds}s';
  if (d.inMinutes < 120) return '${d.inMinutes}m';
  return '${d.inHours}h${(d.inMinutes % 60).toString().padLeft(2, '0')}m';
}

// --- lease ------------------------------------------------------------------

/// The `WP_OVERFLOW_OWNER` repo variable: which host flips the repo.
///
/// Hosts can't talk to each other, so they coordinate through this variable.
/// Before flipping, a host writes a [claim] with its id and the time, waits a
/// settle period (longer than a tick, so a racing host has written too) and
/// reads it back: only if it still names this host does it flip, writing the
/// previous `RUNS_ON*` values into the lease ([prev]) and the hosted ones
/// ([set]). A fresh claim of a host with a higher id may be overwritten, so of
/// hosts racing for the same repo the lowest id wins. The owner renews [at]
/// while flipped; a lease older than its TTL may be taken over (the owner
/// died), and the new owner restores [prev] later.
@immutable
class OverflowLease {
  const OverflowLease({
    required this.host,
    required this.at,
    this.state = LeaseState.claim,
    this.prev = const {},
    this.set = const {},
  });

  final String host;
  final DateTime at;
  final LeaseState state;

  /// Variable → its self-hosted value before the flip.
  final Map<String, String> prev;

  /// Variable → the hosted value the flip wrote.
  final Map<String, String> set;

  /// A claim not followed by a flip expires quickly; a flipped lease is
  /// renewed by its owner every [leaseRenewEvery].
  static const claimTtl = Duration(minutes: 2);
  static const flippedTtl = Duration(minutes: 30);
  static const leaseRenewEvery = Duration(minutes: 10);

  Duration get ttl => state == LeaseState.flipped ? flippedTtl : claimTtl;

  OverflowLease copyWith({
    String? host,
    DateTime? at,
    LeaseState? state,
    Map<String, String>? prev,
    Map<String, String>? set,
  }) => OverflowLease(
    host: host ?? this.host,
    at: at ?? this.at,
    state: state ?? this.state,
    prev: prev ?? this.prev,
    set: set ?? this.set,
  );

  String encode() => jsonEncode({
    'host': host,
    'at': at.toUtc().toIso8601String(),
    'state': state.name,
    if (prev.isNotEmpty) 'prev': prev,
    if (set.isNotEmpty) 'set': set,
  });

  /// Null when [value] is missing or not a lease (treated as free).
  static OverflowLease? parse(String? value) {
    if (value == null || value.isEmpty) return null;
    try {
      final j = jsonDecode(value);
      if (j is! Map<String, Object?>) return null;
      final host = j['host'];
      final at = DateTime.tryParse(j['at'] is String ? j['at']! as String : '');
      if (host is! String || host.isEmpty || at == null) return null;
      Map<String, String> strings(Object? m) => {
        if (m is Map<String, Object?>)
          for (final e in m.entries)
            if (e.value is String) e.key: e.value! as String,
      };
      return OverflowLease(
        host: host,
        at: at.toUtc(),
        state: j['state'] == 'flipped' ? LeaseState.flipped : LeaseState.claim,
        prev: strings(j['prev']),
        set: strings(j['set']),
      );
    } on FormatException {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is OverflowLease &&
      other.host == host &&
      other.at.isAtSameMomentAs(at) &&
      other.state == state &&
      _mapEq(other.prev, prev) &&
      _mapEq(other.set, set);

  @override
  int get hashCode => Object.hash(host, at.microsecondsSinceEpoch, state, prev.length, set.length);
}

bool _mapEq(Map<String, String> a, Map<String, String> b) =>
    a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

enum LeaseState {
  /// A host wants to flip and waits for the settle period.
  claim,

  /// The variables point at the hosted image.
  flipped,
}

enum LeaseVerdict {
  /// No lease: anyone may claim.
  free,

  /// Ours.
  mine,

  /// Another host's lease that expired: may be taken over.
  stale,

  /// Another host's fresh claim with a higher id: may be overwritten.
  preempt,

  /// Another host's fresh lease: observe only.
  held,
}

/// What host [me] may do with [lease] at [now].
LeaseVerdict leaseVerdict(OverflowLease? lease, String me, DateTime now) {
  if (lease == null) return LeaseVerdict.free;
  if (lease.host == me) return LeaseVerdict.mine;
  if (now.difference(lease.at) > lease.ttl) return LeaseVerdict.stale;
  if (lease.state == LeaseState.claim && me.compareTo(lease.host) < 0) return LeaseVerdict.preempt;
  return LeaseVerdict.held;
}

// --- minutes ----------------------------------------------------------------

/// Hosted minutes left this month (never negative).
int hostedMinutesRemaining({required int monthly, required int used}) => used >= monthly ? 0 : monthly - used;

/// Billed minutes of one hosted job: GitHub rounds every job up to the whole
/// minute.
int jobBilledMinutes(DateTime startedAt, DateTime completedAt) {
  final s = completedAt.difference(startedAt).inSeconds;
  return s <= 0 ? 0 : (s + 59) ~/ 60;
}

/// Actions minutes in a `GET /users/{u}/settings/billing/usage` answer:
/// the `quantity` of every `usageItems[]` entry with product `actions` and
/// unit type `minutes` (every runner OS counted 1:1; our hosted jobs are
/// Linux). Null when the body doesn't look like a usage report.
int? actionsMinutesFromUsage(Object? body) {
  if (body is! Map<String, Object?>) return null;
  final items = body['usageItems'];
  if (items is! List) return null;
  var total = 0.0;
  for (final it in items) {
    if (it is! Map<String, Object?>) continue;
    final product = it['product'];
    final unit = it['unitType'];
    final q = it['quantity'] ?? it['grossQuantity'];
    if (product is! String || product.toLowerCase() != 'actions') continue;
    if (unit is! String || unit.toLowerCase() != 'minutes') continue;
    if (q is num) total += q;
  }
  return total.ceil();
}

/// `2026-12` (UTC): the month GitHub's included minutes reset on.
String billingMonth(DateTime t) {
  final u = t.toUtc();
  return '${u.year}-${u.month.toString().padLeft(2, '0')}';
}
