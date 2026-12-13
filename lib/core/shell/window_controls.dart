import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import '../providers.dart';

/// Window actions for the custom title bar. Behind an interface so widget
/// tests (which have no native window) can replace it.
abstract interface class WindowControls {
  Future<void> minimize();
  Future<void> toggleMaximize();

  /// Closes the window, unless [closeGuard] says no.
  Future<void> close();
  Future<void> startDrag();

  /// Raises the window (a desktop notification was clicked).
  Future<void> focus();

  /// Asked before the window closes (title bar or window manager); returns
  /// false to keep it open.
  set closeGuard(Future<bool> Function()? guard);
}

class NativeWindowControls implements WindowControls {
  Window? get _window => WindowManager.instance.getCurrent();

  @override
  Future<void> minimize() async => _window?.minimize();

  @override
  Future<void> toggleMaximize() async {
    final w = _window;
    if (w == null) return;
    w.isMaximized ? w.unmaximize() : w.maximize();
  }

  Future<bool> Function()? _guard;
  bool _confirmed = false;
  bool _listening = false;

  @override
  set closeGuard(Future<bool> Function()? guard) {
    _guard = guard;
    final w = _window;
    if (_listening || w == null) return;
    _listening = true;
    // A close from the window manager (e.g. Alt+F4) is held while we ask.
    w.addListener((e) {
      if (e is! WindowCloseRequestedEvent || _confirmed || _guard == null) return;
      if (!e.request.isCancelable) return;
      e.request.cancel();
      unawaited(close());
    });
  }

  @override
  Future<void> close() async {
    final guard = _guard;
    if (guard != null && !await guard()) return;
    _confirmed = true;
    final w = _window;
    if (w != null && Window.isCloseSupported() && w.close()) return;
    exit(0);
  }

  @override
  Future<void> startDrag() async => _window?.startDragging();

  @override
  Future<void> focus() async => _window?.focus();
}

class NoopWindowControls implements WindowControls {
  final calls = <String>[];

  @override
  Future<void> minimize() async => calls.add('minimize');

  @override
  Future<void> toggleMaximize() async => calls.add('toggleMaximize');

  Future<bool> Function()? _guard;

  @override
  set closeGuard(Future<bool> Function()? guard) => _guard = guard;

  @override
  Future<void> close() async {
    if (_guard != null && !await _guard!()) return;
    calls.add('close');
  }

  @override
  Future<void> startDrag() async => calls.add('startDrag');

  @override
  Future<void> focus() async => calls.add('focus');
}

/// [NoopWindowControls] without a window of our own: `window_manager` is
/// never touched there.
final windowControlsProvider = Provider<WindowControls>(
  (ref) => ref.watch(capabilitiesProvider).hasWindowControls ? NativeWindowControls() : NoopWindowControls(),
);
