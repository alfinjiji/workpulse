import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:workpulse_core/workpulse_core.dart';

typedef ToolResult = ({int code, String out});

/// Runs a program. [onLine] gets each line of output as it arrives.
typedef ToolRunner = Future<ToolResult> Function(
  String executable,
  List<String> args, {
  String? workingDirectory,
  void Function(String line)? onLine,
});

/// A GET that returns the status and body, or null when nothing answers.
typedef HttpProbe = Future<({int status, String body})?> Function(Uri url, Map<String, String> headers);

Future<ToolResult> runCommand(
  String executable,
  List<String> args, {
  String? workingDirectory,
  void Function(String line)? onLine,
}) async {
  try {
    final process = await Process.start(executable, args, workingDirectory: workingDirectory);
    final out = StringBuffer();
    final errors = <String>[];
    Future<void> read(Stream<List<int>> stream, void Function(String) keep) =>
        stream.transform(utf8.decoder).transform(const LineSplitter()).forEach((line) {
          keep(line);
          if (line.trim().isNotEmpty) onLine?.call(line);
        });
    await Future.wait([read(process.stdout, out.writeln), read(process.stderr, errors.add)]);
    final code = await process.exitCode;
    return (code: code, out: code == 0 ? out.toString() : [...errors, out.toString()].join('\n').trim());
  } on ProcessException catch (e) {
    return (code: 127, out: '${e.executable}: ${e.message}');
  }
}

Future<({int status, String body})?> httpProbe(Uri url, Map<String, String> headers) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    final request = await client.getUrl(url);
    headers.forEach(request.headers.set);
    final response = await request.close().timeout(const Duration(seconds: 8));
    final body = await response.transform(utf8.decoder).join().timeout(const Duration(seconds: 8));
    return (status: response.statusCode, body: body);
  } on Exception {
    return null;
  } finally {
    client.close(force: true);
  }
}

/// Hosted apps as compose projects on this machine. It never runs `down`, so
/// an app's volumes and containers are never removed.
class DockerHostedAppRepo implements HostedAppRepo {
  DockerHostedAppRepo({
    required String backupRoot,
    ToolRunner run = runCommand,
    HttpProbe probe = httpProbe,
    Future<String> Function() meminfo = _readMeminfo,
    this.healthTries = 30,
    this.healthDelay = const Duration(seconds: 2),
  }) : _backupRoot = backupRoot,
       _run = run,
       _probe = probe,
       _meminfo = meminfo;

  final String _backupRoot;
  final ToolRunner _run;
  final HttpProbe _probe;
  final Future<String> Function() _meminfo;
  final int healthTries;
  final Duration healthDelay;
  final _out = StreamController<String>.broadcast();

  static Future<String> _readMeminfo() => File('/proc/meminfo').readAsString();

  @override
  Stream<String> get output => _out.stream;

  @override
  Future<AppResult<HostedAppManifest>> manifest(String folder) async {
    final file = File(p.join(folder, kHostedManifestPath));
    try {
      return HostedAppManifest.parse(await file.readAsString());
    } on FileSystemException {
      return Err(NotFoundFailure('No $kHostedManifestPath in $folder'));
    }
  }

  @override
  Future<List<HostedCheck>> check(HostedAppManifest manifest, String folder) async {
    final docker = await _run('docker', ['info', '--format', '{{.ServerVersion}}']);
    final compose = File(p.join(folder, manifest.composeFile)).existsSync();
    final available = RegExp(r'MemAvailable:\s+(\d+) kB').firstMatch(await _meminfo())?.group(1);
    final freeMb = available == null ? null : int.parse(available) ~/ 1024;
    final df = await _run('df', ['-Pk', folder]);
    final columns = df.code == 0 ? df.out.trim().split('\n').last.split(RegExp(r'\s+')) : const <String>[];
    final freeGb = columns.length > 3 ? (int.tryParse(columns[3]) ?? 0) ~/ (1024 * 1024) : null;
    return [
      docker.code == 0
          ? HostedCheck('Docker', docker.out.trim())
          : const HostedCheck('Docker', 'Not running or not allowed', HostedCheckLevel.blocked),
      HostedCheck(
        'Compose file',
        compose ? manifest.composeFile : 'Missing',
        compose ? HostedCheckLevel.ok : HostedCheckLevel.blocked,
      ),
      if (freeMb != null)
        HostedCheck(
          'Free memory',
          '$freeMb MB, needs ${manifest.minRamMb} MB',
          freeMb >= manifest.minRamMb ? HostedCheckLevel.ok : HostedCheckLevel.warning,
        ),
      if (freeGb != null)
        HostedCheck(
          'Free disk',
          '$freeGb GB, needs ${manifest.minDiskGb} GB',
          freeGb >= manifest.minDiskGb ? HostedCheckLevel.ok : HostedCheckLevel.blocked,
        ),
    ];
  }

  @override
  Future<HostedExisting> existing(HostedAppManifest manifest, String folder) async => HostedExisting(
    settings: await _readEnv(folder),
    secretFiles: {
      for (final name in [...manifest.secrets.map((s) => s.file), ...manifest.generated])
        if (_filled(File(p.join(folder, 'secrets', name)))) name,
    },
  );

  static bool _filled(File file) => file.existsSync() && file.lengthSync() > 0;

  static Future<Map<String, String>> _readEnv(String folder) async {
    final file = File(p.join(folder, '.env'));
    if (!file.existsSync()) return {};
    final values = <String, String>{};
    for (final line in await file.readAsLines()) {
      final match = RegExp(r'^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=(.*)$').firstMatch(line);
      if (match == null) continue;
      var value = match.group(2)!.trim();
      if (value.length > 1 &&
          (value.startsWith("'") && value.endsWith("'") || value.startsWith('"') && value.endsWith('"'))) {
        value = value.substring(1, value.length - 1);
      }
      values[match.group(1)!] = value;
    }
    return values;
  }

  @override
  Future<AppResult<void>> install(
    HostedAppManifest manifest,
    HostedInstall install, {
    Map<String, String> secrets = const {},
  }) async {
    final declared = {for (final s in manifest.secrets) s.file};
    if (secrets.keys.any((k) => !declared.contains(k))) {
      return const Err(UnknownFailure('A secret the app does not declare was given'));
    }
    for (final value in install.settings.values) {
      if (value.contains('\n') || value.contains("'")) {
        return const Err(UnknownFailure("Settings cannot contain line breaks or '"));
      }
    }
    try {
      await _writeFiles(manifest, install, secrets);
    } on FileSystemException catch (e) {
      return Err(UnknownFailure('Could not write ${e.path}: ${e.osError?.message ?? e.message}'));
    }
    return _compose(manifest, install, ['up', '-d', '--build', '--force-recreate']);
  }

  Future<void> _writeFiles(
    HostedAppManifest manifest,
    HostedInstall install,
    Map<String, String> secrets,
  ) async {
    final folder = install.folder;
    final dir = Directory(p.join(folder, 'secrets'));
    await dir.create(recursive: true);
    await _chmod('700', dir.path);
    final random = Random.secure();
    for (final name in manifest.generated) {
      final file = File(p.join(dir.path, name));
      // Never replaced: stored data may be encrypted with it.
      if (_filled(file)) continue;
      final value = base64.encode(List.generate(32, (_) => random.nextInt(256)));
      // A token sent in a header must not carry characters that need escaping.
      await _writePrivate(
        file,
        name == manifest.statusTokenFile ? value.replaceAll(RegExp('[=+/]'), '') : value,
      );
    }
    for (final s in manifest.secrets) {
      final file = File(p.join(dir.path, s.file));
      final value = secrets[s.file];
      if (value != null) {
        await _writePrivate(file, value.trim());
      } else if (!file.existsSync()) {
        // Compose mounts the file, so it has to exist even while empty.
        await _writePrivate(file, '');
      }
    }
    final env = await _readEnv(folder)
      ..addAll(install.settings);
    await _writePrivate(
      File(p.join(folder, '.env')),
      [for (final e in env.entries) "${e.key}='${e.value}'"].join('\n'),
    );
  }

  /// Written beside the target and renamed, private before the content goes in.
  Future<void> _writePrivate(File file, String content) async {
    final temp = File('${file.path}.tmp');
    await temp.writeAsString('');
    await _chmod('600', temp.path);
    await temp.writeAsString(content.isEmpty ? '' : '$content\n', flush: true);
    await temp.rename(file.path);
  }

  Future<void> _chmod(String mode, String path) async {
    final r = await Process.run('chmod', [mode, path]);
    if (r.exitCode != 0) throw FileSystemException('Could not restrict', path);
  }

  List<String> _base(HostedAppManifest manifest) => [
    'compose',
    '-p',
    manifest.composeProject,
    '-f',
    manifest.composeFile,
    for (final profile in manifest.profiles) ...['--profile', profile],
  ];

  Future<AppResult<void>> _compose(
    HostedAppManifest manifest,
    HostedInstall install,
    List<String> verb,
  ) async {
    _out.add('\$ docker compose -p ${manifest.composeProject} ${verb.join(' ')}');
    final r = await _run(
      'docker',
      [..._base(manifest), ...verb],
      workingDirectory: install.folder,
      onLine: _out.add,
    );
    return r.code == 0
        ? const Ok(null)
        : Err(DockerFailure(_last(r.out, 'docker compose ${verb.first} failed')));
  }

  static String _last(String text, String fallback) =>
      text.trim().split('\n').where((l) => l.trim().isNotEmpty).lastOrNull ?? fallback;

  @override
  Future<AppResult<void>> start(HostedAppManifest manifest, HostedInstall install) =>
      _compose(manifest, install, ['up', '-d']);

  @override
  Future<AppResult<void>> stop(HostedAppManifest manifest, HostedInstall install) =>
      _compose(manifest, install, ['stop']);

  @override
  Future<AppResult<void>> restart(HostedAppManifest manifest, HostedInstall install) =>
      _compose(manifest, install, ['restart']);

  @override
  Future<HostedStatus> status(HostedAppManifest manifest, HostedInstall install) async {
    final ps = await _run('docker', [
      ..._base(manifest),
      'ps',
      '-a',
      '--format',
      'json',
    ], workingDirectory: install.folder);
    if (ps.code != 0) {
      return HostedStatus(state: HostedState.stopped, problem: _last(ps.out, 'Docker did not answer'));
    }
    final services = <Map<String, dynamic>>[];
    for (final line in ps.out.split('\n').where((l) => l.trim().isNotEmpty)) {
      try {
        // Newer compose prints one object per line, older ones a single array.
        final json = jsonDecode(line);
        services.addAll(json is List ? json.cast() : [json as Map<String, dynamic>]);
      } on FormatException {
        continue;
      }
    }
    final running = services.where((s) => s['State'] == 'running').length;
    if (running == 0) return const HostedStatus(state: HostedState.stopped);
    final down = [
      for (final s in services)
        if (s['State'] != 'running' || s['Health'] == 'unhealthy') '${s['Service']}',
    ];
    final starting = services.any((s) => s['Health'] == 'starting');

    final local = Uri.parse('http://127.0.0.1:${manifest.port}');
    final healthy = (await _probe(local.resolve(manifest.healthPath), const {}))?.status == 200;
    int? pending;
    String? account;
    String? problem = down.isEmpty ? null : 'Not healthy: ${down.join(', ')}';
    final tokenFile = manifest.statusTokenFile;
    if (manifest.statusPath case final path? when tokenFile != null) {
      final file = File(p.join(install.folder, 'secrets', tokenFile));
      if (file.existsSync()) {
        final r = await _probe(local.resolve(path), {
          'authorization': 'Bearer ${file.readAsStringSync().trim()}',
        });
        if (r != null && r.status == 200) {
          try {
            final json = jsonDecode(r.body) as Map<String, dynamic>;
            pending = json['pendingApprovals'] as int?;
            account = (json['instagram'] as Map?)?['username'] as String?;
            if (json['health'] != 'ok') problem ??= 'The app reports: ${json['health']}';
          } on Object {
            problem ??= 'The status page was not understood';
          }
        }
      }
    }
    bool? reachable;
    final public = Uri.tryParse(install.settings[manifest.publicUrlSetting] ?? '');
    if (public != null && public.scheme == 'https') {
      reachable = (await _probe(public.resolve(manifest.healthPath), const {}))?.status == 200;
    }
    return HostedStatus(
      state: starting
          ? HostedState.starting
          : down.isEmpty && healthy
          ? HostedState.running
          : HostedState.degraded,
      publicReachable: reachable,
      pendingApprovals: pending,
      account: account,
      problem: problem ?? (healthy || starting ? null : 'The app does not answer on this machine'),
    );
  }

  @override
  Future<AppResult<void>> update(HostedAppManifest manifest, HostedInstall install) async {
    final folder = install.folder;
    Future<ToolResult> git(List<String> args) => _run('git', args, workingDirectory: folder);

    // Only a clean checkout can be put back exactly as it was.
    final changes = await git(['status', '--porcelain', '--untracked-files=no']);
    if (changes.code != 0) return const Err(UnknownFailure('The app folder is not a git checkout'));
    if (changes.out.trim().isNotEmpty) {
      return const Err(UnknownFailure('The app folder has local changes. Commit or undo them first.'));
    }
    final head = await git(['rev-parse', 'HEAD']);
    if (head.code != 0) return const Err(UnknownFailure('Could not read the current version'));
    final before = head.out.trim();

    final config = await _run('docker', [
      ..._base(manifest),
      'config',
      '--format',
      'json',
    ], workingDirectory: folder);
    final List<String> volumes;
    final List<String> services;
    final List<String> images;
    try {
      final json = jsonDecode(config.out) as Map<String, dynamic>;
      final all = (json['services'] as Map<String, dynamic>);
      services = all.keys.toList();
      images = {for (final s in all.values) (s as Map)['image'] as String?}.nonNulls.toList();
      volumes = [for (final v in (json['volumes'] as Map? ?? {}).values) (v as Map)['name'] as String];
    } on Object {
      return const Err(DockerFailure('Could not read the compose configuration'));
    }

    // Keep the running images under a second name, so no build can lose them.
    for (final image in images) {
      await _run('docker', ['tag', image, _previous(image)]);
    }

    if (await _compose(manifest, install, ['stop']) case Err(:final error)) return Err(error);
    final backup = Directory(
      p.join(_backupRoot, manifest.id, DateTime.now().millisecondsSinceEpoch.toString()),
    );
    try {
      await backup.create(recursive: true);
      await _chmod('700', backup.path);
    } on FileSystemException {
      await start(manifest, install);
      return const Err(UnknownFailure('Could not create the backup folder'));
    }
    for (final volume in volumes) {
      if (!await _archive(volume, backup.path, restore: false)) {
        await start(manifest, install);
        return const Err(DockerFailure('The data could not be backed up, so nothing was changed'));
      }
    }

    final failed = await _build(manifest, install, git, services);
    if (failed == null) {
      await _prune(Directory(p.join(_backupRoot, manifest.id)));
      return const Ok(null);
    }

    _out.add('Update failed: $failed. Putting the previous version back.');
    await _compose(manifest, install, ['stop']);
    var restored = (await git(['reset', '--keep', before])).code == 0;
    for (final image in images) {
      await _run('docker', ['tag', _previous(image), image]);
    }
    for (final volume in volumes) {
      restored = await _archive(volume, backup.path, restore: true) && restored;
    }
    // Recreated from the old images without building.
    final up = await _compose(manifest, install, ['up', '-d', '--no-build', '--force-recreate']);
    return Err(
      UnknownFailure(
        restored && up is Ok
            ? 'The update failed and the previous version is running again: $failed'
            : 'The update failed and could not be fully undone. The data backup is in ${backup.path}. $failed',
      ),
    );
  }

  /// Returns why it failed, or null. Services in `startLast` stay stopped until
  /// the rest has proved healthy.
  Future<String?> _build(
    HostedAppManifest manifest,
    HostedInstall install,
    Future<ToolResult> Function(List<String>) git,
    List<String> services,
  ) async {
    final pull = await git(['pull', '--ff-only']);
    if (pull.code != 0) return _last(pull.out, 'git pull failed');
    if (await _compose(manifest, install, ['build', '--pull']) case Err(:final error)) return error.message;
    final first = services.where((s) => !manifest.startLast.contains(s)).toList();
    if (await _compose(manifest, install, ['up', '-d', '--force-recreate', ...first]) case Err(
      :final error,
    )) {
      return error.message;
    }
    final url = Uri.parse('http://127.0.0.1:${manifest.port}').resolve(manifest.healthPath);
    var healthy = false;
    for (var i = 0; i < healthTries && !healthy; i++) {
      healthy = (await _probe(url, const {}))?.status == 200;
      if (!healthy) await Future<void>.delayed(healthDelay);
    }
    if (!healthy) return 'the new version did not become healthy';
    if (await _compose(manifest, install, ['up', '-d']) case Err(:final error)) return error.message;
    return null;
  }

  static String _previous(String image) {
    final colon = image.lastIndexOf(':');
    return colon > image.lastIndexOf('/') ? '$image-previous' : '$image:previous';
  }

  Future<bool> _archive(String volume, String dir, {required bool restore}) async {
    final file = '$volume.tar.gz';
    final r = await _run('docker', [
      'run',
      '--rm',
      '--network',
      'none',
      '-v',
      '$volume:/data${restore ? '' : ':ro'}',
      '-v',
      '$dir:/backup${restore ? ':ro' : ''}',
      'alpine:3',
      'sh',
      '-c',
      restore
          // Check the archive reads before clearing anything.
          ? 'tar tzf /backup/$file >/dev/null && find /data -mindepth 1 -delete && tar xzf /backup/$file -C /data'
          : 'tar czf /backup/$file -C /data . && tar tzf /backup/$file >/dev/null',
    ], onLine: _out.add);
    return r.code == 0;
  }

  /// The last three backups are kept.
  static Future<void> _prune(Directory dir) async {
    final old = dir.listSync().whereType<Directory>().toList()..sort((a, b) => b.path.compareTo(a.path));
    for (final d in old.skip(3)) {
      try {
        await d.delete(recursive: true);
      } on FileSystemException {
        // Files made by the container may belong to another user; leave them.
      }
    }
  }
}
