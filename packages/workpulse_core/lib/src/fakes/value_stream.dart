import 'dart:async';

/// A broadcast stream that replays its latest value to every new listener.
class ValueStream<T> {
  ValueStream(this._value);

  T _value;
  final _controller = StreamController<T>.broadcast();

  T get value => _value;

  set value(T next) {
    _value = next;
    _controller.add(next);
  }

  /// Subscribes to changes before replaying the current value, so a change
  /// made while the listener is paused (or not yet resumed) is never lost.
  Stream<T> get stream => Stream.multi((c) {
    final sub = _controller.stream.listen(c.add, onError: c.addError, onDone: c.close);
    c
      ..add(_value)
      ..onCancel = sub.cancel;
  });

  Future<void> close() => _controller.close();
}
