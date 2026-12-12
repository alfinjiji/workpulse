import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/folder_picker.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../projects/presentation/link_repo_dialog.dart';

/// Adds a folder to Local: to a linked project, or as a local-only one.
class AddProjectDialog extends ConsumerStatefulWidget {
  const AddProjectDialog({super.key, this.initialPath, this.projectId});

  final String? initialPath;

  /// The linked project the folder is for ("Set folder…", "Add folder…").
  final String? projectId;

  @override
  ConsumerState<AddProjectDialog> createState() => _AddProjectDialogState();
}

class _AddProjectDialogState extends ConsumerState<AddProjectDialog> {
  late final _path = TextEditingController(text: widget.initialPath ?? '');
  LocalFolder? _folder;
  String? _composeName;

  /// The linked project to attach to; null keeps the folder local-only.
  String? _projectId;
  bool _chosen = false;
  bool _saving = false;
  String? _error;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _projectId = widget.projectId;
    _chosen = widget.projectId != null;
    if (widget.initialPath != null) _inspect();
  }

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  Future<void> _inspect() async {
    final request = ++_request;
    final service = ref.read(localProjectsServiceProvider);
    final folder = await service.inspect(_path.text);
    final name = folder?.composeFile == null ? null : await service.composeName(folder!);
    if (!mounted || request != _request) return;
    setState(() {
      _folder = folder;
      _composeName = name;
      _error = null;
      if (!_chosen) _projectId = _matching(folder)?.id;
    });
  }

  Project? _matching(LocalFolder? folder) {
    final repo = folder?.repo?.fullName.toLowerCase();
    if (repo == null) return null;
    return (ref.read(projectsProvider).value ?? const <Project>[])
        .where((p) => p.repo?.fullName.toLowerCase() == repo)
        .firstOrNull;
  }

  Future<void> _browse() async {
    final picked = await ref.read(folderPickerProvider).pick();
    if (picked == null || !mounted) return;
    _path.text = picked;
    await _inspect();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final r = await ref.read(localProjectsServiceProvider).add(_folder!.path, projectId: _projectId);
    if (!mounted) return;
    if (r case Err(:final error)) {
      setState(() {
        _saving = false;
        _error = error.message;
      });
      return;
    }
    Navigator.of(context).pop(true);
  }

  Future<void> _linkRepo(String fullName) async {
    final linked = await showDialog<bool>(
      context: context,
      builder: (_) => LinkRepoDialog(initialRepo: fullName),
    );
    // A linked repo picks its folder up by itself.
    if (linked == true && mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final linked = ref.watch(projectsProvider).value ?? const <Project>[];
    final folder = _folder;
    final repo = folder?.repo;
    final canLink = repo != null && ref.watch(githubRegistryProvider) != null && _matching(folder) == null;
    const muted = TextStyle(fontSize: 12, color: AppColors.textMuted);

    return AppDialog(
      title: 'Add project',
      width: 560,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const FieldLabel('Folder'),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('add.path'),
                  controller: _path,
                  autofocus: widget.initialPath == null,
                  decoration: const InputDecoration(hintText: '~/code/my-app'),
                  onChanged: (_) => _inspect(),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(key: const Key('add.browse'), onPressed: _browse, child: const Text('Browse…')),
            ],
          ),
          const SizedBox(height: 12),
          if (folder == null)
            Text(
              _path.text.trim().isEmpty ? 'Choose the folder of a project.' : 'No folder at that path.',
              style: muted,
            )
          else
            Container(
              key: const Key('add.detected'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.input,
                border: Border.all(color: AppColors.borderInput),
                borderRadius: BorderRadius.circular(AppRadii.lg),
              ),
              child: Column(
                children: [
                  _Fact('Repository', repo?.fullName ?? 'No GitHub remote'),
                  _Fact(
                    'Compose file',
                    folder.composeFile?.split('/').last ?? 'None: added for the terminal only',
                  ),
                  if (_composeName != null) _Fact('Compose name', _composeName!),
                ],
              ),
            ),
          const SizedBox(height: 12),
          RadioGroup<bool>(
            groupValue: _projectId != null,
            onChanged: (attach) => setState(() {
              _chosen = true;
              _projectId = attach == true ? (_matching(folder) ?? linked.firstOrNull)?.id : null;
            }),
            child: Column(
              children: [
                RadioListTile<bool>(
                  key: const Key('add.attach'),
                  value: true,
                  enabled: linked.isNotEmpty,
                  dense: true,
                  title: const Text('Attach to a linked repo'),
                  subtitle: const Text('Board and pull requests included', style: muted),
                ),
                const RadioListTile<bool>(
                  key: Key('add.localOnly'),
                  value: false,
                  dense: true,
                  title: Text('Keep as a local-only project'),
                  subtitle: Text('Start, Stop and terminal. No board or pull requests.', style: muted),
                ),
              ],
            ),
          ),
          if (_projectId != null)
            DropdownButtonFormField<String>(
              key: ValueKey(_projectId),
              initialValue: linked.any((p) => p.id == _projectId) ? _projectId : null,
              dropdownColor: AppColors.surface,
              items: [for (final p in linked) DropdownMenuItem(value: p.id, child: Text(p.label))],
              onChanged: (id) => setState(() {
                _chosen = true;
                _projectId = id;
              }),
            ),
          if (canLink) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => _linkRepo(repo.fullName),
                child: Text('Link ${repo.fullName} from GitHub…'),
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(fontSize: 13, color: AppColors.dangerText)),
          ],
        ],
      ),
      footer: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          const SizedBox(width: 10),
          FilledButton(
            key: const Key('add.save'),
            onPressed: folder == null || _saving ? null : _save,
            child: const Text('Add project'),
          ),
        ],
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.name, this.value);
  final String name;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 110,
          child: Text(name, style: const TextStyle(fontSize: 13, color: AppColors.textMuted)),
        ),
        Expanded(child: Text(value, style: const TextStyle(fontSize: 13))),
      ],
    ),
  );
}
