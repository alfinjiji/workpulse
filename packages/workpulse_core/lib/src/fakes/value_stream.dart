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

  Stream<T> get stream async* {
    yield _value;
    yield* _controller.stream;
  }

  Future<void> close() => _controller.close();
}
