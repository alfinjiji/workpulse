import 'dart:async';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:logging/logging.dart';
import 'package:workpulse_core/workpulse_core.dart';

final _log = Logger('notifications');

/// A click on a desktop notification: its body ([actionId] null) or a button.
class NotificationTap {
  const NotificationTap(this.notificationId, this.actionId);
  final String notificationId;
  final String? actionId;
}

/// Desktop pop-ups (libnotify / the freedesktop notification service).
abstract interface class DesktopNotifier {
  Future<void> show(AppNotification n);
  Future<void> dismiss(String notificationId);

  /// Clicks on a pop-up or one of its buttons.
  Stream<NotificationTap> get taps;
}

/// [DesktopNotifier] on `flutter_local_notifications`: D-Bus on Linux, the
/// system tray on Android (a channel per category, so each can be muted in
/// Android's settings).
class LocalDesktopNotifier implements DesktopNotifier {
  LocalDesktopNotifier([FlutterLocalNotificationsPlugin? plugin])
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;
  final _taps = StreamController<NotificationTap>.broadcast();
  Future<bool>? _ready;

  @override
  Stream<NotificationTap> get taps {
    // Android: a tap on a notification posted while the app was closed
    // (by the background check) starts the app; hand that tap on too.
    unawaited(
      _init().then((ok) async {
        if (!ok || _launchChecked) return;
        _launchChecked = true;
        final launch = await _plugin.getNotificationAppLaunchDetails();
        final r = launch?.notificationResponse;
        if (launch?.didNotificationLaunchApp == true && r != null) _onResponse(r);
      }),
    );
    return _taps.stream;
  }

  bool _launchChecked = false;

  void _onResponse(NotificationResponse r) {
    final id = r.payload;
    if (id == null || id.isEmpty) return;
    final action = r.actionId;
    _taps.add(NotificationTap(id, action == null || action.isEmpty || action == 'default' ? null : action));
  }

  /// Android 13+: asks for the notification permission. True when granted
  /// (or not needed).
  Future<bool> requestPermission() async {
    if (!await _init()) return false;
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (android == null) return true;
    return await android.requestNotificationsPermission() ?? false;
  }

  /// Android channel per category: id and the name shown in system settings.
  static (String, String) channel(NotificationCategory c) => switch (c) {
    NotificationCategory.pullRequests => ('prs', 'Pull requests'),
    NotificationCategory.board => ('board', 'Board'),
    NotificationCategory.syncVault => ('sync', 'Sync problems'),
    NotificationCategory.updates => ('updates', 'App updates'),
    NotificationCategory.pipelines => ('pipelines', 'Deployments'),
    NotificationCategory.containers => ('containers', 'Containers'),
    NotificationCategory.system => ('system', 'System'),
  };

  Future<bool> _init() => _ready ??= () async {
    try {
      final ok = await _plugin.initialize(
        settings: const InitializationSettings(
          linux: LinuxInitializationSettings(defaultActionName: 'Open WorkPulse'),
          android: AndroidInitializationSettings('@drawable/ic_notification'),
        ),
        onDidReceiveNotificationResponse: _onResponse,
      );
      return ok ?? false;
    } on Object catch (e) {
      // No notification service on the session bus: the bell still works.
      _log.warning('desktop notifications unavailable: $e');
      return false;
    }
  }();

  /// libnotify needs an int id; the same notification maps to the same one.
  static int intId(String id) => id.hashCode & 0x7fffffff;

  @override
  Future<void> show(AppNotification n) async {
    if (!await _init()) return;
    final (channelId, channelName) = channel(n.category);
    await _plugin.show(
      id: intId(n.id),
      title: n.title,
      body: n.body,
      payload: n.id,
      notificationDetails: NotificationDetails(
        linux: LinuxNotificationDetails(
          category: switch (n.category) {
            NotificationCategory.containers => LinuxNotificationCategory.deviceError,
            NotificationCategory.syncVault => LinuxNotificationCategory.networkError,
            _ => null,
          },
          actions: [for (final a in n.actions) LinuxNotificationAction(key: a.id, label: a.label)],
        ),
        android: AndroidNotificationDetails(
          channelId,
          channelName,
          importance: n.category == NotificationCategory.syncVault
              ? Importance.high
              : Importance.defaultImportance,
          styleInformation: n.body.isEmpty ? null : BigTextStyleInformation(n.body),
          // Buttons open the app, where the action runs (it may need the vault).
          actions: [
            for (final a in n.actions) AndroidNotificationAction(a.id, a.label, showsUserInterface: true),
          ],
        ),
      ),
    );
  }

  @override
  Future<void> dismiss(String notificationId) async {
    if (!await _init()) return;
    try {
      await _plugin.cancel(id: intId(notificationId));
    } on Object catch (e) {
      _log.fine('dismiss failed: $e');
    }
  }
}
