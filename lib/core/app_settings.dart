import 'dart:async';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workpulse_core/workpulse_core.dart';

import 'settings_store.dart';

/// Every user preference on the Settings screen. Stored as one JSON value in
/// the settings table; unknown or missing keys fall back to the defaults.
@immutable
class AppSettings {
  const AppSettings({
    this.confirmProd = true,
    this.prodReadOnlyReminder = true,
    this.sshSessionLog = false,
    this.autoLockMinutes = 15,
    this.rememberVault = false,
    this.startOnLogin = true,
    this.startTimeoutSeconds = 90,
    this.diskWarnPercent = 15,
    this.notify = const {
      NotificationCategory.pullRequests: true,
      NotificationCategory.containers: true,
      NotificationCategory.board: true,
      NotificationCategory.syncVault: true,
      NotificationCategory.pipelines: true,
    },
    this.queueWaitMinutes = 15,
    this.dnd = false,
    this.dndFromHour = 22,
    this.dndToHour = 8,
    this.includePrereleases = false,
    this.crashReports = false,
    this.workspaceRoots = const ['~/projects', '~/work'],
    this.projectColors = const {},
    this.pipelinesEnabled = true,
  });

  final bool confirmProd;

  /// Prod banner and confirm dialog say "read-only by default".
  final bool prodReadOnlyReminder;

  /// Write SSH session output to `ssh-logs/` (mode 600).
  final bool sshSessionLog;
  final int autoLockMinutes;
  final bool rememberVault;
  final bool startOnLogin;
  final int startTimeoutSeconds;
  final int diskWarnPercent;
  final Map<NotificationCategory, bool> notify;

  /// Notify when a pipeline job has waited this long for a runner.
  final int queueWaitMinutes;
  final bool dnd;
  final int dndFromHour;
  final int dndToHour;
  final bool includePrereleases;

  /// Opt-in: send scrubbed crash reports to Sentry.
  final bool crashReports;
  final List<String> workspaceRoots;

  /// Project id → index into `AppColors.projectPalette`, for projects whose
  /// colour was picked by hand (the rest are assigned automatically).
  final Map<String, int> projectColors;

  /// Settings → Pipelines and the Deployments screen. On by default; only
  /// projects opted in under Settings → Pipelines are read.
  final bool pipelinesEnabled;

  bool notifies(NotificationCategory c) => notify[c] ?? true;

  /// Whether [hour] (0–23) falls inside the do-not-disturb window, which may
  /// wrap past midnight (e.g. 22 → 8).
  bool inDnd(int hour) => notificationPolicy.dnd.contains(hour);

  /// Category toggles and do-not-disturb hours, for the notification center.
  NotificationPolicy get notificationPolicy => NotificationPolicy(
    enabled: notify,
    dnd: DndWindow(on: dnd, fromHour: dndFromHour, toHour: dndToHour),
  );

  AppSettings copyWith({
    bool? confirmProd,
    bool? prodReadOnlyReminder,
    bool? sshSessionLog,
    int? autoLockMinutes,
    bool? rememberVault,
    bool? startOnLogin,
    int? startTimeoutSeconds,
    int? diskWarnPercent,
    Map<NotificationCategory, bool>? notify,
    int? queueWaitMinutes,
    bool? dnd,
    int? dndFromHour,
    int? dndToHour,
    bool? includePrereleases,
    bool? crashReports,
    List<String>? workspaceRoots,
    Map<String, int>? projectColors,
    bool? pipelinesEnabled,
  }) => AppSettings(
    confirmProd: confirmProd ?? this.confirmProd,
    prodReadOnlyReminder: prodReadOnlyReminder ?? this.prodReadOnlyReminder,
    sshSessionLog: sshSessionLog ?? this.sshSessionLog,
    autoLockMinutes: autoLockMinutes ?? this.autoLockMinutes,
    rememberVault: rememberVault ?? this.rememberVault,
    startOnLogin: startOnLogin ?? this.startOnLogin,
    startTimeoutSeconds: startTimeoutSeconds ?? this.startTimeoutSeconds,
    diskWarnPercent: diskWarnPercent ?? this.diskWarnPercent,
    notify: notify ?? this.notify,
    queueWaitMinutes: queueWaitMinutes ?? this.queueWaitMinutes,
    dnd: dnd ?? this.dnd,
    dndFromHour: dndFromHour ?? this.dndFromHour,
    dndToHour: dndToHour ?? this.dndToHour,
    includePrereleases: includePrereleases ?? this.includePrereleases,
    crashReports: crashReports ?? this.crashReports,
    workspaceRoots: workspaceRoots ?? this.workspaceRoots,
    projectColors: projectColors ?? this.projectColors,
    pipelinesEnabled: pipelinesEnabled ?? this.pipelinesEnabled,
  );

  Map<String, Object?> toJson() => {
    'confirmProd': confirmProd,
    'prodReadOnlyReminder': prodReadOnlyReminder,
    'sshSessionLog': sshSessionLog,
    'autoLockMinutes': autoLockMinutes,
    'rememberVault': rememberVault,
    'startOnLogin': startOnLogin,
    'startTimeoutSeconds': startTimeoutSeconds,
    'diskWarnPercent': diskWarnPercent,
    'notify': {for (final e in notify.entries) e.key.name: e.value},
    'queueWaitMinutes': queueWaitMinutes,
    'dnd': dnd,
    'dndFromHour': dndFromHour,
    'dndToHour': dndToHour,
    'includePrereleases': includePrereleases,
    'crashReports': crashReports,
    'workspaceRoots': workspaceRoots,
    'projectColors': projectColors,
    'pipelinesEnabled': pipelinesEnabled,
  };

  static AppSettings fromJson(Object? json) {
    const d = AppSettings();
    if (json is! Map) return d;
    T pick<T>(String k, T fallback) => json[k] is T ? json[k] as T : fallback;
    final rawNotify = json['notify'];
    return AppSettings(
      confirmProd: pick('confirmProd', d.confirmProd),
      prodReadOnlyReminder: pick('prodReadOnlyReminder', d.prodReadOnlyReminder),
      sshSessionLog: pick('sshSessionLog', d.sshSessionLog),
      autoLockMinutes: pick('autoLockMinutes', d.autoLockMinutes),
      rememberVault: pick('rememberVault', d.rememberVault),
      startOnLogin: pick('startOnLogin', d.startOnLogin),
      startTimeoutSeconds: pick('startTimeoutSeconds', d.startTimeoutSeconds),
      diskWarnPercent: pick('diskWarnPercent', d.diskWarnPercent),
      notify: {
        for (final c in NotificationCategory.values)
          c: rawNotify is Map && rawNotify[c.name] is bool ? rawNotify[c.name] as bool : true,
      },
      queueWaitMinutes: pick('queueWaitMinutes', d.queueWaitMinutes),
      dnd: pick('dnd', d.dnd),
      dndFromHour: pick('dndFromHour', d.dndFromHour),
      dndToHour: pick('dndToHour', d.dndToHour),
      includePrereleases: pick('includePrereleases', d.includePrereleases),
      crashReports: pick('crashReports', d.crashReports),
      workspaceRoots: json['workspaceRoots'] is List
          ? (json['workspaceRoots'] as List).whereType<String>().toList()
          : d.workspaceRoots,
      projectColors: {
        if (json['projectColors'] is Map)
          for (final e in (json['projectColors'] as Map).entries)
            if (e.value is int) '${e.key}': e.value as int,
      },
      pipelinesEnabled: pick('pipelinesEnabled', d.pipelinesEnabled),
    );
  }
}

class AppSettingsController extends Notifier<AppSettings> {
  static const key = 'app.settings';

  /// Completes once the saved settings are loaded.
  Future<void> restored = Future.value();

  @override
  AppSettings build() {
    restored = _restore();
    return const AppSettings();
  }

  Future<void> _restore() async {
    final saved = await ref.read(settingsStoreProvider).read(key);
    if (saved != null && ref.mounted) state = AppSettings.fromJson(saved);
  }

  void update(AppSettings Function(AppSettings s) change) {
    state = change(state);
    unawaited(ref.read(settingsStoreProvider).write(key, state.toJson()));
  }

  void setNotify(NotificationCategory c, bool on) => update((s) => s.copyWith(notify: {...s.notify, c: on}));
}

final appSettingsProvider = NotifierProvider<AppSettingsController, AppSettings>(AppSettingsController.new);
