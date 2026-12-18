import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/app_settings.dart';
import '../../../core/project_colors.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/agent_avatar.dart';
import '../../../core/widgets/settings_row.dart';
import '../../agents/presentation/agents_controller.dart';
import 'custom_role_dialog.dart';
import 'relay_phones_section.dart';

/// Settings → Agents (#93): the AI provider, model per role, the local
/// model, how much this laptop runs at once, auto-pick and caps per project,
/// and when agents stop and ask.
class AgentsSettings extends ConsumerWidget {
  const AgentsSettings({super.key});

  static const _tiers = {
    ModelTier.local: 'Local model',
    ModelTier.haiku: 'Haiku',
    ModelTier.sonnet: 'Sonnet',
    ModelTier.opus: 'Opus',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    final controller = ref.read(appSettingsProvider.notifier);
    final cli = ref.watch(cliInfoProvider).value;
    final local = ref.watch(localModelAvailableProvider).value ?? false;
    final roles = ref.watch(agentRolesProvider);
    final projects = ref.watch(projectsProvider).value ?? const <Project>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSection(
          title: 'AI provider',
          subtitle: 'Agents use the Claude Code CLI you already have. No API key is stored in WorkPulse.',
          action: TextButton.icon(
            key: const Key('agents.role.new'),
            onPressed: () => showCustomRoleDialog(context, ref),
            icon: const Icon(Icons.add, size: 16),
            label: const Text('New role'),
          ),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Container(
                key: const Key('agents.provider'),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: cli?.isOk ?? false ? AppColors.successBg : AgentColors.blockedBg,
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  border: Border.all(
                    color: cli?.isOk ?? false ? AppColors.successBorder : AppColors.dangerBorder,
                  ),
                ),
                child: Text(
                  switch (cli) {
                    null => 'Looking for Claude Code…',
                    Ok(:final value) =>
                      'Claude Code ${value.version} at ${value.path} · '
                          '${value.signedIn ? 'signed in' : 'not signed in: run claude once to sign in'}',
                    Err() => 'Claude Code not found. Install it and sign in, then come back.',
                  },
                  style: TextStyle(
                    fontSize: 13,
                    color: cli?.isOk ?? false ? AppColors.successText : AgentColors.blockedText,
                  ),
                ),
              ),
            ),
            for (final role in roles)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    AgentAvatar(role: role, size: 24),
                    const SizedBox(width: 12),
                    Expanded(child: Text(role.name, style: const TextStyle(fontSize: 14))),
                    if (role.isCustom)
                      IconButton(
                        key: Key('agents.role.edit.${role.id}'),
                        tooltip: 'Edit ${role.name}',
                        icon: const Icon(Icons.edit_outlined, size: 16),
                        onPressed: () => showCustomRoleDialog(context, ref, role: role),
                      ),
                    SettingsSelect<ModelTier>(
                      key: Key('agents.model.${role.id}'),
                      label: '${role.name} model',
                      value: settings.modelFor(role),
                      options: _tiers,
                      onChanged: (t) =>
                          controller.update((s) => s.copyWith(agentModels: {...s.agentModels, role.id: t})),
                    ),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: 18),
        SettingsSection(
          title: 'Local model',
          subtitle: 'Optional. Triage and lessons run on it; without it they use Haiku.',
          children: [
            SettingsRow(
              title: 'Ollama',
              subtitle: local ? 'Running on localhost:11434' : 'Not running',
              trailing: Icon(
                local ? Icons.check_circle : Icons.remove_circle_outline,
                size: 18,
                color: local ? AppColors.success : AppColors.textMuted,
              ),
            ),
            SettingsRow(
              title: 'Model',
              subtitle: 'Small models keep RAM free for your work.',
              trailing: SettingsSelect<String>(
                label: 'Local model',
                value: settings.agentLocalModel,
                options: const {
                  'qwen3:1.7b': 'qwen3:1.7b (1.1 GB)',
                  'qwen2.5:1.5b': 'qwen2.5:1.5b (1.0 GB)',
                  'qwen2.5:3b': 'qwen2.5:3b (1.9 GB)',
                },
                onChanged: (m) => controller.update((s) => s.copyWith(agentLocalModel: m)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        SettingsSection(
          title: 'This computer',
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Coding agents at once',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                        ),
                      ),
                      Text(
                        '${settings.agentConcurrency}',
                        key: const Key('agents.concurrency.value'),
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  Slider(
                    key: const Key('agents.concurrency'),
                    value: settings.agentConcurrency.toDouble(),
                    min: 1,
                    max: 4,
                    divisions: 3,
                    label: '${settings.agentConcurrency}',
                    onChanged: (v) => controller.update((s) => s.copyWith(agentConcurrency: v.round())),
                  ),
                  Text(
                    settings.agentConcurrency > 2
                        ? 'More than 2 needs more than 8 GB of RAM to stay smooth.'
                        : 'Each coding agent uses about 400 MB of RAM while it runs.',
                    key: const Key('agents.concurrency.note'),
                    style: TextStyle(
                      fontSize: 12,
                      color: settings.agentConcurrency > 2 ? AgentColors.waiting : AppColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            SettingsRow(
              title: 'Pause new runs below 1.2 GB free RAM',
              trailing: SettingsSwitch(
                label: 'Pause on low RAM',
                value: settings.agentPauseLowRam,
                onChanged: (v) => controller.update((s) => s.copyWith(agentPauseLowRam: v)),
              ),
            ),
            SettingsRow(
              title: 'Pause on battery below 30%',
              trailing: SettingsSwitch(
                label: 'Pause on battery',
                value: settings.agentPauseOnBattery,
                onChanged: (v) => controller.update((s) => s.copyWith(agentPauseOnBattery: v)),
              ),
            ),
            SettingsRow(
              title: 'Pause while the CPU is busy',
              subtitle: 'No new step while the CPU stays above 90% for a minute',
              trailing: SettingsSwitch(
                label: 'Pause on busy CPU',
                value: settings.system.pauseAgentsHighCpu,
                onChanged: (v) =>
                    controller.update((s) => s.copyWith(system: s.system.copyWith(pauseAgentsHighCpu: v))),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        SettingsSection(
          title: 'Projects',
          subtitle:
              'Auto-pick lets the principal engineer take spec:approved and agent-ok issues from Backlog.',
          children: [
            for (final p in projects)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    ProjectSwatch(p.id, size: 10),
                    const SizedBox(width: 10),
                    Expanded(child: Text(p.name, style: const TextStyle(fontSize: 14))),
                    Text(
                      '${formatTokens(settings.agentSettingsFor(p.id).budget.perTask)} / task · '
                      '${formatTokens(settings.agentSettingsFor(p.id).budget.perDay)} / day',
                      style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                    ),
                    const SizedBox(width: 12),
                    SettingsSwitch(
                      label: 'Auto-pick ${p.name}',
                      value: settings.agentSettingsFor(p.id).autoPick,
                      onChanged: (v) => ref.read(agentActionsProvider).setAutoPick(p.id, v),
                    ),
                  ],
                ),
              ),
            if (projects.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('Link a repository first.', style: TextStyle(color: AppColors.textMuted)),
              ),
          ],
        ),
        const SizedBox(height: 18),
        SettingsSection(
          title: 'When to stop and ask you',
          children: [
            _GateRow(
              label: 'Before a spec becomes an issue',
              value: settings.agentGates.spec,
              onChanged: (v) => controller.update((s) => s.copyWith(agentGates: _gates(s, spec: v))),
            ),
            _GateRow(
              label: 'Before coding starts (approve the plan)',
              value: settings.agentGates.plan,
              onChanged: (v) => controller.update((s) => s.copyWith(agentGates: _gates(s, plan: v))),
            ),
            const _GateRow(label: 'Before merging a PR (always on: agents never merge)', value: true),
            _GateRow(
              label: 'When a task goes over its token budget',
              value: settings.agentGates.budget,
              onChanged: (v) => controller.update((s) => s.copyWith(agentGates: _gates(s, budget: v))),
            ),
          ],
        ),
        const SizedBox(height: 18),
        const RelayPhonesSection(),
      ],
    );
  }

  static GateSettings _gates(AppSettings s, {bool? spec, bool? plan, bool? budget}) => GateSettings(
    spec: spec ?? s.agentGates.spec,
    plan: plan ?? s.agentGates.plan,
    budget: budget ?? s.agentGates.budget,
  );
}

class _GateRow extends StatelessWidget {
  const _GateRow({required this.label, required this.value, this.onChanged});
  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      children: [
        Checkbox(
          key: Key('agents.gate.$label'),
          value: value,
          onChanged: onChanged == null ? null : (v) => onChanged!(v ?? false),
          semanticLabel: label,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: GestureDetector(
            onTap: onChanged == null ? null : () => onChanged!(!value),
            child: Text(label, style: const TextStyle(fontSize: 14)),
          ),
        ),
      ],
    ),
  );
}
