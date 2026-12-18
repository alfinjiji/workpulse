import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:workmanager/workmanager.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../features/agents/data/agent_relay.dart';
import '../../features/agents/relay_providers.dart';
import '../../features/notifications/data/notification_sources.dart';
import '../app_settings.dart';
import '../providers.dart';
import '../settings_store.dart';

final _log = Logger('background');

/// The periodic task's unique name (one schedule, replaced on re-register).
const kBackgroundTask = 'workpulse.check';

/// How often Android may run it (15 minutes is the shortest it allows).
const kBackgroundEvery = Duration(minutes: 15);

/// How many desktop agents waited at the last check.
const kAgentsNeedYouKey = 'notify.agentsNeedYou';

/// Android's WorkManager runs this in a fresh isolate, with the app closed or open.
@pragma('vm:entry-point')
void backgroundDispatcher() {
  Workmanager().executeTask((task, _) async {
    WidgetsFlutterBinding.ensureInitialized();
    final container = ProviderContainer();
    try {
      return await runBackgroundCheck(container);
    } on Object catch (e, st) {
      _log.warning('background check failed', e, st);
      return true; // the next run tries again; no retry storm
    } finally {
      container.dispose();
    }
  });
}

/// Schedules (or cancels) the check to match Settings. Android only.
Future<void> scheduleBackgroundCheck({required bool on}) async {
  if (!Platform.isAndroid) return;
  try {
    final wm = Workmanager();
    await wm.initialize(backgroundDispatcher);
    if (!on) {
      await wm.cancelByUniqueName(kBackgroundTask);
      return;
    }
    await wm.registerPeriodicTask(
      kBackgroundTask,
      kBackgroundTask,
      frequency: kBackgroundEvery,
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
    );
  } on Object catch (e) {
    _log.warning("couldn't schedule the background check: $e");
  }
}

/// Keeps the schedule in step with Settings → Notifications → Background
/// checks, and asks for Android's notification permission when it is on.
final backgroundScheduleProvider = Provider<void>((ref) {
  if (!Platform.isAndroid || ref.watch(githubDemoProvider)) return;
  Future<void> apply(bool on) async {
    if (on) await ref.read(notificationPermissionProvider)();
    await scheduleBackgroundCheck(on: on);
  }

  ref.read(appSettingsProvider.notifier).restored.then((_) {
    if (ref.mounted) unawaited(apply(ref.read(appSettingsProvider).backgroundChecks));
  });
  ref.listen(appSettingsProvider.select((s) => s.backgroundChecks), (_, on) => unawaited(apply(on)));
});

/// One pass: poll PRs and the board, diff against what was seen last
/// (saved by the app or the previous pass), post what changed. The
/// notification center skips ids already posted, so nothing repeats.
/// Returns true when done (WorkManager's "success").
Future<bool> runBackgroundCheck(
  ProviderContainer c, {
  Duration boardWait = const Duration(seconds: 20),
}) async {
  await c.read(appSettingsProvider.notifier).restored;
  if (!c.read(appSettingsProvider).backgroundChecks) return true;
  final account = await c.read(githubAuthProvider).watchAccount().first;
  if (account == null) return true; // signed out: nothing to check
  final center = c.read(notificationCenterProvider);
  final now = DateTime.now();
  var posted = 0;
  Future<void> post(AppNotification n) async {
    await center.post(n);
    posted++;
  }

  // Pull requests, against the saved baseline.
  final pulls = c.read(pullRepoProvider);
  if (await pulls.refresh() case Ok()) {
    final list = await pulls.watch().first;
    final store = c.read(settingsStoreProvider);
    final raw = await store.read(kPrBaselineKey);
    final notifier = PullNotifier(
      me: account.login,
      baseline: raw is Map ? raw.cast<String, Object?>() : null,
    );
    for (final n in notifier.update(list, now)) {
      await post(n);
    }
    await store.write(kPrBaselineKey, notifier.baseline);
  }

  // The board: the cached copy (what the app showed last) against a fresh poll.
  final board = c.read(boardRepoProvider);
  final changes = <BoardChange>[];
  final sub = board.changes().listen(changes.add);
  final watching = c.listen(projectsProvider.future, (_, _) {});
  final projects = await watching.read().timeout(boardWait, onTimeout: () => const <Project>[]);
  watching.close();
  for (final p in projects) {
    try {
      await board.watchBoard(p.id).first.timeout(boardWait);
      await board.refresh(p.id).timeout(boardWait);
    } on Object catch (e) {
      _log.fine('board ${p.id}: $e');
    }
  }
  await sub.cancel();
  for (final ch in changes) {
    if (boardNotification(ch, now, me: account.login) case final n?) await post(n);
  }
  // Desktop agents waiting at a gate (the relay's plain header; no key).
  if (c.read(phoneChatsProvider)) {
    try {
      final connected = c.listen(googleConnectedProvider.future, (_, _) {});
      await connected.read().timeout(const Duration(seconds: 20), onTimeout: () => false);
      connected.close();
      if (c.read(relayDriveProvider) case final drive?) {
        final store = c.read(settingsStoreProvider);
        final last = await store.read(kAgentsNeedYouKey);
        final header = await AgentRelayClient.newestHeader(drive).timeout(const Duration(seconds: 20));
        final (n, count) = agentsNeedYouNotification(header, last is int ? last : 0, now);
        if (n != null) await post(n);
        await store.write(kAgentsNeedYouKey, count);
      }
    } on Object catch (e) {
      _log.fine('agents: $e');
    }
  }
  _log.info('background check: $posted to post');
  return true;
}
