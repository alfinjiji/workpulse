import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/app_settings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/agent_avatar.dart';
import '../../../core/widgets/atoms.dart';

/// Colours a custom role can wear; the built-in roles use the rest.
const kCustomRoleColors = [0xFF5EC8E5, 0xFFE5C15E, 0xFFB5E55E, 0xFFE55E7A, 0xFF8E9BB0, 0xFFC08EFF];

/// Opens the custom role editor (#95); saves to `agentCustomRoles`.
/// [role] edits an existing custom role.
Future<void> showCustomRoleDialog(BuildContext context, WidgetRef ref, {AgentRole? role}) => showDialog<void>(
  context: context,
  builder: (_) => _CustomRoleDialog(role: role),
);

class _CustomRoleDialog extends ConsumerStatefulWidget {
  const _CustomRoleDialog({this.role});
  final AgentRole? role;

  @override
  ConsumerState<_CustomRoleDialog> createState() => _CustomRoleDialogState();
}

class _CustomRoleDialogState extends ConsumerState<_CustomRoleDialog> {
  late final _name = TextEditingController(text: widget.role?.name ?? '');
  late final _prompt = TextEditingController(text: widget.role?.prompt ?? '');
  late int _color = widget.role?.color ?? kCustomRoleColors.first;
  late AvatarAccessory _accessory = widget.role?.accessory ?? AvatarAccessory.dot;
  late ModelTier _model = widget.role?.defaultModel ?? ModelTier.sonnet;
  late final Set<String> _tools = {...?widget.role?.allowedTools.where(kCustomRoleTools.contains)}
    ..addAll(widget.role == null ? const ['Read', 'Grep', 'Glob'] : const []);
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _prompt.dispose();
    super.dispose();
  }

  void _save() {
    final settings = ref.read(appSettingsProvider);
    final result = buildCustomRole(
      id: widget.role?.id,
      name: _name.text,
      color: _color,
      accessory: _accessory,
      prompt: _prompt.text,
      tools: _tools.toList(),
      model: _model,
      takenIds: settings.agentCustomRoles.map((r) => r.id),
    );
    switch (result) {
      case Err(:final error):
        setState(() => _error = error);
      case Ok(value: final role):
        ref.read(appSettingsProvider.notifier).update((s) {
          final others = s.agentCustomRoles.where((r) => r.id != role.id);
          return s.copyWith(agentCustomRoles: [...others, role]);
        });
        Navigator.of(context).pop();
    }
  }

  void _delete() {
    final id = widget.role!.id;
    ref
        .read(appSettingsProvider.notifier)
        .update((s) => s.copyWith(agentCustomRoles: s.agentCustomRoles.where((r) => r.id != id).toList()));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final preview = AgentRole(
      id: 'preview',
      name: _name.text,
      color: _color,
      accessory: _accessory,
      defaultModel: _model,
      allowedTools: const [],
      prompt: '',
    );
    final tokens = estimateTokens(_prompt.text);
    return AppDialog(
      title: widget.role == null ? 'New role' : 'Edit ${widget.role!.name}',
      width: 520,
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              AgentAvatar(role: preview, size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  key: const Key('role.name'),
                  controller: _name,
                  autofocus: true,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(hintText: 'Name, e.g. Docs writer'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final c in kCustomRoleColors)
                _Pick(
                  key: Key('role.color.$c'),
                  label: 'Colour',
                  selected: c == _color,
                  onTap: () => setState(() => _color = c),
                  child: Container(
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(color: Color(c), shape: BoxShape.circle),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final a in AvatarAccessory.values)
                _Pick(
                  key: Key('role.accessory.${a.name}'),
                  label: a.name,
                  selected: a == _accessory,
                  onTap: () => setState(() => _accessory = a),
                  child: AgentAvatar(role: preview.copyWith(accessory: a), size: 22),
                ),
            ],
          ),
          const SizedBox(height: 14),
          TextField(
            key: const Key('role.prompt'),
            controller: _prompt,
            minLines: 4,
            maxLines: 8,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(hintText: 'What this role does and how it works'),
          ),
          const SizedBox(height: 4),
          Text(
            '$tokens / $kMaxRolePromptTokens tokens',
            key: const Key('role.tokens'),
            style: TextStyle(
              fontSize: 12,
              color: tokens > kMaxRolePromptTokens ? AgentColors.blockedText : AppColors.textMuted,
            ),
          ),
          const SizedBox(height: 12),
          const Text('Tools', style: TextStyle(fontSize: 13, color: AppColors.textMuted)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final t in kCustomRoleTools)
                FilterChip(
                  key: Key('role.tool.$t'),
                  label: Text(t),
                  selected: _tools.contains(t),
                  onSelected: (on) => setState(() => on ? _tools.add(t) : _tools.remove(t)),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _tools.contains('Edit') || _tools.contains('Write')
                ? 'Can change code: works in its own worktree and runs the project checks.'
                : 'Read only: can be assigned to review or explain, not to code.',
            style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Expanded(
                child: Text('Model', style: TextStyle(fontSize: 13, color: AppColors.textMuted)),
              ),
              DropdownButton<ModelTier>(
                key: const Key('role.model'),
                value: _model,
                items: [for (final t in ModelTier.values) DropdownMenuItem(value: t, child: Text(t.name))],
                onChanged: (t) => setState(() => _model = t ?? _model),
              ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              key: const Key('role.error'),
              style: const TextStyle(fontSize: 13, color: AgentColors.blockedText),
            ),
          ],
        ],
      ),
      footer: Row(
        children: [
          if (widget.role != null)
            TextButton(key: const Key('role.delete'), onPressed: _delete, child: const Text('Delete')),
          const Spacer(),
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          const SizedBox(width: 8),
          FilledButton(key: const Key('role.save'), onPressed: _save, child: const Text('Save role')),
        ],
      ),
    );
  }
}

class _Pick extends StatelessWidget {
  const _Pick({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.child,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    selected: selected,
    button: true,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadii.md),
      child: Container(
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadii.md),
          border: Border.all(color: selected ? AppColors.accent : AppColors.border),
        ),
        child: child,
      ),
    ),
  );
}
