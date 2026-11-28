import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

/// Window actions for the custom title bar. Behind an interface so widget
/// tests (which have no native window) can replace it.
abstract interface class WindowControls {
  Future<void> minimize();
  Future<void> toggleMaximize();
  Future<void> close();
  Future<void> startDrag();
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

  @override
  Future<void> close() async {
    // Task 10 (#10) adds the "end open terminal sessions?" prompt here.
    final w = _window;
    if (w != null && Window.isCloseSupported() && w.close()) return;
    exit(0);
  }

  @override
  Future<void> startDrag() async => _window?.startDragging();
}

class NoopWindowControls implements WindowControls {
  final calls = <String>[];

  @override
  Future<void> minimize() async => calls.add('minimize');

  @override
  Future<void> toggleMaximize() async => calls.add('toggleMaximize');

  @override
  Future<void> close() async => calls.add('close');

  @override
  Future<void> startDrag() async => calls.add('startDrag');
}

final windowControlsProvider = Provider<WindowControls>((_) => NativeWindowControls());
