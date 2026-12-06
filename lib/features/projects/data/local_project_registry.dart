import 'dart:async';

import 'package:workpulse_core/workpulse_core.dart';

import 'workspace_scanner.dart';

/// Linked repos from [_inner], with the local folder and compose file of
/// the scanned workspace whose `origin` is that repo.
class LocalProjectRegistry implements ProjectRegistry {
  LocalProjectRegistry(this._inner, this._scanner, this._roots);

  final ProjectRegistry _inner;
  final WorkspaceScanner _scanner;
  final List<String> Function() _roots;
  final _workspaces = ValueStream<List<LocalWorkspace>?>(null);
  Future<void>? _scan;

  /// Scans the workspace roots again.
  Future<void> rescan() => _scan = _scanner.scan(_roots()).then((w) => _workspaces.value = w);

  /// Every compose folder found (linked or not).
  Stream<List<LocalWorkspace>> watchWorkspaces() {
    _scan ??= rescan();
    return _workspaces.stream.where((w) => w != null).cast();
  }

  @override
  Stream<List<Project>> watchProjects() {
    late StreamController<List<Project>> out;
    final subs = <StreamSubscription<Object?>>[];
    List<Project>? linked;
    List<LocalWorkspace>? local;
    void emit() {
      if (linked != null) out.add(merge(linked!, local ?? const []));
    }

    out = StreamController<List<Project>>(
      onListen: () {
        subs
          ..add(
            _inner.watchProjects().listen((v) {
              linked = v;
              emit();
            }, onError: out.addError),
          )
          ..add(
            watchWorkspaces().listen((v) {
              local = v;
              emit();
            }),
          );
      },
      onCancel: () => Future.wait([for (final s in subs) s.cancel()]),
    );
    return out.stream;
  }

  @override
  Future<void> rename(String projectId, String? name) => _inner.rename(projectId, name);

  @override
  Future<void> setGroup(List<String> projectIds, String? name) => _inner.setGroup(projectIds, name);

  /// Attaches each workspace to the linked project of its GitHub remote.
  static List<Project> merge(List<Project> linked, List<LocalWorkspace> local) => [
    for (final p in linked)
      switch (local.where((w) => w.repo != null && _same(w.repo!, p.repo)).firstOrNull) {
        final w? => p.withLocal(localPath: w.path, composeFile: w.composeFile),
        null => p,
      },
  ];

  /// Workspaces no linked project claims.
  static List<LocalWorkspace> unlinked(List<Project> linked, List<LocalWorkspace> local) =>
      local.where((w) => !linked.any((p) => w.repo != null && _same(w.repo!, p.repo))).toList();

  static bool _same(RepoRef a, RepoRef? b) =>
      b != null && a.fullName.toLowerCase() == b.fullName.toLowerCase();
}
