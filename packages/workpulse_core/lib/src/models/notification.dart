import 'package:meta/meta.dart';

/// Stored by `.name`: append new values, never rename or reorder.
enum NotificationCategory { pullRequests, containers, board, syncVault, updates, pipelines, system }

@immutable
class NotificationAction {
  const NotificationAction({required this.id, required this.label});
  final String id;
  final String label;
}

@immutable
class AppNotification {
  const AppNotification({
    required this.id,
    required this.category,
    required this.title,
    required this.at,
    this.body = '',
    this.read = false,
    this.actions = const [],
    this.projectId,
    this.subject,
  });
  final String id;
  final NotificationCategory category;
  final String title;
  final String body;
  final DateTime at;
  final bool read;
  final List<NotificationAction> actions;
  final String? projectId;

  /// What the actions act on: a container id, a board item id, a PR URL.
  final String? subject;

  AppNotification copyWith({bool? read}) => AppNotification(
    id: id,
    category: category,
    title: title,
    body: body,
    at: at,
    read: read ?? this.read,
    actions: actions,
    projectId: projectId,
    subject: subject,
  );
}
