import 'package:yaml/yaml.dart';

import '../models/pipelines.dart';

/// Where a repo keeps its deploy recipe, relative to the repo root
/// (docs/pipelines/deploy-contract.md).
const kDeployRecipePath = '.workpulse/deploy.yml';

/// The keys a recipe may have (docs/pipelines/deploy-recipe.schema.json).
const _knownKeys = {'version', 'checks', 'command', 'environments', 'env', 'publish'};

/// Parses the text of a `.workpulse/deploy.yml` into a [DeployRecipe].
///
/// Throws a [FormatException] whose message names [file] and the problem,
/// with the line number when the YAML itself is malformed or has a key the
/// schema doesn't know.
DeployRecipe parseDeployRecipe(String text, {String file = kDeployRecipePath}) {
  final YamlNode root;
  try {
    root = loadYamlNode(text, sourceUrl: Uri.file(file));
  } on YamlException catch (e) {
    final line = e.span?.start.line;
    throw FormatException('$file: ${line == null ? '' : 'line ${line + 1}: '}${e.message}');
  }
  if (root is YamlScalar && root.value == null) throw FormatException('$file: the file is empty');
  if (root is! YamlMap) {
    throw FormatException('$file: line ${root.span.start.line + 1}: expected keys (version, command, …)');
  }
  final json = <String, Object?>{};
  for (final MapEntry(:key, :value) in root.nodes.entries) {
    final k = (key as YamlNode).value;
    final line = key.span.start.line + 1;
    if (k is! String || !_knownKeys.contains(k)) {
      throw FormatException('$file: line $line: unknown key "$k" (use ${_knownKeys.join(', ')})');
    }
    json[k] = _plain(value);
  }
  return DeployRecipe.fromJson(json, file: file);
}

/// [node] as plain Dart lists, maps and scalars.
Object? _plain(YamlNode node) => switch (node) {
  YamlList(:final nodes) => [for (final n in nodes) _plain(n)],
  YamlMap(:final nodes) => {for (final e in nodes.entries) '${(e.key as YamlNode).value}': _plain(e.value)},
  _ => node.value,
};

/// The repo file [command] starts with (`./scripts/deploy.sh "$DEPLOY_ENV"`
/// → `scripts/deploy.sh`, also after `bash ` or `sh `); null when it starts
/// with anything else (`make deploy`, an absolute path).
String? recipeCommandFile(String command) {
  final m = RegExp(r'''^\s*(?:(?:ba)?sh\s+)?\./([^\s;&|"'<>]+)''').firstMatch(command);
  final path = m?.group(1);
  if (path == null || path.split('/').contains('..')) return null;
  return path;
}
