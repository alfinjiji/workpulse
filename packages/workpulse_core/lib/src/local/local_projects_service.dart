import 'dart:async';
import 'dart:convert';

import '../failures.dart';
import '../models/local.dart';
import '../models/project.dart';
import '../ports/ports.dart';
import '../result.dart';

/// Linked repos joined with their folders on this machine, plus what the user
/// added, hid or unticked on the Local page.
class LocalProjectsService implements ProjectRegistry {
  LocalProjectsService({
    required this._linked,
    required this._source,
    required this._store,
    required this._roots,
  });

  /// Where the user's choices are kept.
  static const key = 'local.projects';

  final ProjectRegistry _linked;
  final WorkspaceSource _source;
  final RuntimeStore _store;
  final List<String> Function() _roots;

  final _changes = StreamController<LocalSnapshot>.broadcast();
  StreamSubscription<List<Project>>? _sub;
  LocalSnapshot? _current;
  List<Project>? _projects;
  List<LocalFolder> _folders = const [];
  ComposeEvidence? _evidence;
  final _choices = _Choices();
  Future<void>? _loaded;

  /// The first emission waits for the first scan, so no reader ever sees a
  /// project without its folders.
  Stream<LocalSnapshot> watch() => Stream.multi((out) {
    _listen();
    if (_current != null) out.add(_current!);
    final sub = _changes.stream.listen(out.add, onError: out.addError);
    out.onCancel = sub.cancel;
  });

  /// The latest snapshot, else the first one.
  Future<LocalSnapshot> snapshot() {
    final current = _current;
    return current == null ? watch().first : Future.value(current);
  }

  @override
  Stream<List<Project>> watchProjects() => watch().map((s) => s.projects);

  @override
  Future<void> rename(String projectId, String? name) => _linked.rename(projectId, name);

  @override
  Future<void> setGroup(List<String> projectIds, String? name) => _linked.setGroup(projectIds, name);

  Future<void> dispose() async {
    await _sub?.cancel();
    await _changes.close();
  }

  /// Looks at the folders again.
  Future<void> rescan() async {
    await _ready();
    await _scan();
    await _publish();
  }

  Future<LocalFolder?> inspect(String path) => _source.inspect(path);

  /// The compose name [folder] would run under.
  Future<String> composeName(LocalFolder folder) async {
    await _ready();
    return _resolve(folder, qualifier: folder.name, legacy: null, taken: {..._choices.names.values});
  }

  /// Adds a folder: to the linked project [projectId], or as a local-only one.
  Future<AppResult<void>> add(String path, {String? projectId}) async {
    await _ready();
    final folder = await _source.inspect(path);
    if (folder == null) return Err(NotFoundFailure('No folder at $path'));
    _choices.added[folder.path] = projectId;
    _choices.hidden.remove('folder:${folder.path}');
    _choices.hidden.remove('project:${projectId ?? '${Project.localIdPrefix}${folder.path}'}');
    await _save();
    await rescan();
    return const Ok(null);
  }

  /// Removes projects from the Local page. Nothing on disk or in Docker changes.
  Future<void> hideProjects(Iterable<String> ids) =>
      _change(() => _choices.hidden.addAll([for (final id in ids) 'project:$id']));

  Future<void> hideFolder(String path) => _change(() => _choices.hidden.add('folder:$path'));

  Future<void> restore(String hiddenKey) => _change(() => _choices.hidden.remove(hiddenKey));

  /// Whether Start brings this folder up.
  Future<void> setTicked(String dir, bool ticked) =>
      _change(() => ticked ? _choices.unticked.remove(dir) : _choices.unticked.add(dir));

  Future<void> _change(void Function() apply) async {
    await _ready();
    apply();
    await _save();
    await _publish();
  }

  void _listen() {
    _sub ??= _linked.watchProjects().listen((projects) async {
      _projects = projects;
      await _ready();
      await _publish();
    }, onError: _changes.addError);
  }

  Future<void> _ready() => _loaded ??= () async {
    _choices.read(await _store.read(key));
    await _scan();
  }();

  Future<void> _scan() async {
    try {
      final found = {
        for (final f in await _source.scan([..._roots(), ..._choices.added.keys])) f.path: f,
      };
      for (final path in _choices.added.keys) {
        if (found.containsKey(path)) continue;
        final f = await _source.inspect(path);
        if (f != null) found[f.path] = f;
      }
      _folders = found.values.toList()..sort((a, b) => a.path.compareTo(b.path));
      _evidence = await _source.composeEvidence();
    } on Object {
      // An unreadable folder must not hide the linked projects.
      _folders = const [];
    }
  }

  Future<void> _save() => _store.write(key, _choices.encode());

  Future<void> _publish() async {
    final linked = _projects;
    if (linked == null || _changes.isClosed) return;
    final knownNames = _choices.names.length;
    final next = _build(linked);
    _current = next;
    _changes.add(next);
    if (_choices.names.length != knownNames) await _save();
  }

  LocalSnapshot _build(List<Project> linked) {
    final claimed = <String>{};
    final taken = {..._choices.names.values};
    final ids = {for (final p in linked) p.id};

    ComposeStack stack(LocalFolder f, {required String qualifier, String? legacy, String? root}) {
      final name = _resolve(f, qualifier: qualifier, legacy: legacy, taken: taken);
      taken.add(name);
      // Save only a name Docker shows in use; a guess is worked out again.
      final evidence = _evidence;
      if (evidence != null && (evidence.byDir.containsKey(f.path) || evidence.withVolumes.contains(name))) {
        _choices.names[f.path] = name;
      }
      return ComposeStack(
        dir: f.path,
        composeFile: f.composeFile!,
        name: name,
        label: root != null && f.path.startsWith('$root/') ? f.path.substring(root.length + 1) : f.name,
      );
    }

    List<ComposeStack> apply(List<ComposeStack> stacks) => [
      for (final s in stacks)
        if (!_choices.hidden.contains('folder:${s.dir}'))
          s.copyWith(enabled: !_choices.unticked.contains(s.dir)),
    ];

    final projects = <Project>[];
    for (final p in linked) {
      final chosen = [
        for (final f in _folders)
          if (_choices.added[f.path] == p.id) f,
      ];
      final attached = [
        ...chosen,
        for (final f in _folders)
          if (!_choices.added.containsKey(f.path) &&
              chosen.any(
                (c) => c.repoRoot != null && f.repoRoot == c.repoRoot && f.path.startsWith('${c.path}/'),
              ))
            f,
      ];
      final matched = [
        for (final f in _folders)
          if (p.repo != null &&
              f.repo != null &&
              f.repo!.fullName.toLowerCase() == p.repo!.fullName.toLowerCase() &&
              !_choices.added.containsKey(f.path) &&
              !attached.contains(f))
            f,
      ];
      // Two clones of one repo: use one, or both would be started.
      final roots = {for (final f in matched) f.repoRoot ?? f.path}.toList()..sort();
      final picked = chosen
          .where((f) => f.repo != null && f.repo!.fullName.toLowerCase() == p.repo?.fullName.toLowerCase())
          .firstOrNull;
      final root =
          picked?.repoRoot ??
          roots.where((r) => r.substring(r.lastIndexOf('/') + 1) == p.id).firstOrNull ??
          roots.firstOrNull;
      final mine = [
        for (final f in matched)
          if ((f.repoRoot ?? f.path) == root) f,
        ...attached,
      ];
      claimed.addAll(mine.map((f) => f.path));
      if (mine.isEmpty) {
        projects.add(p.copyWith(stacks: apply(p.stacks)));
        continue;
      }
      projects.add(
        p.copyWith(
          localPath: root ?? attached.first.repoRoot ?? attached.first.path,
          stacks: apply([
            for (final f in mine)
              if (f.composeFile != null)
                stack(f, qualifier: p.id, legacy: f.path == f.repoRoot ? p.composeProject : null, root: root),
          ]),
        ),
      );
    }

    final localOnly = <Project>[];
    for (final MapEntry(key: path, value: projectId) in _choices.added.entries) {
      if (projectId != null && ids.contains(projectId)) continue;
      final mine = [
        for (final f in _folders)
          if (!claimed.contains(f.path) && (f.path == path || f.path.startsWith('$path/'))) f,
      ];
      if (mine.isEmpty) continue;
      claimed.addAll(mine.map((f) => f.path));
      final name = path.substring(path.lastIndexOf('/') + 1);
      localOnly.add(
        Project(
          id: '${Project.localIdPrefix}$path',
          name: name,
          localPath: path,
          stacks: apply([
            for (final f in mine)
              if (f.composeFile != null) stack(f, qualifier: name, root: path),
          ]),
        ),
      );
    }

    final names = {
      for (final p in [...projects, ...localOnly]) p.id: p.label,
    };
    return LocalSnapshot(
      projects: projects,
      localOnly: localOnly,
      hiddenProjects: {
        for (final h in _choices.hidden)
          if (h.startsWith('project:')) h.substring(8),
      },
      others: [
        for (final f in _folders)
          if (f.composeFile != null &&
              !claimed.contains(f.path) &&
              !_choices.hidden.contains('folder:${f.path}'))
            f,
      ],
      hidden: [
        for (final h in _choices.hidden)
          if (h.startsWith('folder:'))
            HiddenEntry(h, h.substring(7))
          else if (names[h.substring(8)] case final name?)
            HiddenEntry(h, name),
      ],
    );
  }

  /// Keeps whatever name the folder's containers and volumes already carry:
  /// running it under another one would start with empty volumes.
  String _resolve(
    LocalFolder f, {
    required String qualifier,
    required String? legacy,
    required Set<String> taken,
  }) {
    final saved = _choices.names[f.path];
    if (saved != null) return saved;
    final running = _evidence?.byDir[f.path];
    if (running != null) return running;
    // Earlier versions ran a repo's root folder under the repo name.
    if (legacy != null && !taken.contains(legacy) && (_evidence?.withVolumes.contains(legacy) ?? false)) {
      return legacy;
    }
    if (f.declaredName != null) return f.declaredName!;
    final folder = _normalize(f.name);
    return taken.contains(folder) ? _normalize('$qualifier-$folder') : folder;
  }

  /// What `docker compose` makes of a folder name.
  static String _normalize(String name) {
    final n = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9_-]'), '').replaceFirst(RegExp(r'^[_-]+'), '');
    return n.isEmpty ? 'project' : n;
  }
}

class _Choices {
  /// Folders the user added: the linked project id, or null for local-only.
  final added = <String, String?>{};
  final hidden = <String>{};
  final unticked = <String>{};

  /// Compose name per folder, once resolved.
  final names = <String, String>{};

  void read(String? raw) {
    if (raw == null) return;
    try {
      final j = jsonDecode(raw);
      if (j is! Map) return;
      if (j['added'] case final Map<String, dynamic> m) {
        added.addAll({for (final e in m.entries) e.key: e.value is String ? e.value as String : null});
      }
      if (j['hidden'] case final List<dynamic> l) hidden.addAll(l.whereType<String>());
      if (j['unticked'] case final List<dynamic> l) unticked.addAll(l.whereType<String>());
      if (j['names'] case final Map<String, dynamic> m) {
        names.addAll({
          for (final e in m.entries)
            if (e.value is String) e.key: e.value as String,
        });
      }
    } on FormatException {
      // An unreadable record is dropped.
    }
  }

  String encode() =>
      jsonEncode({'added': added, 'hidden': hidden.toList(), 'unticked': unticked.toList(), 'names': names});
}
