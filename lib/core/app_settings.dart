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
    this.agentsEnabled = false,
    this.agentConcurrency = 1,
    this.agentProjects = const {},
    this.agentGates = const GateSettings(),
    this.agentModels = const {},
    this.agentLocalModel = 'qwen3:1.7b',
    this.agentPauseLowRam = true,
    this.agentPauseOnBattery = true,
    this.agentCustomRoles = const [],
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

  /// Agents (beta): the Agents and Chats screens, Settings → Agents and the
  /// agent parts of the board. Off by default.
  final bool agentsEnabled;

  /// Coding agents that may run at once (1–4).
  final int agentConcurrency;

  /// Project id → auto-pick and token caps. Gates come from [agentGates].
  final Map<String, ProjectAgentSettings> agentProjects;

  /// When agents stop and ask; the merge gate is always on.
  final GateSettings agentGates;

  /// Role id → model, where the user changed the role's default.
  final Map<String, ModelTier> agentModels;

  /// Ollama model for triage and lessons.
  final String agentLocalModel;
  final bool agentPauseLowRam;
  final bool agentPauseOnBattery;

  /// Roles the user added in Settings → Agents.
  final List<AgentRole> agentCustomRoles;

  /// The built-in roles, then the custom ones.
  List<AgentRole> get agentRoles => [...builtInRoles, ...agentCustomRoles];

  /// [projectId]'s agent settings with the global gates.
  ProjectAgentSettings agentSettingsFor(String projectId) =>
      (agentProjects[projectId] ?? const ProjectAgentSettings()).copyWith(gates: agentGates);

  /// The model [role] runs on.
  ModelTier modelFor(AgentRole role) => agentModels[role.id] ?? role.defaultModel;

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
    bool? agentsEnabled,
    int? agentConcurrency,
    Map<String, ProjectAgentSettings>? agentProjects,
    GateSettings? agentGates,
    Map<String, ModelTier>? agentModels,
    String? agentLocalModel,
    bool? agentPauseLowRam,
    bool? agentPauseOnBattery,
    List<AgentRole>? agentCustomRoles,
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
    agentsEnabled: agentsEnabled ?? this.agentsEnabled,
    agentConcurrency: agentConcurrency ?? this.agentConcurrency,
    agentProjects: agentProjects ?? this.agentProjects,
    agentGates: agentGates ?? this.agentGates,
    agentModels: agentModels ?? this.agentModels,
    agentLocalModel: agentLocalModel ?? this.agentLocalModel,
    agentPauseLowRam: agentPauseLowRam ?? this.agentPauseLowRam,
    agentPauseOnBattery: agentPauseOnBattery ?? this.agentPauseOnBattery,
    agentCustomRoles: agentCustomRoles ?? this.agentCustomRoles,
  );

  /// Changes [projectId]'s agent settings.
  AppSettings withAgentProject(
    String projectId,
    ProjectAgentSettings Function(ProjectAgentSettings p) change,
  ) => copyWith(
    agentProjects: {
      ...agentProjects,
      projectId: change(agentProjects[projectId] ?? const ProjectAgentSettings()),
    },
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
    'agentsEnabled': agentsEnabled,
    'agentConcurrency': agentConcurrency,
    'agentProjects': {for (final e in agentProjects.entries) e.key: e.value.toJson()},
    'agentGates': agentGates.toJson(),
    'agentModels': {for (final e in agentModels.entries) e.key: e.value.name},
    'agentLocalModel': agentLocalModel,
    'agentPauseLowRam': agentPauseLowRam,
    'agentPauseOnBattery': agentPauseOnBattery,
    'agentCustomRoles': [for (final r in agentCustomRoles) r.toJson()],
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
      agentsEnabled: pick('agentsEnabled', d.agentsEnabled),
      agentConcurrency: pick('agentConcurrency', d.agentConcurrency).clamp(1, 4),
      agentProjects: {
        if (json['agentProjects'] is Map)
          for (final e in (json['agentProjects'] as Map).entries)
            if (e.value is Map)
              '${e.key}': ProjectAgentSettings.fromJson((e.value as Map).cast<String, Object?>()),
      },
      agentGates: json['agentGates'] is Map
          ? GateSettings.fromJson((json['agentGates'] as Map).cast<String, Object?>())
          : d.agentGates,
      agentModels: {
        if (json['agentModels'] is Map)
          for (final e in (json['agentModels'] as Map).entries)
            '${e.key}': ?ModelTier.values.where((t) => t.name == e.value).firstOrNull,
      },
      agentLocalModel: pick('agentLocalModel', d.agentLocalModel),
      agentPauseLowRam: pick('agentPauseLowRam', d.agentPauseLowRam),
      agentPauseOnBattery: pick('agentPauseOnBattery', d.agentPauseOnBattery),
      agentCustomRoles: [
        if (json['agentCustomRoles'] is List)
          for (final r in json['agentCustomRoles'] as List)
            if (r is Map) ?_role(r.cast<String, Object?>()),
      ],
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

AgentRole? _role(Map<String, Object?> j) {
  try {
    final r = AgentRole.fromJson(j);
    // A saved custom role never shadows a built-in one.
    return roleById(r.id) == null ? r : null;
  } on FormatException {
    return null;
  }
}
