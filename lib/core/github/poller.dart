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
  });

  final String cacheKey;
  final ApiCache cache;
  final GitHubClient client;
  final Future<AppResult<Map<String, Object?>>> Function() fetch;
  final T Function(Map<String, Object?> data, DateTime? fetchedAt) map;
  final Duration interval;

  late final _out = StreamController<T>.broadcast(onListen: _start, onCancel: _stop);
  Timer? _timer;
  T? _last;
  AppFailure? lastError;

  Stream<T> get stream => _out.stream;
  T? get last => _last;

  Duration get currentInterval => (client.budget?.isLow ?? false) ? interval * 4 : interval;

  Future<void> _start() async {
    final cached = await cache.read(cacheKey);
    if (cached != null && _last == null) _emit(map(cached, null));
    await refresh();
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    if (!_out.hasListener) return;
    _timer = Timer(currentInterval, () async {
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
    final r = await fetch();
    switch (r) {
      case Ok(:final value):
        lastError = null;
        await cache.write(cacheKey, value);
        final mapped = map(value, DateTime.now());
        _emit(mapped);
        return Ok(mapped);
      case Err(:final error):
        lastError = error;
        if (_last != null) return Err(error);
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
