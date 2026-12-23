import 'dart:convert';

import '../ports/ports.dart';
import '../switching/hosted_apps.dart';
import 'models.dart';

/// The installed apps, kept as JSON in the [RuntimeStore].
class HostedInstalls {
  HostedInstalls(this._store);
  static const key = 'hosted_apps';
  final RuntimeStore _store;

  Future<List<HostedInstall>> all() async {
    final raw = await _store.read(key);
    if (raw == null) return const [];
    try {
      return [for (final j in jsonDecode(raw) as List) HostedInstall.fromJson(j as Map<String, dynamic>)];
    } on Object {
      // An unreadable record must not stop switching; installing again rewrites it.
      return const [];
    }
  }

  Future<void> save(HostedInstall install) async =>
      _write([...(await all()).where((i) => i.appId != install.appId), install]);

  Future<void> remove(String appId) async => _write([...(await all()).where((i) => i.appId != appId)]);

  /// Compose projects that switching must leave running: the built-in ones,
  /// which may have been started from a terminal, and every installed app.
  Future<Set<String>> protectedProjects() async => {
    ...hostedComposeProjects,
    for (final i in await all()) i.composeProject,
  };

  Future<void> _write(List<HostedInstall> installs) =>
      _store.write(key, jsonEncode([for (final i in installs) i.toJson()]));
}
