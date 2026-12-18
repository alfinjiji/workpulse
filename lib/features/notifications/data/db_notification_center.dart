import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:logging/logging.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/db/database.dart';
import 'desktop_notifier.dart';

final _log = Logger('notifications');

/// The bell in SQLite (last [kKeepNotifications]), plus desktop pop-ups.
///
/// [post] applies Settings → Notifications: a category that is off is
/// dropped, and during do-not-disturb hours only the bell gets it.
class DbNotificationCenter implements NotificationCenter {
  DbNotificationCenter(this._db, {required this.policy, this.desktop});

  final AppDatabase _db;
  final NotificationPolicy Function() policy;
  final DesktopNotifier? desktop;

  @override
  Stream<List<AppNotification>> watch() => (_db.select(
    _db.notificationRows,
  )..orderBy([(n) => OrderingTerm.desc(n.at)])).watch().map((rows) => [for (final r in rows) _fromRow(r)]);

  /// One notification, for actions picked on a desktop pop-up.
  Future<AppNotification?> byId(String id) async {
    final row = await (_db.select(_db.notificationRows)..where((n) => n.id.equals(id))).getSingleOrNull();
    return row == null ? null : _fromRow(row);
  }

  @override
  Future<void> post(AppNotification n) async {
    final delivery = policy().decide(n.category, n.at);
    if (delivery == Delivery.none) return;
    var fresh = true;
    await _db.transaction(() async {
      // Stable ids: an event the background check (or a restart) already
      // posted is not posted, or popped up, again.
      final seen =
          await (_db.selectOnly(_db.notificationRows)
                ..addColumns([_db.notificationRows.id])
                ..where(_db.notificationRows.id.equals(n.id)))
              .getSingleOrNull();
      if (seen != null) {
        fresh = false;
        return;
      }
      await _db
          .into(_db.notificationRows)
          .insertOnConflictUpdate(
            NotificationRowsCompanion.insert(
              id: n.id,
              category: n.category.name,
              title: n.title,
              body: Value(n.body),
              at: n.at,
              read: Value(n.read),
              actionsJson: Value(
                jsonEncode([
                  for (final a in n.actions) {'id': a.id, 'label': a.label},
                ]),
              ),
              projectId: Value(n.projectId),
              subject: Value(n.subject),
            ),
          );
      await _trim();
    });
    if (fresh && delivery == Delivery.desktop && desktop != null) {
      try {
        await desktop!.show(n);
      } on Object catch (e) {
        _log.warning('desktop notification failed: $e');
      }
    }
  }

  Future<void> _trim() => _db.customStatement(
    'DELETE FROM notifications WHERE id NOT IN '
    '(SELECT id FROM notifications ORDER BY at DESC LIMIT $kKeepNotifications)',
  );

  @override
  Future<void> markRead(String id) async {
    await (_db.update(
      _db.notificationRows,
    )..where((n) => n.id.equals(id))).write(const NotificationRowsCompanion(read: Value(true)));
    await desktop?.dismiss(id);
  }

  @override
  Future<void> markAllRead() =>
      _db.update(_db.notificationRows).write(const NotificationRowsCompanion(read: Value(true)));

  @override
  Future<void> clearAll() async {
    final ids = await (_db.selectOnly(
      _db.notificationRows,
    )..addColumns([_db.notificationRows.id])).map((r) => r.read(_db.notificationRows.id)!).get();
    await _db.delete(_db.notificationRows).go();
    for (final id in ids) {
      await desktop?.dismiss(id);
    }
  }

  static AppNotification _fromRow(NotificationRow r) => AppNotification(
    id: r.id,
    category: NotificationCategory.values.asNameMap()[r.category] ?? NotificationCategory.syncVault,
    title: r.title,
    body: r.body,
    at: r.at,
    read: r.read,
    projectId: r.projectId,
    subject: r.subject,
    actions: [
      for (final a in (jsonDecode(r.actionsJson) as List).cast<Map<String, Object?>>())
        NotificationAction(id: a['id'] as String? ?? '', label: a['label'] as String? ?? ''),
    ],
  );
}
