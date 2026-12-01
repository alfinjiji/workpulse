import 'dart:async';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/app_settings.dart';
import '../../../core/providers.dart';

enum UpdateStep { idle, downloading, installed, failed }

/// Where an update stands, shared by the Update page and the sidebar card.
@immutable
class UpdateProgress {
  const UpdateProgress({this.step = UpdateStep.idle, this.version, this.progress = 0, this.error});

  final UpdateStep step;

  /// The release being downloaded or already installed.
  final String? version;
  final double progress;
  final String? error;
}

/// Whether a found update installs itself in the background (AppImage only).
/// Off in demo mode; tests override it.
final autoUpdateProvider = Provider<bool>(
  (ref) => !ref.watch(githubDemoProvider) && ref.watch(appSettingsProvider.select((s) => s.autoUpdate)),
);

/// Download → verify → swap the AppImage. Swapping the file means the new
/// version runs at the next launch; [restart] makes that now.
///
/// With [autoUpdateProvider] on, a newly found release goes through this on
/// its own, and the sidebar then only asks for a restart.
class UpdateController extends Notifier<UpdateProgress> {
  StreamSubscription<double>? _sub;

  @override
  UpdateProgress build() {
    ref.onDispose(() => _sub?.cancel());
    ref.listen(latestReleaseProvider, (_, next) {
      final release = next.value;
      if (release != null) _maybeAuto(release);
    }, fireImmediately: true);
    ref.listen(autoUpdateProvider, (_, on) {
      final release = ref.read(latestReleaseProvider).value;
      if (on && release != null) _maybeAuto(release);
    });
    return const UpdateProgress();
  }

  void _maybeAuto(Release release) {
    if (!ref.read(autoUpdateProvider)) return;
    if (ref.read(updaterProvider).installKind != InstallKind.appImage) return;
    // Do not retry a failed download in a loop; the daily check or the user can.
    // Never from inside build(): its return value would overwrite the state.
    scheduleMicrotask(() {
      if (ref.mounted && state.step == UpdateStep.idle) start(release);
    });
  }

  /// Downloads [release], checks it against SHA256SUMS and installs it.
  void start(Release release) {
    if (state.step == UpdateStep.downloading) return;
    unawaited(_sub?.cancel());
    state = UpdateProgress(step: UpdateStep.downloading, version: release.version);
    final updater = ref.read(updaterProvider);
    _sub = updater
        .download(release)
        .listen(
          (p) {
            if (ref.mounted) {
              state = UpdateProgress(step: UpdateStep.downloading, version: release.version, progress: p);
            }
          },
          onError: (Object e) {
            if (ref.mounted) {
              state = UpdateProgress(step: UpdateStep.failed, version: release.version, error: _message(e));
            }
          },
          onDone: () async {
            if (!ref.mounted || state.step != UpdateStep.downloading) return;
            try {
              await updater.install(restart: false);
              if (ref.mounted) {
                state = UpdateProgress(step: UpdateStep.installed, version: release.version, progress: 1);
              }
            } catch (e) {
              if (ref.mounted) {
                state = UpdateProgress(step: UpdateStep.failed, version: release.version, error: _message(e));
              }
            }
          },
        );
  }

  /// Starts the installed version now.
  Future<void> restart() async {
    try {
      await ref.read(updaterProvider).restart();
    } catch (e) {
      state = UpdateProgress(step: UpdateStep.failed, version: state.version, error: _message(e));
    }
  }

  static String _message(Object e) => e is AppFailure ? e.message : '$e';
}

final updateControllerProvider = NotifierProvider<UpdateController, UpdateProgress>(UpdateController.new);
