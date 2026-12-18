import 'dart:convert';

import '../models/pipelines.dart';
import 'host_manage.dart' show shQuote;

/// The image a direct host deploy runs in: the runner image `wp-agent`
/// builds on every runner host (infra/runners/runner.Dockerfile).
const kHostDeployImage = 'workpulse-runner:22.04';

/// Where direct deploys unpack on the host, under the SSH user's home.
const kHostDeployRoot = '.cache/workpulse-deploy';

/// Marks a check's start in a direct deploy's output: `::wp-check::<name>`.
const kCheckMarker = '::wp-check::';

/// Marks a failed check: `::wp-check-failed::<name>`.
const kCheckFailedMarker = '::wp-check-failed::';

/// Marks the deploy command's start.
const kDeployMarker = '::wp-deploy::';

/// A bash file that exports [secrets] (sourced inside the container, so the
/// values never appear in a command line).
String secretsScript(Map<String, String> secrets) => [
  for (final MapEntry(:key, :value) in secrets.entries)
    if (DeployRecipe.envNamePattern.hasMatch(key)) 'export $key=${shQuote(value)}',
  '',
].join('\n');

/// The script run inside the container from the checked-out repo: each of
/// [checks] (when [runChecks]), stopping at the first that fails, then
/// [command]. Exit code: the failing step's.
String containerScript({
  required List<RecipeCheck> checks,
  required String command,
  required bool runChecks,
}) {
  final b = StringBuffer()
    ..writeln('set -o pipefail')
    ..writeln('set -a; . /run/wp/secrets.sh; set +a')
    ..writeln('rm -f /run/wp/secrets.sh 2>/dev/null || true');
  if (runChecks) {
    for (final c in checks) {
      b
        ..writeln('echo ${shQuote('$kCheckMarker${c.name}')}')
        ..writeln(
          'bash -c ${shQuote(c.run)} || { code=\$?; echo ${shQuote('$kCheckFailedMarker${c.name}')}; exit \$code; }',
        );
    }
  }
  b
    ..writeln('echo ${shQuote(kDeployMarker)}')
    ..writeln('exec bash -c ${shQuote(command)}');
  return b.toString();
}

/// What a direct host deploy sends on stdin ([hostDeployCommand] reads it):
/// the length of the secrets file on one line, the file, then the tar of
/// the commit. Secrets never go on a command line.
List<int> hostDeployStdin(Map<String, String> secrets, List<int> tar) {
  final file = utf8.encode(secretsScript(secrets));
  return [...utf8.encode('${file.length}\n'), ...file, ...tar];
}

/// The SSH command that reads [hostDeployStdin] into a fresh directory under
/// [kHostDeployRoot] (secrets in a 0600 file, the commit unpacked), runs
/// [script] in a throwaway [image] container with the repo mounted at
/// `/work`, and removes the directory again, whatever happened.
String hostDeployCommand({
  required String id,
  required String script,
  required Map<String, String> env,
  String image = kHostDeployImage,
}) {
  final dir = '\$HOME/$kHostDeployRoot/$id';
  final envArgs = [for (final MapEntry(:key, :value) in env.entries) '-e ${shQuote('$key=$value')}']
      .join(' ');
  return [
    'set -e',
    'umask 077',
    'd="$dir"',
    r'mkdir -p "$d/src" "$d/run"',
    r'''trap 'rm -rf "$d"' EXIT''',
    r'IFS= read -r n',
    r'head -c "$n" > "$d/run/secrets.sh"',
    r'tar -x -C "$d/src"',
    'printf %s ${shQuote(script)} > "\$d/run/script.sh"',
    // Its own label: the runner agent sweeps containers labelled workpulse.agent=1.
    'docker run --rm --name ${shQuote('wp-deploy-$id')} --label workpulse.deploy=1 --user "\$(id -u):\$(id -g)" '
        '-v "\$d/src:/work" -v "\$d/run:/run/wp" -w /work -e HOME=/tmp $envArgs --entrypoint bash ${shQuote(image)} '
        '/run/wp/script.sh 2>&1',
  ].join('\n');
}

/// The outcome of a direct host deploy from its output: which check
/// failed, or whether the deploy command started.
({String? failedCheck, bool deployStarted, List<String> passedChecks}) readHostDeployOutput(
  Iterable<String> lines,
) {
  String? current;
  String? failed;
  final passed = <String>[];
  var deploy = false;
  for (final l in lines) {
    if (l.startsWith(kCheckFailedMarker)) {
      failed = l.substring(kCheckFailedMarker.length);
      current = null;
    } else if (l.startsWith(kCheckMarker)) {
      if (current != null) passed.add(current);
      current = l.substring(kCheckMarker.length);
    } else if (l.startsWith(kDeployMarker)) {
      if (current != null) passed.add(current);
      current = null;
      deploy = true;
    }
  }
  return (failedCheck: failed, deployStarted: deploy, passedChecks: passed);
}
