import 'package:meta/meta.dart';
import 'package:yaml/yaml.dart';

import '../models/github.dart';
import '../models/pipelines.dart';
import '../models/vault.dart';
import 'deploy_recipe.dart';

/// Where the repo's GitHub deploy workflow lives.
const kDeployWorkflowPath = '.github/workflows/deploy.yml';

/// The files [proposeRecipe] reads, relative to the repo root.
const kPrepareProbeFiles = [
  'Makefile',
  'package.json',
  'package-lock.json',
  'yarn.lock',
  'pnpm-lock.yaml',
  'pubspec.yaml',
  'pyproject.toml',
  'requirements.txt',
  'go.mod',
  'Cargo.toml',
  'Dockerfile',
  '.env.example',
  'android/app/build.gradle',
  'android/app/build.gradle.kts',
  kDeployRecipePath,
  kDeployWorkflowPath,
];

/// What Prepare repo suggests for a repo: a recipe and the deploy workflow,
/// with what it saw.
@immutable
class RepoProposal {
  const RepoProposal({
    required this.repo,
    required this.recipe,
    this.detected = const [],
    this.notes = const [],
    this.hasRecipe = false,
    this.hasWorkflow = false,
  });

  final RepoRef repo;
  final DeployRecipe recipe;

  /// What the stack was guessed from (`Makefile`, `package.json` …).
  final List<String> detected;

  /// Things to check by hand before merging.
  final List<String> notes;

  /// The repo already has these files; the PR replaces them.
  final bool hasRecipe;
  final bool hasWorkflow;

  String get recipeYaml => renderRecipeYaml(recipe);
  String get workflowYaml => renderDeployWorkflow(recipe);

  RepoProposal copyWith({DeployRecipe? recipe}) => RepoProposal(
    repo: repo,
    recipe: recipe ?? this.recipe,
    detected: detected,
    notes: notes,
    hasRecipe: hasRecipe,
    hasWorkflow: hasWorkflow,
  );
}

/// Guesses a v2 recipe for [repo] from the text of its [files] (path → text,
/// see [kPrepareProbeFiles]; missing files are absent). An existing valid
/// recipe is kept and upgraded to version 2.
RepoProposal proposeRecipe(RepoRef repo, Map<String, String> files) {
  final detected = <String>[];
  final notes = <String>[];
  final checks = <RecipeCheck>[];
  final publish = <PublishTarget>[const PublishTarget(kind: PublishKind.githubRelease)];
  String? command;

  void check(String name, String run) {
    if (!checks.any((c) => c.name == name)) checks.add(RecipeCheck(name: name, run: run));
  }

  DeployRecipe? existing;
  if (files[kDeployRecipePath] case final text?) {
    try {
      existing = parseDeployRecipe(text);
    } on FormatException catch (e) {
      notes.add('The current ${e.message.split(':').first} does not parse; it is replaced.');
    }
  }

  // Makefile targets win: they are what CI and deploy.yml should call too.
  final make = <String>{};
  if (files['Makefile'] case final text?) {
    detected.add('Makefile');
    for (final m in RegExp(r'^([A-Za-z0-9][A-Za-z0-9_.-]*)\s*:(?!=)', multiLine: true).allMatches(text)) {
      make.add(m.group(1)!);
    }
    for (final (name, target) in [('Lint', 'lint'), ('Test', 'test'), ('Build', 'build')]) {
      if (make.contains(target)) check(name, 'make $target');
    }
    if (!make.contains('lint') && make.contains('check')) check('Check', 'make check');
    if (make.contains('deploy')) command = r'make deploy ENV="$DEPLOY_ENV"';
  }

  if (files['package.json'] case final text?) {
    detected.add('package.json');
    final pkg = _yamlMap(text);
    final scripts = _yamlMap(pkg['scripts']);
    final (install, runner) = files.containsKey('pnpm-lock.yaml')
        ? ('pnpm install --frozen-lockfile', 'pnpm')
        : files.containsKey('yarn.lock')
        ? ('yarn install --frozen-lockfile', 'yarn')
        : files.containsKey('package-lock.json')
        ? ('npm ci', 'npm run')
        : ('npm install', 'npm run');
    if (make.isEmpty) {
      check('Install', install);
      for (final s in ['lint', 'test', 'build']) {
        if (scripts.containsKey(s)) check('${s[0].toUpperCase()}${s.substring(1)}', '$runner $s');
      }
      if (scripts.containsKey('deploy')) command ??= '$install && $runner deploy';
    }
    if (pkg['private'] != true && pkg['name'] is String) {
      publish.add(PublishTarget(kind: PublishKind.npm, package: pkg['name']! as String));
    }
  }

  if (files['pubspec.yaml'] case final text?) {
    detected.add('pubspec.yaml');
    final spec = _yamlMap(text);
    final flutter = _yamlMap(spec['dependencies']).containsKey('flutter');
    final tool = flutter ? 'flutter' : 'dart';
    if (make.isEmpty) {
      check('Install', '$tool pub get');
      check('Lint', '$tool analyze');
      check('Test', '$tool test');
    }
    if (spec['publish_to'] != 'none' && spec['name'] is String) {
      publish.add(PublishTarget(kind: PublishKind.pub, package: spec['name']! as String));
    }
    final gradle = files['android/app/build.gradle.kts'] ?? files['android/app/build.gradle'];
    final appId = gradle == null
        ? null
        : RegExp(r'''applicationId\s*=?\s*["']([\w.]+)["']''').firstMatch(gradle);
    if (appId != null) {
      publish.add(
        PublishTarget(
          kind: PublishKind.play,
          package: appId.group(1),
          track: 'production',
          secret: 'PLAY_SERVICE_ACCOUNT_JSON',
        ),
      );
      notes.add('Bind PLAY_SERVICE_ACCOUNT_JSON (prod) to a vault entry to see the Play track.');
    }
  }

  if (files['pyproject.toml'] case final text?) {
    detected.add('pyproject.toml');
    if (make.isEmpty) {
      check('Install', 'python3 -m pip install -e .');
      check('Test', 'python3 -m pytest');
    }
    final name = RegExp(r'''^\s*name\s*=\s*["']([^"']+)["']''', multiLine: true).firstMatch(text);
    if (name != null) publish.add(PublishTarget(kind: PublishKind.pypi, package: name.group(1)));
  } else if (files.containsKey('requirements.txt') && make.isEmpty) {
    detected.add('requirements.txt');
    check('Install', 'python3 -m pip install -r requirements.txt');
    check('Test', 'python3 -m pytest');
  }

  if (files.containsKey('go.mod')) {
    detected.add('go.mod');
    if (make.isEmpty) {
      check('Lint', 'go vet ./...');
      check('Test', 'go test ./...');
      check('Build', 'go build ./...');
    }
  }

  if (files.containsKey('Cargo.toml')) {
    detected.add('Cargo.toml');
    if (make.isEmpty) {
      check('Test', 'cargo test');
      check('Build', 'cargo build --release');
    }
  }

  if (files.containsKey('Dockerfile')) {
    detected.add('Dockerfile');
    publish.add(PublishTarget(kind: PublishKind.docker, image: 'ghcr.io/${repo.fullName.toLowerCase()}'));
  }

  final env = <String>[];
  if (files['.env.example'] case final text?) {
    for (final m in RegExp(r'^\s*(?:export\s+)?([A-Z_][A-Z0-9_]*)\s*=', multiLine: true).allMatches(text)) {
      if (!env.contains(m.group(1))) env.add(m.group(1)!);
    }
    if (env.isNotEmpty) {
      notes.add('Secret names come from .env.example; drop the ones the deploy does not need.');
    }
  }

  if (existing != null) {
    return RepoProposal(
      repo: repo,
      detected: detected,
      notes: [...notes, 'Kept the current recipe and added what was missing.'],
      hasRecipe: true,
      hasWorkflow: files.containsKey(kDeployWorkflowPath),
      recipe: DeployRecipe(
        command: existing.command,
        environments: existing.environments,
        env: existing.env,
        checks: existing.checks.isNotEmpty ? existing.checks : checks,
        publish: existing.publish.isNotEmpty ? existing.publish : publish,
      ),
    );
  }

  if (command == null) {
    command = r'./scripts/deploy.sh "$DEPLOY_ENV"';
    notes.add('No deploy target was found: add scripts/deploy.sh (or a Makefile "deploy" target).');
  }
  if (checks.isEmpty) notes.add('No checks were found: add at least one before deploying without GitHub CI.');
  return RepoProposal(
    repo: repo,
    detected: detected,
    notes: notes,
    hasWorkflow: files.containsKey(kDeployWorkflowPath),
    recipe: DeployRecipe(
      command: command,
      environments: const [VaultEnv.staging, VaultEnv.prod],
      env: env,
      checks: checks,
      publish: publish,
    ),
  );
}

Map<Object?, Object?> _yamlMap(Object? v) {
  try {
    final node = v is String ? loadYaml(v) : v;
    return node is Map ? node : const {};
  } on Object {
    return const {};
  }
}

/// A YAML scalar that always reads back as the same string.
String _yamlString(String s) => '"${s.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';

/// [recipe] as the text of a `.workpulse/deploy.yml`.
String renderRecipeYaml(DeployRecipe recipe) {
  final b = StringBuffer()
    ..writeln('# WorkPulse deploy recipe (docs/pipelines/deploy-contract.md in alfinjiji/workpulse).')
    ..writeln('# The same commands run on GitHub Actions, on a runner host and on this machine.')
    ..writeln('version: ${DeployRecipe.latestVersion}')
    ..writeln();
  if (recipe.checks.isNotEmpty) {
    b.writeln('# Run in order from the repo root before a deploy outside GitHub Actions.');
    b.writeln('checks:');
    for (final c in recipe.checks) {
      b
        ..writeln('  - name: ${_yamlString(c.name)}')
        ..writeln('    run: ${_yamlString(c.run)}');
    }
    b.writeln();
  }
  b
    ..writeln('# The one deploy entry point; DEPLOY_ENV and DEPLOY_REF are set.')
    ..writeln('command: ${_yamlString(recipe.command)}')
    ..writeln('environments: [${recipe.environments.map((e) => e.name).join(', ')}]')
    ..writeln('# Names only: values come from GitHub Environment secrets or WorkPulse vault bindings.')
    ..writeln('env: [${recipe.env.join(', ')}]');
  if (recipe.publish.isNotEmpty) {
    b
      ..writeln()
      ..writeln('# What this repo publishes, for the WorkPulse Release board.')
      ..writeln('publish:');
    for (final p in recipe.publish) {
      final j = p.toJson();
      var first = true;
      for (final MapEntry(:key, :value) in j.entries) {
        b.writeln('${first ? '  - ' : '    '}$key: ${key == 'kind' ? value : _yamlString('$value')}');
        first = false;
      }
    }
  }
  return b.toString();
}

/// The `.github/workflows/deploy.yml` for [recipe]
/// (docs/pipelines/templates/deploy.yml with its env names mapped).
String renderDeployWorkflow(DeployRecipe recipe) {
  final envs = recipe.environments.map((e) => e.name).toList();
  final secrets = [for (final n in recipe.env) '          $n: \${{ secrets.$n }}'].join('\n');
  final checks = [
    for (final c in recipe.checks) '      - name: ${_yamlString(c.name)}\n        run: ${_yamlString(c.run)}',
  ].join('\n\n');
  return '''
# WorkPulse deploy contract: docs/pipelines/deploy-contract.md in alfinjiji/workpulse.
# Generated by WorkPulse → Prepare repo. Keep the Deploy step's command identical
# to `command` in .workpulse/deploy.yml.
name: Deploy
run-name: Deploy \${{ inputs.environment }} (\${{ inputs.ref }})

on:
  workflow_dispatch:
    inputs:
      environment:
        description: Environment to deploy to
        type: choice
        options: [${envs.join(', ')}]
        default: ${envs.first}
      ref:
        description: Branch, tag or SHA to deploy
        type: string
        default: main
  workflow_call:
    inputs:
      environment:
        type: string
        required: true
      ref:
        type: string
        default: main

permissions:
  contents: read

jobs:
  deploy:
    name: deploy \${{ inputs.environment }}
    runs-on: \${{ fromJSON(vars.RUNS_ON_DEPLOY || '"ubuntu-24.04"') }}
    environment: \${{ inputs.environment }}
    concurrency:
      group: deploy-\${{ inputs.environment }}
      cancel-in-progress: false
    timeout-minutes: 30
    steps:
      - uses: actions/checkout@v4
        with:
          ref: \${{ inputs.ref }}
${checks.isEmpty ? '' : '\n$checks\n'}
      - name: Deploy
        env:
          DEPLOY_ENV: \${{ inputs.environment }}
          DEPLOY_REF: \${{ inputs.ref }}
${secrets.isEmpty ? '' : '$secrets\n'}        run: ${_yamlString(recipe.command)}
''';
}
