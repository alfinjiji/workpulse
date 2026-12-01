import 'package:meta/meta.dart';

import '../models/notification.dart';

/// Where a notification goes.
enum Delivery {
  /// The category is turned off: dropped.
  none,

  /// Do-not-disturb hours: the bell only, no desktop pop-up.
  bell,

  /// The bell and a desktop notification.
  desktop,
}

/// Do-not-disturb hours, which may wrap past midnight (e.g. 22 → 8).
@immutable
class DndWindow {
  const DndWindow({required this.on, required this.fromHour, required this.toHour});
  static const off = DndWindow(on: false, fromHour: 22, toHour: 8);

  final bool on;
  final int fromHour;
  final int toHour;

  /// Whether [hour] (0–23) is inside the window. Equal hours mean no window.
  bool contains(int hour) {
    if (!on || fromHour == toHour) return false;
    return fromHour < toHour ? hour >= fromHour && hour < toHour : hour >= fromHour || hour < toHour;
  }
}

/// Per-category toggles plus do-not-disturb hours (Settings → Notifications).
@immutable
class NotificationPolicy {
  const NotificationPolicy({this.enabled = const {}, this.dnd = DndWindow.off});
  final Map<NotificationCategory, bool> enabled;
  final DndWindow dnd;

  /// [at] is read in local time.
  Delivery decide(NotificationCategory category, DateTime at) {
    if (!(enabled[category] ?? true)) return Delivery.none;
    return dnd.contains(at.toLocal().hour) ? Delivery.bell : Delivery.desktop;
  }
}
