import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../../core/widgets/markdown_view.dart';
import '../../../core/widgets/settings_row.dart';
import '../../deployments/presentation/deployments_providers.dart';
import '../../vault/presentation/vault_controller.dart';
import 'bind_server_dialog.dart';

/// Settings → Pipelines → "Deploy from this machine — secrets": for each
/// variable a project's deploy needs, which vault entry or server profile
/// field supplies it, per environment. Variable names come from the local
/// clone's `.workpulse/deploy.yml`, existing bindings, and names added here.
/// Only ids are stored; values are never read or shown.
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

  /// Typed values for unbound variables, by name (for the shown project and
  /// environment; cleared when either changes). Only ever sent to the vault.
  final _values = <String, TextEditingController>{};
  bool _saving = false;

  /// Projects whose recipe was re-read since this section opened: a recipe
  /// read earlier may predate a merge.
  final _fresh = <String>{};
  String? _valuesNote;
  String? _valuesError;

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
    for (final c in _values.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _valueOf(String name) => _values.putIfAbsent(name, TextEditingController.new);

  /// Forgets typed values (another project or environment was picked).
  void _clearValues() {
    for (final c in _values.values) {
      c.dispose();
    }
    _values.clear();
    _valuesNote = null;
    _valuesError = null;
  }

  /// Fills the fields of [missing] from a pasted `.env`.
  Future<void> _pasteEnv(List<String> missing) async {
    final text = await showDialog<String>(context: context, builder: (_) => const _PasteEnvDialog());
    if (text == null || !mounted) return;
    final parsed = parseDotEnv(text);
    var filled = 0;
    for (final name in missing) {
      final v = parsed[name];
      if (v == null || v.isEmpty) continue;
      _valueOf(name).text = v;
      filled++;
    }
    final ignored = parsed.keys.where((k) => !missing.contains(k)).length;
    setState(() {
      _valuesError = null;
      _valuesNote =
          'Filled $filled of ${missing.length} from the pasted .env'
          '${ignored == 0 ? '' : '; ignored $ignored name${ignored == 1 ? '' : 's'} the deploy doesn\'t need or already has'}';
    });
  }

  /// Saves each typed value as a vault entry (label = the variable name) and
  /// binds it.
  Future<void> _saveValues(String projectId, List<String> missing) async {
    final todo = [
      for (final n in missing)
        if (_values[n]?.text.isNotEmpty ?? false) n,
    ];
    if (todo.isEmpty) return;
    setState(() {
      _saving = true;
      _valuesError = null;
      _valuesNote = null;
    });
    final vault = ref.read(vaultRepoProvider);
    final store = ref.read(deploySecretBindingStoreProvider);
    var saved = 0;
    String? error;
    for (final name in todo) {
      final value = _values[name]!.text;
      final kind = guessSecretKind(name);
      final added = await vault.add(
        projectId,
        NewSecret(
          env: _env,
          label: name,
          kind: kind,
          secret: value,
          hint: kind == SecretKind.url ? value.trim() : null,
          notes: 'Deploy variable, added from Settings → Pipelines',
        ),
      );
      if (added case Err(error: final e)) {
        error = "Couldn't save $name to the vault: ${e.message}";
        break;
      }
      final bound = await store.bind(
        DeploySecretBinding(
          projectId: projectId,
          environment: _env,
          envVar: name,
          vaultEntryId: added.valueOrNull!.id,
        ),
      );
      if (bound case Err(error: final e)) {
        error = "Saved $name to the vault but couldn't bind it: ${e.message}";
        break;
      }
      _values.remove(name)?.dispose();
      saved++;
    }
    if (!mounted) return;
    ref.invalidate(vaultEntriesProvider(projectId));
    setState(() {
      _saving = false;
      _valuesError = error;
      _valuesNote = saved == 0 ? null : 'Saved $saved value${saved == 1 ? '' : 's'} to the vault and bound';
    });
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

  Future<void> _bindServer(String projectId, List<String> names) async {
    final choice = await showBindServerDialog(context, projectId: projectId, environment: _env, names: names);
    if (choice == null || !mounted) return;
    final store = ref.read(deploySecretBindingStoreProvider);
    for (final MapEntry(key: name, value: field) in choice.fields.entries) {
      final r = await store.bind(
        DeploySecretBinding.server(
          projectId: projectId,
          environment: _env,
          envVar: name,
          serverId: choice.serverId,
          field: field,
        ),
      );
      if (r case Err(:final error) when mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message)));
        return;
      }
    }
  }

  Future<void> _unbind(String projectId, String name) async {
    await ref.read(deploySecretBindingStoreProvider).unbind(projectId, _env, name);
  }

  List<Widget> _missingBlock(String id, List<String> missing, bool unlocked) {
    final serverLike = missing.where((n) => ServerSecretField.guess(n) != null).toList();
    final typed = missing.where((n) => _values[n]?.text.isNotEmpty ?? false).length;
    return [
      SettingsRow(
        key: const Key('deploySecrets.missing'),
        title: 'Set missing values',
        subtitle:
            '${missing.length} variable${missing.length == 1 ? '' : 's'} with nothing bound for ${_env.name}. '
            'Type or paste a value: it is saved in the vault (label = the variable name) and bound.',
        trailing: OutlinedButton(
          key: const Key('deploySecrets.pasteEnv'),
          onPressed: unlocked ? () => _pasteEnv(missing) : null,
          child: const Text('Paste .env'),
        ),
      ),
      if (serverLike.isNotEmpty)
        _Note(
          key: const Key('deploySecrets.serverHint'),
          text:
              '${serverLike.join(', ')} look like a server connection: Bind a server profile (above) fills '
              'them from Servers instead of typing them.',
        ),
      if (!unlocked) const _Note(text: 'Unlock the vault (Vault screen) to save values'),
      for (final name in missing) _valueRow(name, unlocked),
      if (_valuesNote case final note?) _Note(key: const Key('deploySecrets.valuesNote'), text: note),
      if (_valuesError case final e?)
        _Note(key: const Key('deploySecrets.valuesError'), text: e, error: true),
      Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 12),
        child: Align(
          alignment: Alignment.centerRight,
          child: FilledButton(
            key: const Key('deploySecrets.saveValues'),
            onPressed: unlocked && typed > 0 && !_saving ? () => _saveValues(id, missing) : null,
            child: Text(
              _saving
                  ? 'Saving…'
                  : typed == 0
                  ? 'Save to vault and bind'
                  : 'Save $typed to vault and bind',
            ),
          ),
        ),
      ),
    ];
  }

  Widget _valueRow(String name, bool unlocked) {
    final key = guessSecretKind(name) == SecretKind.sshKey;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 220,
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      name,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.mono.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                  _VariableInfo(name: name, where: 'value'),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              key: Key('deploySecrets.value.$name'),
              controller: _valueOf(name),
              enabled: unlocked && !_saving,
              // A private key keeps its line breaks, so it can't be a
              // one-line (obscured) field.
              obscureText: !key,
              minLines: key ? 3 : 1,
              maxLines: key ? 6 : 1,
              autocorrect: false,
              enableSuggestions: false,
              style: AppText.mono.copyWith(fontSize: 13),
              decoration: InputDecoration(
                isDense: true,
                hintText: deployVariableHelp(name).placeholder,
                hintStyle: AppText.mono.copyWith(fontSize: 12, color: AppColors.textFaint),
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
        ],
      ),
    );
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

    if (_fresh.add(id)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.invalidate(deployRecipeProvider(id));
      });
    }
    final recipeResult = ref.watch(deployRecipeProvider(id));
    final recipe = recipeResult.value?.valueOrNull;
    // A recipe with one environment (prod) has no picker: that one it is.
    final envs = [
      for (final e in recipe?.environments ?? const <VaultEnv>[])
        if (e == VaultEnv.staging || e == VaultEnv.prod) e,
    ];
    if (envs.length == 1 && _env != envs.single) _env = envs.single;
    final recipeError = switch (recipeResult) {
      AsyncData(value: Err(:final error)) => error.message,
      AsyncError(:final error) => '$error',
      _ => null,
    };

    final bindings = {
      for (final b in ref.watch(deploySecretBindingsProvider(id)).value ?? const <DeploySecretBinding>[])
        if (b.environment == _env) b.envVar: b,
    };
    final servers = ref.watch(serversProvider).value ?? const <ServerProfile>[];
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
    // Bindings the recipe no longer lists are shown apart, to remove.
    final stale = recipe == null
        ? const <String>[]
        : ([
            for (final n in bindings.keys)
              if (!fromRecipe.contains(n) && !added.contains(n)) n,
          ]..sort());
    final names = <String>{
      ...fromRecipe,
      ...([...bindings.keys.where((n) => !stale.contains(n)), ...added]..sort()),
    };

    // Variables the recipe needs with nothing bound for this environment.
    final missing = [
      for (final n in names)
        if (!bindings.containsKey(n) && (recipe == null || fromRecipe.contains(n))) n,
    ];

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
                  _clearValues();
                }),
              ),
              const SizedBox(width: 10),
              if (envs.length == 1)
                Tooltip(
                  message: 'The recipe deploys only to ${_env.name}',
                  child: StatusPill(
                    key: const Key('deploySecrets.env.fixed'),
                    label: _env.name,
                    fg: _env == VaultEnv.prod ? AppColors.prodText : AppColors.textStrong,
                    bg: _env == VaultEnv.prod ? AppColors.prodBg : AppColors.navActive,
                  ),
                )
              else
                Segmented<VaultEnv>(
                  semanticLabel: 'Deploy secrets environment',
                  options: const {VaultEnv.staging: 'staging', VaultEnv.prod: 'prod'},
                  value: _env,
                  onChanged: (v) => setState(() {
                    _env = v;
                    _nameError = null;
                    _clearValues();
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
            _ when recipeResult.isLoading => 'Reading $kDeployRecipePath…',
            final r? =>
              '${r.origin ?? '${project.localPath}/$kDeployRecipePath'} · ${r.env.length} variable(s) · '
                  'deploys to ${r.environments.map((e) => e.name).join(', ')}',
            null when project.localPath == null =>
              'No $kDeployRecipePath on GitHub and no local clone: add the variables by hand below',
            null =>
              'No $kDeployRecipePath on GitHub or in ${project.localPath}: add the variables by hand below',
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
        SettingsRow(
          title: 'Server profile',
          subtitle: 'Fill host, user and SSH key variables from a server in Servers',
          trailing: OutlinedButton(
            key: const Key('deploySecrets.bindServer'),
            onPressed: names.isEmpty ? null : () => _bindServer(id, names.toList()),
            child: const Text('Bind a server profile'),
          ),
        ),
        if (!unlocked)
          const _Note(text: 'Unlock the vault (Vault screen) to pick entries and check bindings'),
        for (final name in names)
          _VariableRow(
            name: name,
            source: fromRecipe.contains(name) ? 'From deploy.yml' : 'Added here',
            binding: bindings[name],
            servers: servers,
            entries: entries,
            onPick: (entryId) => _bind(id, name, entryId),
            onUnbind: bindings.containsKey(name) ? () => _unbind(id, name) : null,
          ),
        if (missing.isNotEmpty) ..._missingBlock(id, missing, unlocked),
        if (stale.isNotEmpty) ...[
          SettingsRow(
            key: const Key('deploySecrets.stale'),
            title: 'No longer in deploy.yml',
            subtitle:
                '${stale.length} binding${stale.length == 1 ? '' : 's'} for ${_env.name} the deploy '
                "doesn't use any more. Removing one keeps its vault entry.",
            trailing: OutlinedButton(
              key: const Key('deploySecrets.removeStale'),
              onPressed: () async {
                for (final n in stale) {
                  await _unbind(id, n);
                }
              },
              child: const Text('Remove all'),
            ),
          ),
          for (final name in stale)
            _VariableRow(
              name: name,
              source: 'Not in deploy.yml',
              binding: bindings[name],
              servers: servers,
              entries: entries,
              onPick: (entryId) => _bind(id, name, entryId),
              onUnbind: () => _unbind(id, name),
            ),
        ],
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
    required this.servers,
    required this.entries,
    required this.onPick,
    required this.onUnbind,
  });

  final String name;
  final String source;
  final DeploySecretBinding? binding;
  final List<ServerProfile> servers;

  /// The environment's vault entries; null while the vault is locked.
  final List<VaultEntry>? entries;
  final ValueChanged<String> onPick;
  final VoidCallback? onUnbind;

  @override
  Widget build(BuildContext context) {
    final entries = this.entries;
    final serverRef = binding?.server;
    final server = serverRef == null ? null : servers.where((s) => s.id == serverRef.serverId).firstOrNull;
    // A server binding: its text, and whether it can't be used.
    final (String? serverText, bool serverBroken) = switch ((serverRef, server)) {
      (null, _) => (null, false),
      (_?, null) => ('Server deleted: bind again', true),
      (final r?, final s?) when r.field == ServerSecretField.key && s.authKind != SshAuthKind.key => (
        '${s.name} · password login, no key',
        true,
      ),
      (final r?, final s?) => ('${s.name} · ${r.field.label}', false),
    };
    final bound = binding == null ? null : entries?.where((e) => e.id == binding!.vaultEntryId).firstOrNull;
    // A host, user or port bound to an SSH key entry (an easy pick to get
    // wrong: the server's entry is its key).
    final wrongEntry =
        bound?.kind == SecretKind.sshKey &&
        const [
          ServerSecretField.host,
          ServerSecretField.user,
          ServerSecretField.port,
        ].contains(ServerSecretField.guess(name));
    // Bound: the entry (or server) exists. Missing: no binding, or what it
    // points at is gone. Locked: a vault binding the vault can't check.
    final (label, fg, bg) = switch ((binding, entries)) {
      _ when wrongEntry => ('Wrong entry', AppColors.dangerText, AppColors.prodBg),
      _ when serverText != null && !serverBroken => ('Bound', AppColors.successText, AppColors.successBorder),
      _ when serverText != null => ('Missing', AppColors.dangerText, AppColors.prodBg),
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
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        name,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.mono.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ),
                    _VariableInfo(name: name, where: 'var'),
                  ],
                ),
                Text(
                  wrongEntry
                      ? 'Bound to an SSH key: it needs the server ${ServerSecretField.guess(name)!.label}'
                      : source,
                  key: wrongEntry ? Key('deploySecrets.wrong.$name') : null,
                  style: TextStyle(
                    fontSize: 12,
                    color: wrongEntry ? AppColors.dangerText : AppColors.textMuted,
                  ),
                ),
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
                      _ when serverText != null => serverText,
                      (_, null) => 'Vault locked',
                      (_?, _) => 'Entry deleted: pick another',
                      (null, final l?) when l.isEmpty => 'No entries for this environment',
                      _ => 'Pick a vault entry',
                    },
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: serverText != null
                          ? (serverBroken ? AppColors.dangerText : AppColors.text)
                          : binding != null && entries != null
                          ? AppColors.dangerText
                          : AppColors.textMuted,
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
            width: 88,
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

/// A text box for a pasted `.env`; returns its text.
class _PasteEnvDialog extends StatefulWidget {
  const _PasteEnvDialog();

  @override
  State<_PasteEnvDialog> createState() => _PasteEnvDialogState();
}

class _PasteEnvDialogState extends State<_PasteEnvDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppDialog(
    key: const Key('deploySecrets.pasteEnv.dialog'),
    title: 'Paste .env',
    subtitle: const Text(
      'KEY=value lines. Only the variables this deploy is missing are filled; the rest are ignored. '
      'Nothing is saved until you click Save.',
      style: TextStyle(fontSize: 13, color: AppColors.textMuted),
    ),
    width: 640,
    body: TextField(
      key: const Key('deploySecrets.pasteEnv.text'),
      controller: _text,
      autofocus: true,
      minLines: 10,
      maxLines: 20,
      autocorrect: false,
      enableSuggestions: false,
      style: AppText.mono.copyWith(fontSize: 12),
      decoration: const InputDecoration(hintText: 'SSH_HOST=203.0.113.10\nSSH_USER=ubuntu'),
    ),
    footer: Row(
      children: [
        const Spacer(),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        const SizedBox(width: 8),
        FilledButton(
          key: const Key('deploySecrets.pasteEnv.fill'),
          onPressed: () => Navigator.of(context).pop(_text.text),
          child: const Text('Fill'),
        ),
      ],
    ),
  );
}

/// ⓘ beside a deploy variable: what it is on hover, how to get it on click.
class _VariableInfo extends StatelessWidget {
  const _VariableInfo({required this.name, required this.where});

  final String name;

  /// Which row it is in, for its key (`deploySecrets.info.var.NAME`).
  final String where;

  @override
  Widget build(BuildContext context) {
    final help = deployVariableHelp(name);
    return IconButton(
      key: Key('deploySecrets.info.$where.$name'),
      tooltip: help.summary.replaceAll('`', ''),
      icon: const Icon(Icons.info_outline, size: 15, color: AppColors.textMuted),
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 28, height: 28),
      onPressed: () => showDialog<void>(
        context: context,
        builder: (context) => AppDialog(
          key: const Key('deploySecrets.info.dialog'),
          title: name,
          subtitle: Text(
            help.summary.replaceAll('`', ''),
            style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
          ),
          width: 620,
          body: SelectionArea(child: MarkdownView(help.howTo)),
          footer: Row(
            children: [
              const Spacer(),
              FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Got it')),
            ],
          ),
        ),
      ),
    );
  }
}
