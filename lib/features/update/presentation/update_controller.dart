import 'dart:async';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';

enum UpdateStep {
  idle,
  downloading,

  /// apt is running; the system password prompt is (or was) showing.
  installing,
  installed,
  failed,
}

/// Where an update stands, shared by the top banner and the Update page.
@immutable
class UpdateProgress {
  const UpdateProgress({this.step = UpdateStep.idle, this.version, this.progress = 0, this.error});

  final UpdateStep step;

  /// The release being downloaded, installed or already installed.
  final String? version;
  final double progress;
  final String? error;

  bool get busy => step == UpdateStep.downloading || step == UpdateStep.installing;
}

/// Update → download the `.deb` → check it → `apt-get install` behind the
/// system password prompt → offer a restart. Runs only when the user asks.
class UpdateController extends Notifier<UpdateProgress> {
  StreamSubscription<double>? _sub;

  @override
  UpdateProgress build() {
    ref.onDispose(() => _sub?.cancel());
    return const UpdateProgress();
  }

  void start(Release release) {
    if (state.busy) return;
    unawaited(_sub?.cancel());
    final updater = ref.read(updaterProvider);
    final v = release.version;
    state = UpdateProgress(step: UpdateStep.downloading, version: v);
    _sub = updater
        .download(release)
        .listen(
          (p) {
            if (ref.mounted) state = UpdateProgress(step: UpdateStep.downloading, version: v, progress: p);
          },
          onError: (Object e) => _fail(v, e),
          onDone: () async {
            if (!ref.mounted || state.step != UpdateStep.downloading) return;
            state = UpdateProgress(step: UpdateStep.installing, version: v, progress: 1);
            try {
              await updater.install(release);
              if (ref.mounted) state = UpdateProgress(step: UpdateStep.installed, version: v, progress: 1);
            } catch (e) {
              _fail(v, e);
            }
          },
        );
  }

  /// Quits and opens the installed version.
  Future<void> restart() async {
    try {
      await ref.read(updaterProvider).restart();
    } catch (e) {
      _fail(state.version, e);
    }
  }

  void _fail(String? version, Object e) {
    if (!ref.mounted) return;
    state = UpdateProgress(
      step: UpdateStep.failed,
      version: version,
      error: e is AppFailure ? e.message : '$e',
    );
  }
}

final updateControllerProvider = NotifierProvider<UpdateController, UpdateProgress>(UpdateController.new);
