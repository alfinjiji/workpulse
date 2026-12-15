import 'package:meta/meta.dart';

import '../models/cleanup.dart';

/// One line of `/proc/self/mounts`.
@immutable
class MountEntry {
  const MountEntry({required this.device, required this.mount, required this.fstype});
  final String device;
  final String mount;
  final String fstype;
}

/// Filesystems that hold files people store (others are virtual, read-only
/// images or network shares).
const kLocalFilesystems = {
  'ext2', 'ext3', 'ext4', 'xfs', 'btrfs', 'f2fs', 'vfat', 'exfat', 'ntfs', 'ntfs3', //
  'fuseblk', 'zfs', 'jfs', 'reiserfs', 'hfsplus', 'bcachefs',
};

/// Network and FUSE filesystems: never scanned and never cleaned.
bool isRemoteOrFuse(String fstype) =>
    fstype.startsWith('fuse.') ||
    const {
      'nfs',
      'nfs4',
      'cifs',
      'smb3',
      'smbfs',
      'sshfs',
      '9p',
      'afs',
      'ceph',
      'glusterfs',
      'davfs',
    }.contains(fstype);

String _unescape(String s) =>
    s.replaceAllMapped(RegExp(r'\\([0-7]{3})'), (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 8)));

/// The real disks in `/proc/self/mounts`: local filesystems only, without
/// snap and loop images, and each device once (btrfs subvolumes and bind
/// mounts show the same space again). The shortest mount point is kept.
List<MountEntry> parseMounts(String text) {
  final byDevice = <String, MountEntry>{};
  for (final line in text.split('\n')) {
    final cols = line.trim().split(RegExp(r'\s+'));
    if (cols.length < 3) continue;
    final device = _unescape(cols[0]), mount = _unescape(cols[1]), fstype = cols[2];
    if (!kLocalFilesystems.contains(fstype)) continue;
    final image =
        device.startsWith('/dev/loop') || mount.startsWith('/snap/') || mount.startsWith('/var/snap/');
    if (image) continue;
    if (mount.startsWith('/boot/efi') || mount == '/efi') continue;
    final prev = byDevice[device];
    if (prev == null || mount.length < prev.mount.length) {
      byDevice[device] = MountEntry(device: device, mount: mount, fstype: fstype);
    }
  }
  return byDevice.values.toList()..sort((a, b) => a.mount.compareTo(b.mount));
}

/// Builds the folder tree from `du -B1` output (`<bytes>\t<path>` per
/// folder, children before parents) as lines arrive.
class DuTreeBuilder {
  DuTreeBuilder(String root) : root = _trimSlash(root);
  final String root;
  final _sizes = <String, int>{};

  int get count => _sizes.length;

  static String _trimSlash(String p) => p.length > 1 && p.endsWith('/') ? p.substring(0, p.length - 1) : p;

  /// Adds one line; lines that don't parse are ignored.
  void add(String line) {
    final tab = line.indexOf('\t');
    if (tab <= 0) return;
    final bytes = int.tryParse(line.substring(0, tab).trim());
    if (bytes == null) return;
    _sizes[_trimSlash(line.substring(tab + 1))] = bytes;
  }

  /// The tree, children biggest first. Folders [du] couldn't read are
  /// simply missing.
  DirNode build() {
    final children = <String, List<String>>{};
    for (final path in _sizes.keys) {
      if (path == root) continue;
      final i = path.lastIndexOf('/');
      final parent = i <= 0 ? '/' : path.substring(0, i);
      (children[parent] ??= []).add(path);
    }
    DirNode node(String path) {
      final kids = [for (final c in children[path] ?? const <String>[]) node(c)]
        ..sort((a, b) => b.bytes.compareTo(a.bytes));
      return DirNode(path: path, bytes: _sizes[path] ?? kids.fold(0, (a, b) => a + b.bytes), children: kids);
    }

    return node(root);
  }
}

/// Folders a stale-project cleanup may remove when git ignores them.
const kBuildDirNames = {'node_modules', 'build', '.dart_tool', 'target'};
