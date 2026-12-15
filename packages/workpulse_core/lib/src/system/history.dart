import 'dart:collection';

/// The last [capacity] values, oldest first (a ring buffer).
class MetricHistory<T> {
  MetricHistory({required this.capacity}) : assert(capacity > 0);

  /// History for [window] at one value per [every] (30 minutes at 2 s is 900).
  factory MetricHistory.window(Duration window, Duration every) => MetricHistory(
    capacity: every <= Duration.zero ? 1 : (window.inMicroseconds / every.inMicroseconds).ceil(),
  );

  final int capacity;
  final _values = ListQueue<T>();

  void add(T value) {
    _values.addLast(value);
    while (_values.length > capacity) {
      _values.removeFirst();
    }
  }

  List<T> get values => List.unmodifiable(_values);
  int get length => _values.length;
  bool get isEmpty => _values.isEmpty;
  T? get last => _values.isEmpty ? null : _values.last;

  void clear() => _values.clear();
}

/// True once [values] (oldest first, newest last) have all been at least
/// [threshold] for [window], i.e. the samples cover the whole window.
bool sustainedAbove(List<(DateTime, double)> values, double threshold, Duration window) {
  if (values.isEmpty) return false;
  final newest = values.last.$1;
  for (var i = values.length - 1; i >= 0; i--) {
    final (at, v) = values[i];
    if (v < threshold) return false;
    if (newest.difference(at) >= window) return true;
  }
  return false;
}
