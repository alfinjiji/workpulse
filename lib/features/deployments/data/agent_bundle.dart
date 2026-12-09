import 'dart:io';

import 'package:flutter/services.dart';
import 'package:workpulse_core/workpulse_core.dart';

/// Where the stack's files are among the app's assets (see pubspec.yaml), laid out like the repo so
/// infra/runners/Makefile finds the agent's sources at `../../packages`.
const kAgentBundleRoots = ['infra/runners/', 'packages/workpulse_core/', 'packages/workpulse_runner_agent/'];

/// The runner host stack WorkPulse uploads to install or update wp-agent: `infra/runners` (compose
/// file, Makefile, Dockerfiles with digest-pinned base images) plus the agent's Dart sources, as a
/// gzipped tarball. Built from the app's assets, so it always matches [kAgentVersion]. Shell
/// scripts get mode 0755.
Future<List<int>> loadAgentBundle([AssetBundle? bundle]) async {
  final assets = bundle ?? rootBundle;
  final manifest = await AssetManifest.loadFromAssetBundle(assets);
  final keys = manifest.listAssets().where((k) => kAgentBundleRoots.any(k.startsWith)).toList()..sort();
  if (!keys.contains('infra/runners/Makefile') ||
      !keys.contains('packages/workpulse_runner_agent/bin/wp_agent.dart')) {
    throw StateError('This build has no wp-agent stack (infra/runners assets are missing)');
  }
  return GZipCodec(level: 9).encode(
    buildTar([
      for (final k in keys)
        TarEntry(k, (await assets.load(k)).buffer.asUint8List(), mode: k.endsWith('.sh') ? 493 : 420),
    ]),
  );
}
