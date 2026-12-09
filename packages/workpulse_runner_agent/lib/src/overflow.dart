import 'dart:convert';
import 'dart:io';

import 'package:workpulse_core/workpulse_core.dart'
    show
        LeaseState,
        LeaseVerdict,
        NoHostOnlineOverflow,
        OverflowAction,
        OverflowDecision,
        OverflowInput,
        OverflowLease,
        OverflowSettings,
        billingMonth,
        decideOverflow,
        hostedMinutesRemaining,
        isSelfHostedRunsOn,
        leaseVerdict,
        overflowOwnerVar,
        overflowRestoreAfter,
        runsOnDeployVar,
        runsOnVar;

import 'config.dart';
import 'github_api.dart';
import 'log.dart';
import 'queue_poller.dart' show FinishedHostedJob;
import 'status.dart' show isoUtc;

/// The agent's own state that must survive restarts (overflow minutes counter, flips).
abstract interface class StateStore {
  Future<Map<String, Object?>?> read();
  Future<void> write(Map<String, Object?> state);
}

/// `state.json` next to status.json, written atomically.
class FileStateStore implements StateStore {
  FileStateStore(this.path);
  final String path;

  @override
  Future<Map<String, Object?>?> read() async {
    final f = File(path);
    if (!f.existsSync()) return null;
    try {
      final j = jsonDecode(await f.readAsString());
      return j is Map<String, Object?> ? j : null;
    } on FormatException {
      return null;
    }
  }

  @override
  Future<void> write(Map<String, Object?> state) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    final tmp = File('$path.tmp');
    await tmp.writeAsString('${const JsonEncoder.withIndent('  ').convert(state)}\n', flush: true);
    await tmp.rename(path);
  }
}

class MemoryStateStore implements StateStore {
  Map<String, Object?>? state;
  @override
  Future<Map<String, Object?>?> read() async =>
      state == null ? null : jsonDecode(jsonEncode(state)) as Map<String, Object?>;
  @override
  Future<void> write(Map<String, Object?> s) async =>
      state = jsonDecode(jsonEncode(s)) as Map<String, Object?>;
}

/// What the supervisor knows about one repo this tick.
class OverflowRepoView {
  const OverflowRepoView({
    required this.allowed,
    required this.online,
    required this.hasRoom,
    this.oldestQueuedAt,
    this.hostedActive = false,
  });

  /// Configured and private (public / invisible repos never overflow).
  final bool allowed;

  /// This host can take the repo's jobs (gate open, Docker up, slots, not every slot failing).
  final bool online;

  /// ... with a free slot right now.
  final bool hasRoom;

  /// Oldest queued job a WorkPulse runner could take.
  final DateTime? oldestQueuedAt;

  /// A GitHub-hosted job of the repo is queued or running.
  final bool hostedActive;
}

enum OverflowPhase {
  /// The variables are as configured (self-hosted); this host doesn't overflow the repo.
  selfHosted('self-hosted'),

  /// This host wrote a claim to `WP_OVERFLOW_OWNER` and waits for the settle period.
  claiming('claiming'),

  /// This host flipped the variables to the hosted image and owns the lease.
  hosted('hosted'),

  /// Another host holds the lease.
  observing('observing');

  const OverflowPhase(this.label);
  final String label;
}

class _Repo {
  _Repo(this.since);
  OverflowPhase phase = OverflowPhase.selfHosted;
  DateTime since;
  bool checked = false;

  /// Ours: the claim while [OverflowPhase.claiming], the flipped lease while hosted.
  OverflowLease? lease;
  DateTime? claimAt;

  /// The claim takes over another host's expired flipped lease.
  bool adopting = false;
  String? owner;

  /// No variable reads before this (observing, nothing to flip, after an error).
  DateTime? nextCheck;
  DateTime? offlineSince;
  DateTime? quietSince;
  String reason = '';

  void set(OverflowPhase p, DateTime now) {
    if (p != phase) since = now;
    phase = p;
  }
}

class _Usage {
  _Usage(this.month, this.at, {this.used, this.error});
  final String month;
  final DateTime at;
  final int? used;
  final String? error;
}

/// Overflow to GitHub-hosted runners (#59): per repo, decides with core's [decideOverflow] and
/// flips / restores the repo's `RUNS_ON` / `RUNS_ON_DEPLOY` variables, coordinating with other
/// hosts through the `WP_OVERFLOW_OWNER` lease variable. Variables are only touched when a
/// decision changes (plus a lease renewal every 10 minutes while flipped and a lease read every 5
/// minutes while another host owns it); billing usage is read at most every [billingInterval].
class OverflowController {
  OverflowController({
    required this.github,
    required this.log,
    required this.onError,
    StateStore? store,
    DateTime Function()? clock,
    this.settle = const Duration(seconds: 20),
    this.billingInterval = const Duration(minutes: 15),
    this.observeInterval = const Duration(minutes: 5),
    this.errorBackoff = const Duration(minutes: 5),
    this.notOnboardedRecheck = const Duration(minutes: 15),
    this.restoreAfter = overflowRestoreAfter,
  }) : store = store ?? MemoryStateStore(),
       _clock = clock ?? DateTime.now;

  final GitHubApi github;
  final Log log;
  final StateStore store;
  final void Function(String message) onError;
  final DateTime Function() _clock;
  final Duration settle;
  final Duration billingInterval;
  final Duration observeInterval;
  final Duration errorBackoff;
  final Duration notOnboardedRecheck;
  final Duration restoreAfter;

  static const maxFlips = 50;
  static const _variables = [runsOnVar, runsOnDeployVar];

  final Map<String, _Repo> _repos = {};
  final Map<String, _Usage> _usage = {};
  final List<Map<String, Object?>> _flips = [];
  String _month = '';
  int _counted = 0;
  final Set<int> _countedJobs = {};
  bool _dirty = false;
  AgentConfig? _config;

  /// Restores the minutes counter, the flip history and the repos this host had flipped.
  Future<void> load() async {
    final s = await store.read();
    if (s == null) return;
    _month = s['month'] as String? ?? '';
    _counted = (s['countedMinutes'] as num?)?.toInt() ?? 0;
    _countedJobs.addAll([
      for (final id in s['countedJobIds'] as List<Object?>? ?? const []) ?(id as num?)?.toInt(),
    ]);
    _flips.addAll([for (final f in s['flips'] as List<Object?>? ?? const []) ?(f as Map<String, Object?>?)]);
    final now = _clock();
    for (final e in (s['hosted'] as Map<String, Object?>? ?? const {}).entries) {
      final lease = OverflowLease.parse(e.value as String?);
      if (lease == null) continue;
      _repos[e.key] = _Repo(lease.at)
        ..phase = OverflowPhase.hosted
        ..lease = lease;
    }
    if (_repos.isNotEmpty) {
      log.info('overflow: ${_repos.length} repo(s) were on GitHub-hosted before the restart');
    }
    _rollMonth(now);
  }

  Future<void> tick({
    required AgentConfig config,
    required Map<String, OverflowRepoView> views,
    required Future<bool> Function(String repo) otherRunnerOnline,
    List<FinishedHostedJob> finished = const [],
  }) async {
    _config = config;
    final now = _clock();
    _rollMonth(now);
    for (final j in finished) {
      if (_countedJobs.add(j.jobId)) {
        _counted += j.minutes;
        _dirty = true;
      }
    }
    final settings = {for (final r in config.repos) r.repo: r.overflow};
    final repos = <String>{
      for (final r in config.repos)
        if (r.overflow.enabled) r.repo,
      for (final e in _repos.entries)
        if (e.value.phase == OverflowPhase.hosted || e.value.phase == OverflowPhase.claiming) e.key,
    };
    _repos.removeWhere((r, _) => !repos.contains(r));
    if (repos.isNotEmpty) await _refreshBilling({for (final r in repos) config.overflow.accountFor(r)}, now);
    for (final repo in repos) {
      final st = _repos.putIfAbsent(repo, () => _Repo(now));
      final view = views[repo] ?? const OverflowRepoView(allowed: false, online: false, hasRoom: false);
      try {
        await _tickRepo(repo, st, settings[repo] ?? const OverflowSettings(), view, otherRunnerOnline, now);
      } on GitHubException catch (e) {
        st.nextCheck = now.add(errorBackoff);
        st.reason = 'GitHub: ${e.message} (retry in ${errorBackoff.inMinutes}m)';
        onError('overflow $repo: ${e.message}');
      }
    }
    if (_dirty) await _save();
  }

  Future<void> _tickRepo(
    String repo,
    _Repo st,
    OverflowSettings configured,
    OverflowRepoView view,
    Future<bool> Function(String repo) otherRunnerOnline,
    DateTime now,
  ) async {
    st.offlineSince = view.online ? null : (st.offlineSince ?? now);
    final quiet = view.online && view.hasRoom && view.oldestQueuedAt == null;
    st.quietSince = quiet ? (st.quietSince ?? now) : null;
    // After an error (or with nothing to flip) no variable calls until nextCheck; observing
    // uses nextCheck as its own schedule below.
    if (!_due(st, now) && st.phase != OverflowPhase.observing) return;
    if (!st.checked) await _startupCheck(repo, st, now);

    // Never overflow a repo that isn't allowed (public / not visible): restore if it was flipped.
    final settings = view.allowed ? configured : const OverflowSettings();
    final flipped = st.phase == OverflowPhase.hosted;
    var other = false;
    if (!flipped && !view.online && settings.policy is NoHostOnlineOverflow) {
      other = await otherRunnerOnline(repo);
    }
    final d = decideOverflow(
      OverflowInput(
        settings: settings,
        now: now,
        flipped: flipped,
        online: view.online,
        hasRoom: view.hasRoom,
        offlineSince: st.offlineSince,
        oldestQueuedAt: view.oldestQueuedAt,
        otherRunnerOnline: other,
        minutesRemaining: _remaining(repo),
        quietSince: st.quietSince,
      ),
      restoreAfter: restoreAfter,
    );
    st.reason = view.allowed ? d.reason : 'repository not allowed (public or not visible): never overflows';

    switch (st.phase) {
      case OverflowPhase.hosted:
        if (d.action == OverflowAction.restore) {
          await _restore(repo, st, d.reason, now);
        } else {
          await _renew(repo, st, now);
        }
      case OverflowPhase.claiming:
        if (d.action != OverflowAction.flip && !st.adopting) {
          await _release(repo, st, now);
        } else if (now.difference(st.claimAt!) < settle) {
          st.reason =
              'claimed $overflowOwnerVar; flipping after ${settle.inSeconds}s unless a lower host id claims';
        } else {
          await _complete(repo, st, settings, d, now);
        }
      case OverflowPhase.observing:
        st.reason = 'host ${st.owner} overflows this repo';
        if (_due(st, now)) {
          final lease = OverflowLease.parse(await github.getVariable(repo, overflowOwnerVar));
          switch (leaseVerdict(lease, _me, now)) {
            case LeaseVerdict.held || LeaseVerdict.preempt:
              st.owner = lease!.host;
              st.nextCheck = now.add(observeInterval);
            case LeaseVerdict.stale || LeaseVerdict.free || LeaseVerdict.mine:
              st.set(OverflowPhase.selfHosted, now);
              st.owner = null;
              st.nextCheck = null;
              st.reason = lease == null ? 'host lease released' : 'lease of ${lease.host} expired';
          }
        }
      case OverflowPhase.selfHosted:
        if (!_due(st, now) || !view.allowed) return;
        if (d.action == OverflowAction.flip) {
          await _claim(repo, st, now, why: d.reason);
        } else if (view.hostedActive) {
          // Hosted jobs while we didn't flip: maybe another host did, and maybe it died.
          final lease = OverflowLease.parse(await github.getVariable(repo, overflowOwnerVar));
          final v = leaseVerdict(lease, _me, now);
          if (v == LeaseVerdict.stale && lease!.state == LeaseState.flipped) {
            await _claim(repo, st, now, why: 'lease of ${lease.host} expired while flipped', seen: lease);
          } else if (v == LeaseVerdict.held) {
            st
              ..set(OverflowPhase.observing, now)
              ..owner = lease!.host
              ..nextCheck = now.add(observeInterval);
          } else {
            st.nextCheck = now.add(notOnboardedRecheck); // hosted jobs of other workflows
          }
        }
    }
  }

  String get _me => _config!.hostId;

  bool _due(_Repo st, DateTime now) => st.nextCheck == null || !now.isBefore(st.nextCheck!);

  /// One lease read per repo after start: picks up a flip this host owns (or lost while down).
  Future<void> _startupCheck(String repo, _Repo st, DateTime now) async {
    final lease = OverflowLease.parse(await github.getVariable(repo, overflowOwnerVar));
    st.checked = true;
    final v = leaseVerdict(lease, _me, now);
    if (st.phase == OverflowPhase.hosted) {
      final mine = st.lease!;
      if (v == LeaseVerdict.mine && lease!.state == LeaseState.flipped) {
        st.lease = lease;
      } else if (lease == null && await github.getVariable(repo, runsOnVar) == mine.set[runsOnVar]) {
        await github.putVariable(repo, overflowOwnerVar, mine.encode()); // the lease went missing
      } else {
        log.warn(
          'overflow: $repo is no longer flipped by this host (${lease?.host ?? 'restored meanwhile'})',
        );
        st
          ..set(lease == null ? OverflowPhase.selfHosted : OverflowPhase.observing, now)
          ..lease = null
          ..owner = lease?.host;
        _dirty = true;
      }
      return;
    }
    if (v == LeaseVerdict.mine) {
      if (lease!.state == LeaseState.flipped) {
        st
          ..set(OverflowPhase.hosted, now)
          ..lease = lease;
        _dirty = true;
        log.info('overflow: $repo is on GitHub-hosted (flipped by this host earlier)');
      } else {
        await github.deleteVariable(repo, overflowOwnerVar); // our claim from before a restart
      }
    } else if (v == LeaseVerdict.held) {
      st
        ..set(OverflowPhase.observing, now)
        ..owner = lease!.host
        ..nextCheck = now.add(observeInterval);
    }
  }

  Future<void> _claim(String repo, _Repo st, DateTime now, {required String why, OverflowLease? seen}) async {
    final lease = seen ?? OverflowLease.parse(await github.getVariable(repo, overflowOwnerVar));
    final v = leaseVerdict(lease, _me, now);
    if (v == LeaseVerdict.held) {
      st
        ..set(OverflowPhase.observing, now)
        ..owner = lease!.host
        ..nextCheck = now.add(observeInterval);
      st.reason = 'host ${lease.host} overflows this repo';
      return;
    }
    final adopt = v == LeaseVerdict.stale && lease!.state == LeaseState.flipped;
    final claim = OverflowLease(
      host: _me,
      at: now,
      prev: adopt ? lease.prev : const {},
      set: adopt ? lease.set : const {},
    );
    await github.putVariable(repo, overflowOwnerVar, claim.encode());
    st
      ..set(OverflowPhase.claiming, now)
      ..lease = claim
      ..claimAt = now
      ..adopting = adopt;
    st.reason = 'claimed $overflowOwnerVar ($why)';
    log.info('overflow: claimed $repo ($why${adopt ? '; taking over from ${lease.host}' : ''})');
  }

  Future<void> _release(String repo, _Repo st, DateTime now) async {
    final cur = OverflowLease.parse(await github.getVariable(repo, overflowOwnerVar));
    if (cur != null && cur.host == _me) await github.deleteVariable(repo, overflowOwnerVar);
    st
      ..set(OverflowPhase.selfHosted, now)
      ..lease = null
      ..adopting = false;
    log.info('overflow: released the claim on $repo (${st.reason})');
  }

  Future<void> _complete(
    String repo,
    _Repo st,
    OverflowSettings settings,
    OverflowDecision d,
    DateTime now,
  ) async {
    final cur = OverflowLease.parse(await github.getVariable(repo, overflowOwnerVar));
    if (cur == null || cur.host != _me || !cur.at.isAtSameMomentAs(st.lease!.at)) {
      st
        ..set(cur == null ? OverflowPhase.selfHosted : OverflowPhase.observing, now)
        ..lease = null
        ..adopting = false
        ..owner = cur?.host
        ..nextCheck = now.add(observeInterval);
      st.reason = cur == null ? 'claim disappeared' : 'host ${cur.host} claimed first';
      log.info('overflow: $repo: ${st.reason}; not flipping');
      return;
    }
    final claim = st.lease!;
    if (st.adopting) {
      final runsOn = await github.getVariable(repo, runsOnVar);
      if (claim.set.isEmpty || runsOn != claim.set[runsOnVar]) {
        await github.deleteVariable(repo, overflowOwnerVar);
        st
          ..set(OverflowPhase.selfHosted, now)
          ..lease = null
          ..adopting = false;
        st.reason = 'the variables were restored meanwhile';
        return;
      }
      final lease = claim.copyWith(state: LeaseState.flipped, at: now);
      await github.putVariable(repo, overflowOwnerVar, lease.encode());
      st
        ..set(OverflowPhase.hosted, now)
        ..lease = lease
        ..adopting = false;
      _record(now, repo, 'adopt', 'took over the flip of a host whose lease expired', const {});
      log.warn('overflow: $repo: took over the GitHub-hosted flip (previous owner gone)');
      return;
    }
    final prev = <String, String>{};
    for (final name in _variables) {
      final v = await github.getVariable(repo, name);
      if (isSelfHostedRunsOn(v)) prev[name] = v!;
    }
    if (prev.isEmpty) {
      await github.deleteVariable(repo, overflowOwnerVar);
      st
        ..set(OverflowPhase.selfHosted, now)
        ..lease = null
        ..nextCheck = now.add(notOnboardedRecheck);
      st.reason =
          '$runsOnVar is not set to self-hosted labels: the repo already runs on GitHub-hosted (or is not onboarded); '
          'nothing to flip';
      log.warn('overflow: $repo: ${st.reason}');
      return;
    }
    final hosted = settings.hostedValues;
    final lease = OverflowLease(
      host: _me,
      at: now,
      state: LeaseState.flipped,
      prev: prev,
      set: {for (final n in prev.keys) n: hosted[n]!},
    );
    // The previous values are stored (lease variable + state.json) before anything is flipped.
    await github.putVariable(repo, overflowOwnerVar, lease.encode());
    st
      ..set(OverflowPhase.hosted, now)
      ..lease = lease;
    _dirty = true;
    await _save();
    for (final e in lease.set.entries) {
      await github.putVariable(repo, e.key, e.value);
    }
    _record(now, repo, 'flip', d.reason, {
      for (final n in lease.set.keys) n: {'from': prev[n], 'to': lease.set[n]},
    });
    log.warn('overflow: $repo -> GitHub-hosted (${d.reason}): ${lease.set}');
  }

  Future<void> _restore(String repo, _Repo st, String why, DateTime now) async {
    final lease = st.lease!;
    final changes = <String, Object?>{};
    for (final e in lease.set.entries) {
      final cur = await github.getVariable(repo, e.key);
      final prev = lease.prev[e.key];
      if (cur == e.value && prev != null) {
        await github.putVariable(repo, e.key, prev);
        changes[e.key] = {'from': cur, 'to': prev};
      } else {
        log.warn('overflow: $repo: ${e.key} was changed by someone else meanwhile; left as is');
        changes[e.key] = {'from': cur, 'to': cur, 'note': 'changed by someone else; left as is'};
      }
    }
    final owner = OverflowLease.parse(await github.getVariable(repo, overflowOwnerVar));
    if (owner == null || owner.host == _me) await github.deleteVariable(repo, overflowOwnerVar);
    st
      ..set(OverflowPhase.selfHosted, now)
      ..lease = null;
    st.reason = 'restored: $why';
    _dirty = true;
    _record(now, repo, 'restore', why, changes);
    log.info('overflow: $repo -> self-hosted again ($why)');
  }

  Future<void> _renew(String repo, _Repo st, DateTime now) async {
    final lease = st.lease!;
    if (now.difference(lease.at) < OverflowLease.leaseRenewEvery) return;
    final cur = OverflowLease.parse(await github.getVariable(repo, overflowOwnerVar));
    if (cur != null && cur.host != _me) {
      log.warn('overflow: $repo: host ${cur.host} took over the lease');
      st
        ..set(OverflowPhase.observing, now)
        ..lease = null
        ..owner = cur.host
        ..nextCheck = now.add(observeInterval);
      _dirty = true;
      return;
    }
    final next = lease.copyWith(at: now);
    await github.putVariable(repo, overflowOwnerVar, next.encode());
    st.lease = next;
    _dirty = true;
  }

  // --- minutes ---

  void _rollMonth(DateTime now) {
    final m = billingMonth(now);
    if (m == _month) return;
    if (_month.isNotEmpty) log.info('overflow: new billing month $m; counted hosted minutes reset');
    _month = m;
    _counted = 0;
    _countedJobs.clear();
    _dirty = true;
  }

  Future<void> _refreshBilling(Set<String> accounts, DateTime now) async {
    final u = now.toUtc();
    for (final a in accounts) {
      final last = _usage[a];
      if (last != null && last.month == _month && now.difference(last.at) < billingInterval) continue;
      try {
        final used = await github.actionsMinutesUsed(a, year: u.year, month: u.month);
        _usage[a] = _Usage(_month, now, used: used);
      } on GitHubException catch (e) {
        if (last?.error != e.message) {
          log.warn(
            'overflow: billing usage of $a unavailable (${e.message}); counting overflow minutes instead',
          );
        }
        _usage[a] = _Usage(_month, now, error: e.message);
      }
    }
  }

  ({int used, String source}) _used(String account) {
    final u = _usage[account];
    final used = u?.used;
    return used != null ? (used: used, source: 'billing') : (used: _counted, source: 'counted');
  }

  int? _remaining(String repo) {
    final c = _config!;
    final account = c.overflow.accountFor(repo);
    if (!_usage.containsKey(account)) return null;
    return hostedMinutesRemaining(monthly: c.overflow.monthlyMinutes, used: _used(account).used);
  }

  // --- history / persistence / status ---

  void _record(DateTime now, String repo, String action, String reason, Map<String, Object?> vars) {
    _flips.add({
      'at': isoUtc(now),
      'repo': repo,
      'host': _me,
      'action': action,
      'reason': reason,
      'variables': vars,
    });
    if (_flips.length > maxFlips) _flips.removeAt(0);
    _dirty = true;
  }

  Future<void> _save() async {
    _dirty = false;
    try {
      await store.write({
        'month': _month,
        'countedMinutes': _counted,
        'countedJobIds': _countedJobs.toList(),
        'flips': _flips,
        'hosted': {
          for (final e in _repos.entries)
            if (e.value.phase == OverflowPhase.hosted && e.value.lease != null)
              e.key: e.value.lease!.encode(),
        },
      });
    } on Object catch (e) {
      onError('cannot write the agent state file: $e');
    }
  }

  /// status.json → `overflow`; null when no repo has overflow configured and nothing happened.
  Map<String, Object?>? statusJson(DateTime now) {
    final c = _config;
    if (c == null || (_repos.isEmpty && _flips.isEmpty)) return null;
    final settings = {for (final r in c.repos) r.repo: r.overflow};
    return {
      'monthlyMinutes': c.overflow.monthlyMinutes,
      'countedMinutes': _counted,
      'hostedMinutes': [
        for (final e in _usage.entries)
          {
            'account': e.key,
            'month': e.value.month,
            'used': _used(e.key).used,
            'remaining': hostedMinutesRemaining(monthly: c.overflow.monthlyMinutes, used: _used(e.key).used),
            'source': _used(e.key).source,
            'checkedAt': isoUtc(e.value.at),
            'error': e.value.error,
          },
      ],
      'repos': [
        for (final e in _repos.entries)
          {
            'repo': e.key,
            ...(settings[e.key] ?? const OverflowSettings()).toJson(),
            'state': e.value.phase.label,
            'since': isoUtc(e.value.since),
            'reason': e.value.reason,
            'owner': switch (e.value.phase) {
              OverflowPhase.hosted || OverflowPhase.claiming => _me,
              OverflowPhase.observing => e.value.owner,
              OverflowPhase.selfHosted => null,
            },
            'minutesRemaining': _remaining(e.key),
            'previous': e.value.phase == OverflowPhase.hosted ? e.value.lease?.prev : null,
            'hostedValues': e.value.phase == OverflowPhase.hosted ? e.value.lease?.set : null,
          },
      ],
      'flips': _flips.length > 20 ? _flips.sublist(_flips.length - 20) : _flips,
    };
  }
}
