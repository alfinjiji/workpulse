import 'dart:async';

import 'package:workpulse_core/workpulse_core.dart';

import 'api_cache.dart';
import 'github_client.dart';

/// One cached, polled GitHub resource. Emits the cached copy first (so the
/// screen works offline), then fresh data every [interval] while someone
/// listens. Polling slows 4× when the hourly budget runs low.
class PolledResource<T> {
  PolledResource({
    required this.cacheKey,
    required this.cache,
    required this.client,
    required this.fetch,
    required this.map,
    this.interval = const Duration(seconds: 30),
    this.backgroundInterval,
    this.budget,
    this.reportErrors = false,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final DateTime Function() _now;

  final String cacheKey;
  final ApiCache cache;
  final GitHubClient client;
  final Future<AppResult<Map<String, Object?>>> Function() fetch;
  final T Function(Map<String, Object?> data, DateTime? fetchedAt) map;
  final Duration interval;

  /// The interval while nobody looks ([visible] false); null: [interval].
  final Duration? backgroundInterval;

  /// The budget that decides "low"; null: the GraphQL one ([GitHubClient.budget]).
  final RateBudget? Function()? budget;

  /// Also send a failed refresh to listeners that already have data (the
  /// screen keeps the data and shows a banner). Off: only [lastError].
  final bool reportErrors;

  late final _out = StreamController<T>.broadcast(onListen: _start, onCancel: _stop);
  Timer? _timer;
  T? _last;
  AppFailure? lastError;
  DateTime? _lastFetch;
  var _visible = true;

  Stream<T> get stream => _out.stream;
  T? get last => _last;

  /// False slows polling to [backgroundInterval] (app in the background or
  /// screen hidden); back to true polls at once when a poll is overdue.
  bool get visible => _visible;
  set visible(bool v) {
    if (v == _visible) return;
    _visible = v;
    if (!_out.hasListener) return;
    final last = _lastFetch;
    if (v && last != null && _now().difference(last) >= currentInterval) {
      unawaited(refresh().then((_) => _schedule()));
    } else {
      _schedule();
    }
  }

  Duration get currentInterval {
    final base = _visible ? interval : backgroundInterval ?? interval;
    final low = (budget != null ? budget!() : client.budget)?.isLow ?? false;
    return low ? base * 4 : base;
  }

  /// Until the next poll: [currentInterval], or until the limit resets.
  Duration get _nextDelay {
    final d = currentInterval;
    if (lastError case RateLimitedFailure(:final resetAt)) {
      final wait = resetAt.difference(_now());
      if (wait > d) return wait;
    }
    return d;
  }

  Future<void> _start() async {
    // A new listener (e.g. Retry re-subscribing) sees the last value at once.
    final last = _last;
    if (last != null) {
      _emit(last);
    } else {
      final cached = await cache.read(cacheKey);
      if (cached != null && _last == null) _emit(map(cached, null));
    }
    await refresh();
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    if (!_out.hasListener) return;
    _timer = Timer(_nextDelay, () async {
      await refresh();
      _schedule();
    });
  }

  void _stop() => _timer?.cancel();

  void _emit(T v) {
    _last = v;
    if (!_out.isClosed) _out.add(v);
  }

  /// Fetches now. On failure the last value stays on screen.
  Future<AppResult<T>> refresh() async {
    _lastFetch = _now();
    final r = await fetch();
    switch (r) {
      case Ok(:final value):
        lastError = null;
        await cache.write(cacheKey, value);
        final mapped = map(value, _now());
        _emit(mapped);
        return Ok(mapped);
      case Err(:final error):
        lastError = error;
        if (_last != null && !reportErrors) return Err(error);
        if (!_out.isClosed) _out.addError(error);
        return Err(error);
    }
  }

  /// Applies a local change to what listeners see (optimistic updates).
  void patch(T Function(T current) change) {
    final l = _last;
    if (l != null) _emit(change(l));
  }

  Future<void> dispose() async {
    _timer?.cancel();
    await _out.close();
  }
}
