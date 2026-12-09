import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../../core/widgets/settings_row.dart';
import '../../deployments/presentation/deployments_providers.dart';
import '../../vault/presentation/vault_controller.dart';

/// Settings → Pipelines → "Deploy from this machine — secrets": for each
/// variable a project's deploy needs, which vault entry supplies it, per
/// environment. Variable names come from the local clone's
/// `.workpulse/deploy.yml`, existing bindings, and names added here. Only
/// vault entry ids are stored; values are never read or shown.
class DeploySecretsSection extends ConsumerStatefulWidget {
  const DeploySecretsSection({super.key});

  @override
  ConsumerState<DeploySecretsSection> createState() => _DeploySecretsSectionState();
}

class _DeploySecretsSectionState extends ConsumerState<DeploySecretsSection> {
  String? _picked;
  VaultEnv _env = VaultEnv.staging;

  /// Names added by hand that have no binding yet, per project and environment.
  final _added = <(String, VaultEnv), Set<String>>{};
  final _name = TextEditingController();
  String? _nameError;

  @override
  void initState() {
    super.initState();
    // Opened from the Deploy dialog's "Bind vault entry": show that project
    // and environment, scrolled into view.
    if (ref.read(deploySecretsFocusProvider) case (final project, final env)) {
      _picked = project;
      _env = env;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref.read(deploySecretsFocusProvider.notifier).take();
        unawaited(Scrollable.ensureVisible(context, duration: const Duration(milliseconds: 200)));
      });
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _addName(String projectId, Set<String> listed) {
    final name = _name.text.trim();
    final error = switch (name) {
      '' => 'Type a variable name',
      _ when !DeployRecipe.envNamePattern.hasMatch(name) => 'Use A-Z, 0-9 and _, not starting with a digit',
      _ when listed.contains(name) => '$name is already listed',
      _ => null,
    };
    setState(() {
      _nameError = error;
      if (error == null) {
        _added.putIfAbsent((projectId, _env), () => {}).add(name);
        _name.clear();
      }
    });
  }

  Future<void> _bind(String projectId, String name, String entryId) async {
    final r = await ref
        .read(deploySecretBindingStoreProvider)
        .bind(
          DeploySecretBinding(projectId: projectId, environment: _env, envVar: name, vaultEntryId: entryId),
        );
    if (r case Err(:final error) when mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  Future<void> _unbind(String projectId, String name) async {
    await ref.read(deploySecretBindingStoreProvider).unbind(projectId, _env, name);
  }

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(projectsProvider).value ?? const <Project>[];
    final projects = [
      for (final s in ref.watch(enabledPipelinesProvider).value ?? const <PipelineProject>[])
        ?all.where((p) => p.id == s.projectId).firstOrNull,
    ];
    const title = 'Deploy from this machine — secrets';
    const subtitle = 'Which vault entry supplies each variable when you deploy from this machine';
    if (projects.isEmpty) {
      return const SettingsSection(
        title: title,
        subtitle: subtitle,
        children: [
          SettingsRow(
            title: 'No projects with pipelines',
            subtitle: 'Turn pipelines on for a project above first',
            trailing: SizedBox.shrink(),
          ),
        ],
      );
    }
    final project = projects.where((p) => p.id == _picked).firstOrNull ?? projects.first;
    final id = project.id;

    final recipeResult = ref.watch(deployRecipeProvider(id));
    final recipe = recipeResult.value?.valueOrNull;
    final recipeError = switch (recipeResult) {
      AsyncData(value: Err(:final error)) => error.message,
      AsyncError(:final error) => '$error',
      _ => null,
    };

    final bindings = {
      for (final b in ref.watch(deploySecretBindingsProvider(id)).value ?? const <DeploySecretBinding>[])
        if (b.environment == _env) b.envVar: b,
    };
    final unlocked = ref.watch(vaultSessionProvider).unlocked;
    final entriesValue = ref.watch(vaultEntriesProvider(id));
    final entries = unlocked && entriesValue.hasValue
        ? [
            for (final e in entriesValue.value!)
              if (e.env == _env) e,
          ]
        : null;

    final fromRecipe = recipe?.env ?? const <String>[];
    final added = _added[(id, _env)] ?? const <String>{};
    final names = <String>{
      ...fromRecipe,
      ...([...bindings.keys, ...added]..sort()),
    };

    return SettingsSection(
      title: title,
      subtitle: subtitle,
      children: [
        SettingsRow(
          title: 'Project and environment',
          subtitle: 'Bindings are kept per project and per environment',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SettingsSelect<String>(
                label: 'Deploy secrets project',
                value: id,
                options: {for (final p in projects) p.id: p.label},
                onChanged: (v) => setState(() {
                  _picked = v;
                  _nameError = null;
                }),
              ),
              const SizedBox(width: 10),
              Segmented<VaultEnv>(
                semanticLabel: 'Deploy secrets environment',
                options: const {VaultEnv.staging: 'staging', VaultEnv.prod: 'prod'},
                value: _env,
                onChanged: (v) => setState(() {
                  _env = v;
                  _nameError = null;
                }),
              ),
            ],
          ),
        ),
        SettingsRow(
          key: const Key('deploySecrets.recipe'),
          title: 'Recipe',
          subtitle: switch (recipe) {
            _ when recipeError != null => "Couldn't read the recipe",
            _ when recipeResult.isLoading => 'Reading ${project.localPath ?? 'the local clone'}…',
            final r? =>
              '${project.localPath}/$kDeployRecipePath · ${r.env.length} variable(s) · '
                  'deploys to ${r.environments.map((e) => e.name).join(', ')}',
            null when project.localPath == null => 'No local clone: add the variables by hand below',
            null => 'No $kDeployRecipePath in ${project.localPath}: add the variables by hand below',
          },
          trailing: OutlinedButton(
            key: const Key('deploySecrets.reload'),
            onPressed: () => ref.invalidate(deployRecipeProvider(id)),
            child: const Text('Reload'),
          ),
        ),
        if (recipeError != null)
          _Note(key: const Key('deploySecrets.recipeError'), text: recipeError, error: true),
        if (recipe != null && !recipe.allows(_env))
          _Note(text: "The recipe doesn't deploy to ${_env.name}; these bindings won't be used"),
        if (!unlocked)
          const _Note(text: 'Unlock the vault (Vault screen) to pick entries and check bindings'),
        for (final name in names)
          _VariableRow(
            name: name,
            source: fromRecipe.contains(name)
                ? 'From deploy.yml'
                : recipe != null
                ? 'Not in deploy.yml'
                : 'Added here',
            binding: bindings[name],
            entries: entries,
            onPick: (entryId) => _bind(id, name, entryId),
            onUnbind: bindings.containsKey(name) ? () => _unbind(id, name) : null,
          ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  key: const Key('deploySecrets.addName'),
                  controller: _name,
                  style: AppText.mono.copyWith(fontSize: 13),
                  decoration: InputDecoration(
                    hintText: 'Add variable, e.g. DATABASE_URL',
                    errorText: _nameError,
                  ),
                  onSubmitted: (_) => _addName(id, names),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                key: const Key('deploySecrets.add'),
                onPressed: () => _addName(id, names),
                child: const Text('Add variable'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({super.key, required this.text, this.error = false});
  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          error ? Icons.error_outline : Icons.info_outline,
          size: 16,
          color: error ? AppColors.danger : AppColors.textMuted,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: SelectableText(
            text,
            style: error
                ? AppText.mono.copyWith(color: AppColors.dangerText)
                : const TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
        ),
      ],
    ),
  );
}

/// One variable: the vault entry picker and whether it's bound.
class _VariableRow extends StatelessWidget {
  const _VariableRow({
    required this.name,
    required this.source,
    required this.binding,
    required this.entries,
    required this.onPick,
    required this.onUnbind,
  });

  final String name;
  final String source;
  final DeploySecretBinding? binding;

  /// The environment's vault entries; null while the vault is locked.
  final List<VaultEntry>? entries;
  final ValueChanged<String> onPick;
  final VoidCallback? onUnbind;

  @override
  Widget build(BuildContext context) {
    final entries = this.entries;
    final bound = binding == null ? null : entries?.where((e) => e.id == binding!.vaultEntryId).firstOrNull;
    // Bound: the entry exists. Missing: no binding, or its entry was deleted.
    // Locked: a binding exists but the vault can't be checked.
    final (label, fg, bg) = switch ((binding, entries)) {
      (_?, null) => ('Locked', AppColors.textMuted, AppColors.navActive),
      (_?, _?) when bound != null => ('Bound', AppColors.successText, AppColors.successBorder),
      _ => ('Missing', AppColors.dangerText, AppColors.prodBg),
    };
    return Padding(
      key: Key('deploySecrets.var.$name'),
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: AppText.mono.copyWith(fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 3),
                Text(source, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Semantics(
            label: 'Vault entry for $name',
            child: Container(
              width: 240,
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: AppColors.input,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(color: AppColors.borderInput),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  key: Key('deploySecrets.pick.$name'),
                  isExpanded: true,
                  value: bound?.id,
                  dropdownColor: AppColors.surface,
                  style: const TextStyle(fontSize: 13, color: AppColors.text, fontFamily: AppFonts.sans),
                  hint: Text(
                    switch ((binding, entries)) {
                      (_, null) => 'Vault locked',
                      (_?, _) => 'Entry deleted: pick another',
                      (null, final l?) when l.isEmpty => 'No entries for this environment',
                      _ => 'Pick a vault entry',
                    },
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: binding != null && entries != null ? AppColors.dangerText : AppColors.textMuted,
                    ),
                  ),
                  items: [
                    for (final e in entries ?? const <VaultEntry>[])
                      DropdownMenuItem(
                        value: e.id,
                        child: Text(e.label, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: entries == null || entries.isEmpty ? null : (v) => v == null ? null : onPick(v),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 72,
            child: Align(
              alignment: Alignment.centerLeft,
              child: StatusPill(key: Key('deploySecrets.status.$name'), label: label, fg: fg, bg: bg),
            ),
          ),
          SizedBox(
            width: 32,
            child: onUnbind == null
                ? null
                : IconButton(
                    key: Key('deploySecrets.unbind.$name'),
                    tooltip: 'Unbind $name',
                    iconSize: 16,
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.close),
                    onPressed: onUnbind,
                  ),
          ),
        ],
      ),
    );
  }
}
