import 'package:meta/meta.dart';

/// Where a cleanup category sits on the Cleanup tab.
enum CleanupGroup {
  user('Your caches and Trash'),
  devTools('Developer tools'),
  projects('Projects'),
  system('System');

  const CleanupGroup(this.label);
  final String label;
}

/// How careful a category is.
enum CleanupRisk {
  /// Rebuildable data; ticked by default and run by auto-clean.
  safe('Safe'),

  /// Rebuildable, but worth a look first (a rebuild takes time).
  review('Review'),

  /// Runs as root after a password prompt.
  password('Password');

  const CleanupRisk(this.label);
  final String label;
}

/// How a category frees its space.
enum CleanupMethod {
  /// Delete the listed paths (or the items found under them).
  deletePaths,

  /// The children of each path, except the one with the newest version
  /// (Gradle's per-version folders).
  childrenExceptNewest,

  /// Each child of `~/.cache` is its own item; an app's folder is skipped
  /// while that app runs, and the excluded names are never touched.
  cacheChildren,

  /// Empty the Trash in the home folder and on every mounted disk.
  trash,

  /// Docker's safe prune (stopped containers, unused images, build cache).
  dockerSafe,

  /// Ignored build folders in repos that weren't touched for a while.
  staleBuildDirs,

  /// A subcommand of the root helper.
  helper,
}

/// One row on the Cleanup tab.
@immutable
class CleanupCategory {
  const CleanupCategory({
    required this.id,
    required this.group,
    required this.title,
    required this.description,
    required this.risk,
    required this.method,
    this.paths = const [],
    this.command,
    this.exclude = const [],
    this.helperSubcommand,
    this.note,
  });

  final String id;
  final CleanupGroup group;
  final String title;
  final String description;
  final CleanupRisk risk;
  final CleanupMethod method;

  /// Folders this category works in, with `~` for the home folder. They are
  /// also the only roots it may ever delete under.
  final List<String> paths;

  /// The tool's own clean command, preferred over deleting [paths] when the
  /// tool is installed (e.g. `npm cache clean --force`).
  final List<String>? command;

  /// Child names never touched ([CleanupMethod.cacheChildren]).
  final List<String> exclude;

  /// The root helper's subcommand ([CleanupMethod.helper]).
  final String? helperSubcommand;

  /// A short hint shown under the title, e.g. "re-downloads on next build".
  final String? note;

  /// Run by auto-clean: safe, and no password.
  bool get automatic => risk == CleanupRisk.safe;
}

/// Something a category would remove.
@immutable
class CleanupItem {
  const CleanupItem({required this.path, required this.bytes, this.label});
  final String path;
  final int bytes;

  /// Shown instead of the path (e.g. "nestofar · node_modules").
  final String? label;
}

/// What a category would free right now. Built by the same code that
/// cleans, so the preview and the result can't disagree.
@immutable
class CleanupEstimate {
  const CleanupEstimate({
    required this.category,
    required this.bytes,
    this.items = const [],
    this.skipReason,
    this.sizeKnown = true,
    this.skippedItems = const [],
  });
  final CleanupCategory category;
  final int bytes;
  final List<CleanupItem> items;

  /// Why nothing can be cleaned now (e.g. "Close Chrome first").
  final String? skipReason;

  /// False when the size can't be read without root.
  final bool sizeKnown;

  /// Parts left alone this time, with why (e.g. "code: running").
  final List<String> skippedItems;

  bool get canClean => skipReason == null && (bytes > 0 || !sizeKnown);
}

/// Progress while cleaning.
@immutable
class CleanupProgress {
  const CleanupProgress({required this.categoryId, required this.done, this.freed = 0});
  final String categoryId;
  final bool done;
  final int freed;
}

/// What a cleanup run did.
@immutable
class CleanupResult {
  const CleanupResult({this.freed = 0, this.freedBy = const {}, this.skipped = const {}});
  final int freed;

  /// Bytes per category id.
  final Map<String, int> freedBy;

  /// Why a category or item was left alone, per category id.
  final Map<String, String> skipped;
}

/// A big file that wasn't opened for a while.
@immutable
class LargeFile {
  const LargeFile({required this.path, required this.bytes, required this.lastOpened});
  final String path;
  final int bytes;
  final DateTime lastOpened;
}

/// Progress of a folder-size scan; [tree] is set when it is [done].
@immutable
class DiskScanProgress {
  const DiskScanProgress({required this.root, this.dirs = 0, this.tree, this.done = false, this.error});
  final String root;

  /// Folders counted so far.
  final int dirs;
  final DirNode? tree;
  final bool done;
  final String? error;
}

/// A folder and its size, with its subfolders (biggest first).
@immutable
class DirNode {
  const DirNode({required this.path, required this.bytes, this.children = const []});
  final String path;
  final int bytes;
  final List<DirNode> children;

  String get name {
    if (path == '/') return '/';
    final i = path.lastIndexOf('/');
    return i < 0 ? path : path.substring(i + 1);
  }

  /// The node at [target] under this one, or null.
  DirNode? find(String target) {
    if (target == path) return this;
    for (final c in children) {
      if (target == c.path || target.startsWith('${c.path}/')) return c.find(target);
    }
    return null;
  }
}
