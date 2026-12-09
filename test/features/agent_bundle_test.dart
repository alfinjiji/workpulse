import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/features/deployments/data/agent_bundle.dart';

/// The stack uploaded to runner hosts (#51) is the app's assets: every agent source file must be
/// in it (asset directories aren't recursive, so a new source directory needs a pubspec line).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the bundle has infra/runners and every agent and core source file, nothing else', () async {
    final gz = await loadAgentBundle(rootBundle);
    expect(gz.length, lessThan(400 * 1024), reason: 'keep the shipped stack small');
    final dir = Directory.systemTemp.createTempSync('wp-bundle');
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}/b.tgz').writeAsBytesSync(gz);
    final r = await Process.run('tar', ['tzf', 'b.tgz'], workingDirectory: dir.path);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    final listed = (r.stdout as String).split('\n').where((l) => l.isNotEmpty).toSet();

    final expected = <String>{
      for (final f in [
        'Makefile',
        'compose.yml',
        'config.example.json',
        'agent.Dockerfile',
        'agent.Dockerfile.dockerignore',
        'runner.Dockerfile',
        'runner.Dockerfile.dockerignore',
        'runner-entrypoint.sh',
      ])
        'infra/runners/$f',
      'packages/workpulse_core/pubspec.yaml',
      'packages/workpulse_runner_agent/pubspec.yaml',
      'packages/workpulse_runner_agent/pubspec.lock',
      for (final root in [
        'packages/workpulse_core/lib',
        'packages/workpulse_runner_agent/lib',
        'packages/workpulse_runner_agent/bin',
      ])
        for (final f in Directory(root).listSync(recursive: true).whereType<File>())
          if (f.path.endsWith('.dart')) f.path,
    };
    expect(listed.difference(expected), isEmpty, reason: 'unexpected files in the bundle');
    expect(
      expected.difference(listed),
      isEmpty,
      reason: 'missing from the bundle: add their directories to the assets in pubspec.yaml',
    );
    expect(listed.any((f) => f.contains('.env') || f.endsWith('README.md')), isFalse);

    final x = await Process.run('tar', ['xzf', 'b.tgz'], workingDirectory: dir.path);
    expect(x.exitCode, 0);
    expect(File('${dir.path}/infra/runners/runner-entrypoint.sh').statSync().modeString(), 'rwxr-xr-x');
  });
}
