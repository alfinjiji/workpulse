import 'dart:convert';

import 'package:meta/meta.dart';

import '../failures.dart';
import '../result.dart';

/// Where a hosted app keeps its manifest, at the root of its folder.
const kHostedManifestPath = 'workpulse.app.json';

/// A value the user types; written to the app's `.env`.
@immutable
class HostedSetting {
  const HostedSetting({required this.key, required this.label, this.hint});
  final String key;
  final String label;
  final String? hint;
}

/// A secret the user picks from the vault; written to `secrets/<file>`.
@immutable
class HostedSecret {
  const HostedSecret({required this.file, required this.label});
  final String file;
  final String label;
}

/// How a hosted app is described, so WorkPulse can install it without knowing
/// it. Names and paths are checked here: an adapter writes to them.
@immutable
class HostedAppManifest {
  const HostedAppManifest({
    required this.id,
    required this.name,
    required this.composeProject,
    required this.composeFile,
    required this.port,
    this.description = '',
    this.profiles = const [],
    this.healthPath = '/healthz',
    this.statusPath,
    this.statusTokenFile,
    this.publicUrlSetting,
    this.approvalsPath,
    this.minRamMb = 0,
    this.minDiskGb = 0,
    this.settings = const [],
    this.secrets = const [],
    this.generated = const [],
    this.startLast = const [],
  });

  final String id;
  final String name;
  final String description;

  /// The `docker compose -p` name. Switching and "Stop others" leave it alone.
  final String composeProject;

  /// Relative to the app's folder.
  final String composeFile;
  final List<String> profiles;

  /// Port on 127.0.0.1 that serves [healthPath] and [statusPath].
  final int port;
  final String healthPath;
  final String? statusPath;

  /// File in `secrets/` holding the bearer token for [statusPath].
  final String? statusTokenFile;

  /// The setting that holds the app's public address.
  final String? publicUrlSetting;
  final String? approvalsPath;
  final int minRamMb;
  final int minDiskGb;
  final List<HostedSetting> settings;
  final List<HostedSecret> secrets;

  /// Files in `secrets/` holding 32 random bytes in base64, created once and
  /// never replaced: stored data may be encrypted with them.
  final List<String> generated;

  /// Services that act on the outside world, such as a publishing worker. An
  /// update starts them only after the rest is healthy, so a rolled-back
  /// version can never have done something the restored data does not know.
  final List<String> startLast;

  static final _name = RegExp(r'^[a-z0-9][a-z0-9_-]*$');
  static final _envKey = RegExp(r'^[A-Z][A-Z0-9_]*$');
  static final _fileName = RegExp(r'^[a-z0-9][a-z0-9_.-]*$');

  static AppResult<HostedAppManifest> parse(String source) {
    Err<HostedAppManifest, AppFailure> bad(String why) => Err(UnknownFailure('$kHostedManifestPath: $why'));
    try {
      final j = jsonDecode(source) as Map<String, dynamic>;
      String text(String key) {
        final v = j[key];
        if (v is! String || v.isEmpty) throw FormatException('"$key" is missing');
        return v;
      }

      List<Map<String, dynamic>> objects(String key) => [
        ...(j[key] as List? ?? []).cast<Map<String, dynamic>>(),
      ];
      List<String> strings(String key) => [...(j[key] as List? ?? []).cast<String>()];

      final manifest = HostedAppManifest(
        id: text('id'),
        name: text('name'),
        description: j['description'] as String? ?? '',
        composeProject: text('composeProject'),
        composeFile: text('composeFile'),
        profiles: strings('profiles'),
        port: j['port'] as int,
        healthPath: j['healthPath'] as String? ?? '/healthz',
        statusPath: j['statusPath'] as String?,
        statusTokenFile: j['statusTokenFile'] as String?,
        publicUrlSetting: j['publicUrlSetting'] as String?,
        approvalsPath: j['approvalsPath'] as String?,
        minRamMb: j['minRamMb'] as int? ?? 0,
        minDiskGb: j['minDiskGb'] as int? ?? 0,
        settings: [
          for (final s in objects('settings'))
            HostedSetting(key: s['key'] as String, label: s['label'] as String, hint: s['hint'] as String?),
        ],
        secrets: [
          for (final s in objects('secrets'))
            HostedSecret(file: s['file'] as String, label: s['label'] as String),
        ],
        generated: strings('generated'),
        startLast: strings('startLast'),
      );

      for (final n in [manifest.id, manifest.composeProject, ...manifest.profiles, ...manifest.startLast]) {
        if (!_name.hasMatch(n)) return bad('"$n" is not a valid name');
      }
      for (final s in manifest.settings) {
        if (!_envKey.hasMatch(s.key)) return bad('"${s.key}" is not a valid setting name');
      }
      final files = [
        ...manifest.secrets.map((s) => s.file),
        ...manifest.generated,
        ?manifest.statusTokenFile,
      ];
      for (final f in files) {
        if (!_fileName.hasMatch(f)) return bad('"$f" is not a plain file name');
      }
      final path = manifest.composeFile;
      if (path.startsWith('/') || path.split('/').contains('..')) {
        return bad('"composeFile" must stay in the folder');
      }
      if (manifest.port < 1 || manifest.port > 65535) return bad('"port" is out of range');
      for (final p in [manifest.healthPath, ?manifest.statusPath, ?manifest.approvalsPath]) {
        if (!p.startsWith('/')) return bad('"$p" must start with /');
      }
      return Ok(manifest);
    } on FormatException catch (e) {
      return bad(e.message);
    } on TypeError {
      return bad('a value has the wrong type');
    }
  }
}
