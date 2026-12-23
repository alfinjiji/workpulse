import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';

/// An installed app with what is known about it right now.
class HostedEntry {
  const HostedEntry(this.install, {this.manifest, this.status, this.problem});
  final HostedInstall install;

  /// Null when its folder or manifest can no longer be read.
  final HostedAppManifest? manifest;
  final HostedStatus? status;
  final String? problem;
}

class HostedController extends AsyncNotifier<List<HostedEntry>> {
  @override
  Future<List<HostedEntry>> build() => _load();

  Future<List<HostedEntry>> _load() async {
    final repo = ref.read(hostedAppRepoProvider);
    final installs = await ref.read(hostedInstallsProvider).all();
    return Future.wait([
      for (final install in installs)
        repo
            .manifest(install.folder)
            .then(
              (r) async => switch (r) {
                Ok(:final value) => HostedEntry(
                  install,
                  manifest: value,
                  status: await repo.status(value, install),
                ),
                Err(:final error) => HostedEntry(install, problem: error.message),
              },
            ),
    ]);
  }

  Future<void> reload() async {
    final next = await AsyncValue.guard(_load);
    if (ref.mounted) state = next;
  }
}

final hostedControllerProvider = AsyncNotifierProvider<HostedController, List<HostedEntry>>(
  HostedController.new,
);

/// The action running on each app, by id, so its buttons can be disabled.
class HostedBusy extends Notifier<Map<String, String>> {
  @override
  Map<String, String> build() => const {};

  /// Returns the failure message, or null.
  Future<String?> run(String appId, String label, Future<AppResult<void>> Function() action) async {
    if (state.containsKey(appId)) return null;
    state = {...state, appId: label};
    try {
      return switch (await action()) {
        Ok() => null,
        Err(:final error) => error.message,
      };
    } finally {
      if (ref.mounted) {
        state = {...state}..remove(appId);
        unawaited(ref.read(hostedControllerProvider.notifier).reload());
      }
    }
  }
}

final hostedBusyProvider = NotifierProvider<HostedBusy, Map<String, String>>(HostedBusy.new);

/// The latest lines from Docker, for the details panel.
class HostedLog extends Notifier<List<String>> {
  static const keep = 300;

  @override
  List<String> build() {
    final sub = ref.watch(hostedAppRepoProvider).output.listen((line) {
      if (line.isEmpty) return;
      final next = [...state, line];
      state = next.length > keep ? next.sublist(next.length - keep) : next;
    });
    ref.onDispose(sub.cancel);
    return const [];
  }
}

final hostedLogProvider = NotifierProvider<HostedLog, List<String>>(HostedLog.new);
