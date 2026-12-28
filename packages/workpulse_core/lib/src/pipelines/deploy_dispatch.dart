import 'package:yaml/yaml.dart';

import '../models/vault.dart';
import '../failures.dart';
import '../result.dart';

/// How to start a repo's deploy workflow with `workflow_dispatch`: the ref
/// GitHub reads the workflow file from, and the inputs it accepts.
///
/// The deploy contract (docs/pipelines/deploy-contract.md) has `environment`
/// and `ref` inputs, but plenty of repos keep a hand-written `deploy.yml`
/// that takes neither. GitHub rejects a dispatch with an input the workflow
/// doesn't declare (422 "Unexpected inputs provided"), so WorkPulse sends
/// only what the workflow declares:
///
/// - `ref` declared: the workflow runs from the default branch and checks
///   out `inputs.ref`. Otherwise it runs from [ref] itself, which must then be
///   a branch or tag (GitHub can't dispatch a bare commit). A deploy pinned
///   to a commit sends that commit as `ref`, never the branch name.
/// - `environment` declared: sent (as the option that names it, so
///   `production` works for prod). Otherwise the workflow picks its own
///   target, read from its jobs' `environment:`; a deploy to any other
///   environment is refused instead of silently going to that one.
class DeployDispatch {
  const DeployDispatch({required this.workflowRef, required this.inputs});

  /// The branch or tag GitHub reads the workflow from (the dispatch `ref`).
  final String workflowRef;
  final Map<String, String> inputs;

  @override
  bool operator ==(Object other) =>
      other is DeployDispatch &&
      other.workflowRef == workflowRef &&
      other.inputs.length == inputs.length &&
      other.inputs.entries.every((e) => inputs[e.key] == e.value);

  @override
  int get hashCode =>
      Object.hash(workflowRef, Object.hashAllUnordered(inputs.entries.map((e) => '${e.key}=${e.value}')));

  @override
  String toString() => 'DeployDispatch($workflowRef, $inputs)';
}

final _sha = RegExp(r'^[0-9a-f]{7,40}$', caseSensitive: false);

/// Works out the dispatch for deploying [ref] to [environment] with the
/// workflow file [workflowYaml] (`null` when it couldn't be read: the
/// contract's inputs are assumed). [sha] pins the `ref` input to the commit
/// [ref] was checked at. [file] names the workflow in messages.
AppResult<DeployDispatch> planDeployDispatch({
  required String? workflowYaml,
  required VaultEnv environment,
  required String ref,
  required String defaultBranch,
  String? sha,
  String file = 'deploy.yml',
}) {
  ref = ref.trim();
  final contract = DeployDispatch(
    workflowRef: defaultBranch,
    inputs: {'environment': environment.name, 'ref': sha ?? ref},
  );
  final Object? doc;
  try {
    doc = workflowYaml == null ? null : loadYaml(workflowYaml);
  } on YamlException {
    return Ok(contract);
  }
  if (doc is! Map) return Ok(contract);
  // YAML 1.1 reads a bare `on:` key as the boolean true.
  final on = doc['on'] ?? doc[true];
  final Object? dispatch;
  switch (on) {
    case String() when on == 'workflow_dispatch':
      dispatch = null;
    case List() when on.contains('workflow_dispatch'):
      dispatch = null;
    case Map() when on.containsKey('workflow_dispatch'):
      dispatch = on['workflow_dispatch'];
    default:
      return Err(
        UnknownFailure(
          "$file can't be started from WorkPulse: it has no workflow_dispatch trigger. "
          'Add one (Settings → Pipelines → Prepare repo writes a deploy.yml that has it)',
        ),
      );
  }
  final declared = dispatch is Map && dispatch['inputs'] is Map
      ? dispatch['inputs'] as Map
      : const <Object?, Object?>{};
  final inputs = <String, String>{};

  // Environment.
  final envInput = declared['environment'];
  if (declared.containsKey('environment')) {
    final options = envInput is Map && envInput['options'] is List
        ? [for (final o in envInput['options'] as List) '$o']
        : null;
    if (options == null) {
      inputs['environment'] = environment.name;
    } else {
      final match = options.where((o) => _envOf(o) == environment).firstOrNull;
      if (match == null) {
        return Err(
          UnknownFailure(
            "$file can't deploy ${environment.name}: its environment input allows ${options.join(', ')}",
          ),
        );
      }
      inputs['environment'] = match;
    }
  } else {
    final targets = _jobEnvironments(doc['jobs']);
    final known = {for (final t in targets) ?_envOf(t)};
    if (known.isNotEmpty && !known.contains(environment)) {
      return Err(
        UnknownFailure(
          "$file has no environment input and always deploys to ${targets.join(', ')}, "
          'so it can\'t deploy ${environment.name}. Pick ${known.map((e) => e.name).join(' or ')}, '
          'or add an environment input to the workflow',
        ),
      );
    }
  }

  // Ref.
  final String workflowRef;
  if (declared.containsKey('ref')) {
    inputs['ref'] = sha ?? ref;
    workflowRef = defaultBranch;
  } else {
    if (_sha.hasMatch(ref)) {
      return Err(
        UnknownFailure(
          '$file has no ref input, so it deploys the branch or tag it runs from. '
          'Enter a branch or tag instead of the commit $ref',
        ),
      );
    }
    workflowRef = ref;
  }

  // Anything else it needs must have a default: WorkPulse can't fill it in.
  final missing = [
    for (final MapEntry(:key, :value) in declared.entries)
      if (key != 'environment' &&
          key != 'ref' &&
          value is Map &&
          value['required'] == true &&
          value['default'] == null)
        '$key',
  ];
  if (missing.isNotEmpty) {
    return Err(
      UnknownFailure(
        "$file needs ${missing.join(', ')} with no default, which WorkPulse can't fill in. "
        'Give ${missing.length == 1 ? 'it' : 'them'} a default in the workflow',
      ),
    );
  }
  return Ok(DeployDispatch(workflowRef: workflowRef, inputs: inputs));
}

/// The GitHub Environment names the jobs deploy to (literal ones only).
List<String> _jobEnvironments(Object? jobs) {
  if (jobs is! Map) return const [];
  final names = <String>{};
  for (final job in jobs.values) {
    if (job is! Map) continue;
    final env = job['environment'];
    final name = switch (env) {
      String() => env,
      Map() when env['name'] is String => env['name'] as String,
      _ => null,
    };
    if (name != null && !name.contains(r'${{')) names.add(name);
  }
  return names.toList();
}

/// The vault environment a GitHub Environment or input option names.
VaultEnv? _envOf(String name) => switch (name.trim().toLowerCase()) {
  'prod' || 'production' || 'live' => VaultEnv.prod,
  'staging' || 'stage' || 'stg' || 'preprod' || 'pre-prod' => VaultEnv.staging,
  'dev' || 'development' => VaultEnv.dev,
  _ => null,
};
