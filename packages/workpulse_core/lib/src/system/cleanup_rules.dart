import '../models/cleanup.dart';

/// Every cleanup the Cleanup tab offers (large files have their own dialog).
/// Paths use `~` for the home folder; they are also each category's only
/// allowed roots.
const List<CleanupCategory> cleanupCatalog = [
  CleanupCategory(
    id: 'thumbnails',
    group: CleanupGroup.user,
    title: 'Thumbnails',
    description: 'Picture previews made by the file manager',
    risk: CleanupRisk.safe,
    method: CleanupMethod.deletePaths,
    paths: ['~/.cache/thumbnails'],
  ),
  CleanupCategory(
    id: 'trash',
    group: CleanupGroup.user,
    title: 'Trash',
    description: 'Files you already deleted, here and on other disks',
    risk: CleanupRisk.safe,
    method: CleanupMethod.trash,
    paths: ['~/.local/share/Trash'],
  ),
  CleanupCategory(
    id: 'app-caches',
    group: CleanupGroup.user,
    title: 'App caches',
    description: '~/.cache, one folder per app; skipped while that app runs',
    risk: CleanupRisk.safe,
    method: CleanupMethod.cacheChildren,
    paths: ['~/.cache'],
    // Browsers are never touched (profiles live next to caches); the rest
    // belong to their own rows.
    exclude: [
      'thumbnails', 'google-chrome', 'chromium', 'mozilla', 'BraveSoftware', 'microsoft-edge', //
      'vivaldi', 'opera', 'pip', 'go-build', 'yarn', 'workpulse', 'fontconfig', 'keyring',
      'gnome-software', 'flatpak', 'dconf', 'ibus', 'mesa_shader_cache_db',
    ],
  ),
  CleanupCategory(
    id: 'npm',
    group: CleanupGroup.devTools,
    title: 'npm cache',
    description: '~/.npm/_cacache',
    risk: CleanupRisk.safe,
    method: CleanupMethod.deletePaths,
    paths: ['~/.npm/_cacache'],
    command: ['npm', 'cache', 'clean', '--force'],
    note: 're-downloads on next install',
  ),
  CleanupCategory(
    id: 'yarn',
    group: CleanupGroup.devTools,
    title: 'Yarn cache',
    description: '~/.cache/yarn',
    risk: CleanupRisk.safe,
    method: CleanupMethod.deletePaths,
    paths: ['~/.cache/yarn'],
    note: 're-downloads on next install',
  ),
  CleanupCategory(
    id: 'pnpm',
    group: CleanupGroup.devTools,
    title: 'pnpm store (unused packages)',
    description: '~/.local/share/pnpm/store',
    risk: CleanupRisk.safe,
    method: CleanupMethod.deletePaths,
    paths: ['~/.local/share/pnpm/store'],
    command: ['pnpm', 'store', 'prune'],
    note: 'only packages no project links to; without pnpm the whole store',
  ),
  CleanupCategory(
    id: 'pip',
    group: CleanupGroup.devTools,
    title: 'pip cache',
    description: '~/.cache/pip',
    risk: CleanupRisk.safe,
    method: CleanupMethod.deletePaths,
    paths: ['~/.cache/pip'],
    note: 're-downloads on next install',
  ),
  CleanupCategory(
    id: 'go-build',
    group: CleanupGroup.devTools,
    title: 'Go build cache',
    description: '~/.cache/go-build',
    risk: CleanupRisk.safe,
    method: CleanupMethod.deletePaths,
    paths: ['~/.cache/go-build'],
    command: ['go', 'clean', '-cache'],
    note: 'next build is slower',
  ),
  CleanupCategory(
    id: 'gradle',
    group: CleanupGroup.devTools,
    title: 'Old Gradle versions',
    description: '~/.gradle caches and daemons of versions other than the newest',
    risk: CleanupRisk.safe,
    method: CleanupMethod.childrenExceptNewest,
    paths: ['~/.gradle/caches', '~/.gradle/daemon', '~/.gradle/wrapper/dists'],
  ),
  CleanupCategory(
    id: 'cargo',
    group: CleanupGroup.devTools,
    title: 'Cargo registry cache',
    description: '~/.cargo/registry/cache and src',
    risk: CleanupRisk.safe,
    method: CleanupMethod.deletePaths,
    paths: ['~/.cargo/registry/cache', '~/.cargo/registry/src'],
    note: 're-downloads on next build',
  ),
  CleanupCategory(
    id: 'pub',
    group: CleanupGroup.devTools,
    title: 'Dart & Flutter package cache',
    description: '~/.pub-cache/hosted',
    risk: CleanupRisk.review,
    method: CleanupMethod.deletePaths,
    paths: ['~/.pub-cache/hosted'],
    note: 'every project runs pub get again; offline builds break until then',
  ),
  CleanupCategory(
    id: 'docker',
    group: CleanupGroup.devTools,
    title: 'Docker: stopped containers, unused images, build cache',
    description: 'Volumes are never included; review them on the Storage tab',
    risk: CleanupRisk.safe,
    method: CleanupMethod.dockerSafe,
  ),
  CleanupCategory(
    id: 'stale-builds',
    group: CleanupGroup.projects,
    title: 'Build folders of idle projects',
    description:
        'node_modules, build, .dart_tool, target that git ignores, in workspace repos left alone for a while',
    risk: CleanupRisk.review,
    method: CleanupMethod.staleBuildDirs,
    note: 'rebuilt on the next install or build',
  ),
  CleanupCategory(
    id: 'apt',
    group: CleanupGroup.system,
    title: 'Downloaded system packages',
    description: '/var/cache/apt/archives',
    risk: CleanupRisk.password,
    method: CleanupMethod.helper,
    paths: ['/var/cache/apt/archives'],
    helperSubcommand: 'apt-clean',
  ),
  CleanupCategory(
    id: 'journal',
    group: CleanupGroup.system,
    title: 'System logs over the size limit',
    description: 'journald, trimmed to the limit set in Settings',
    risk: CleanupRisk.password,
    method: CleanupMethod.helper,
    paths: ['/var/log/journal'],
    helperSubcommand: 'journal-vacuum',
  ),
  CleanupCategory(
    id: 'snap',
    group: CleanupGroup.system,
    title: 'Old snap revisions',
    description: 'Disabled revisions kept after snap updates',
    risk: CleanupRisk.password,
    method: CleanupMethod.helper,
    paths: ['/var/lib/snapd/snaps'],
    helperSubcommand: 'snap-prune',
  ),
  CleanupCategory(
    id: 'autoremove',
    group: CleanupGroup.system,
    title: 'Old kernels and unused packages',
    description: 'apt autoremove --purge',
    risk: CleanupRisk.password,
    method: CleanupMethod.helper,
    helperSubcommand: 'autoremove',
    note: 'the running kernel is always kept',
  ),
];

CleanupCategory? cleanupCategory(String id) {
  for (final c in cleanupCatalog) {
    if (c.id == id) return c;
  }
  return null;
}

/// `~/x` → `<home>/x`.
String expandHome(String path, String home) {
  if (path == '~') return home;
  if (path.startsWith('~/')) return '$home${path.substring(1)}';
  return path;
}

/// A POSIX path without `.`, `..`, doubled or trailing slashes. `..` above
/// the root stays at the root.
String normalizePath(String path) {
  final abs = path.startsWith('/');
  final out = <String>[];
  for (final part in path.split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (out.isNotEmpty && out.last != '..') {
        out.removeLast();
      } else if (!abs) {
        out.add('..');
      }
      continue;
    }
    out.add(part);
  }
  final s = out.join('/');
  return abs ? '/$s' : (s.isEmpty ? '.' : s);
}

/// True when [path] is [root] or inside it.
bool isWithin(String root, String path) {
  final r = normalizePath(root), p = normalizePath(path);
  return p == r || p.startsWith(r == '/' ? '/' : '$r/');
}

/// Folders that no cleanup may remove or reach into, for [home].
/// [extra] adds app folders (WorkPulse's data and vault).
List<String> protectedPaths(String home, {List<String> extra = const []}) => [
  for (final p in const [
    '~/.ssh',
    '~/.gnupg',
    '~/.local/share/keyrings',
    '~/.password-store',
    '~/.config',
    '~/.mozilla',
    '~/.thunderbird',
  ])
    expandHome(p, home),
  ...extra,
];

/// Whether [resolved] (a real path: symlinks already resolved) may be
/// deleted by a category whose allowed roots are [allowedRoots]:
/// - inside one of the roots, and not a root's parent;
/// - not the home folder, `/`, or anything a [protectedRoots] entry covers
///   or contains;
/// - no `.git` folder on the way.
/// Returns null when it may, else the reason it may not.
String? unsafeReason(
  String resolved, {
  required List<String> allowedRoots,
  required String home,
  List<String> protectedRoots = const [],
}) {
  final p = normalizePath(resolved);
  if (!p.startsWith('/')) return 'not an absolute path';
  if (p == '/' || p == normalizePath(home)) return 'the home folder or /';
  if (p.split('/').contains('.git')) return 'inside a git folder';
  for (final prot in protectedRoots) {
    if (isWithin(prot, p) || isWithin(p, prot)) return 'protected: $prot';
  }
  if (!allowedRoots.any((r) => isWithin(r, p))) return 'outside the allowed folders';
  return null;
}

/// The children of a versioned folder (Gradle: `8.5`, `8.10.2`, `transforms-3`)
/// to remove: every version-named one except the newest. Names that aren't
/// versions are kept.
List<String> olderVersions(List<String> names) {
  final versions = names.where((n) => RegExp(r'^\d+(\.\d+)*(-[\w.]+)?$').hasMatch(n)).toList();
  if (versions.length < 2) return const [];
  int cmp(String a, String b) {
    List<int> parts(String v) => v.split('-').first.split('.').map((x) => int.tryParse(x) ?? 0).toList();
    final pa = parts(a), pb = parts(b);
    for (var i = 0; i < pa.length || i < pb.length; i++) {
      final x = i < pa.length ? pa[i] : 0, y = i < pb.length ? pb[i] : 0;
      if (x != y) return x.compareTo(y);
    }
    return a.compareTo(b);
  }

  versions.sort(cmp);
  return versions.sublist(0, versions.length - 1);
}

/// Gradle wrapper dists are named `gradle-8.5-bin`; returns the old ones.
List<String> olderWrapperDists(List<String> names) {
  final byVersion = <String, String>{};
  for (final n in names) {
    final m = RegExp(r'^gradle-(\d+(?:\.\d+)*)-(?:bin|all)$').firstMatch(n);
    if (m != null) byVersion[m.group(1)!] = n;
  }
  final old = olderVersions(byVersion.keys.toList()).toSet();
  return [
    for (final e in byVersion.entries)
      if (old.contains(e.key)) e.value,
  ];
}

/// Whether a project folder counts as idle: last touched (newest commit or
/// file change the caller found) at least [days] before [now].
bool isStale(DateTime lastTouched, DateTime now, int days) => now.difference(lastTouched).inDays >= days;

/// Which app a `~/.cache/<name>` folder belongs to, for the "skip while it
/// runs" check: the process names that count as that app running.
Set<String> appProcessNames(String cacheName) {
  final n = cacheName.toLowerCase();
  const known = {
    'code': {'code', 'code-oss'},
    'spotify': {'spotify'},
    'slack': {'slack'},
    'discord': {'discord'},
    'jetbrains': {'idea', 'pycharm', 'webstorm', 'goland', 'clion', 'rider', 'studio', 'java'},
    'google': {'studio', 'java'},
    'thunderbird': {'thunderbird'},
    'evolution': {'evolution'},
    'tracker3': {'tracker-miner-f', 'tracker-miner-fs-3'},
    'gnome-software': {'gnome-software'},
  };
  return known[n] ?? {n};
}
