import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../deployments/presentation/deployments_providers.dart';
import 'pipeline_settings_widgets.dart';

/// The overflow modes the editor offers (config.json `repos[].overflow.mode`).
enum _OverflowMode { off, noHostOnline, wait, always }

/// Settings → Pipelines → a project → Edit (#60): CI provider, where its
/// jobs run (any capable host, by runner class, pinned hosts or GitHub-hosted
/// only), max parallel and overflow. Save stores the project and pushes the
/// config of every host it ran on or may run on now.
class ProjectPipelineDialog extends ConsumerStatefulWidget {
  const ProjectPipelineDialog({super.key, required this.project, required this.settings});
  final Project project;
  final PipelineProject settings;

  @override
  ConsumerState<ProjectPipelineDialog> createState() => _ProjectPipelineDialogState();
}

class _ProjectPipelineDialogState extends ConsumerState<ProjectPipelineDialog> {
  late HostMode _mode;
  late List<String> _labels;
  late List<String> _pinned;
  late _OverflowMode _overflow;
  late final _maxParallel = TextEditingController();
  late final _wait = TextEditingController();
  late final _reserve = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final p = widget.settings;
    _mode = p.hostMode;
    _labels = [...p.hostLabels];
    _pinned = [...p.pinnedHostIds];
    _overflow = switch (p.overflow) {
      NeverOverflow() => _OverflowMode.off,
      NoHostOnlineOverflow() => _OverflowMode.noHostOnline,
      OverflowAfterWait() => _OverflowMode.wait,
      AlwaysOverflow() => _OverflowMode.always,
    };
    _maxParallel.text = '${p.maxParallel}';
    _wait.text =
        '${switch (p.overflow) {
          OverflowAfterWait(:final wait) => wait.inMinutes,
          NoHostOnlineOverflow(:final grace) => grace.inMinutes,
          _ => 10,
        }}';
    _reserve.text = '${p.overflowMinutesReserve ?? 500}';
    for (final c in [_maxParallel, _wait, _reserve]) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    _maxParallel.dispose();
    _wait.dispose();
    _reserve.dispose();
    super.dispose();
  }

  (PipelineProject, FieldErrors) _read(List<RunnerHost> hosts, List<String> allClasses) {
    final errors = <String, String>{};
    final max = intOf(_maxParallel);
    if (max == null) errors['maxParallel'] = 'Enter a number';
    final wait = intOf(_wait);
    if (wait == null && (_overflow == _OverflowMode.wait || _overflow == _OverflowMode.noHostOnline)) {
      errors['waitMinutes'] = 'Enter a number';
    }
    final reserve = intOf(_reserve);
    if (reserve == null) errors['minutesReserve'] = 'Enter a number';
    final minutes = Duration(minutes: wait ?? 0);
    final p = widget.settings.copyWith(
      provider: CiProviderKind.githubActions,
      hostMode: _mode,
      // Any capable: every class any host serves.
      hostLabels: _mode == HostMode.pool ? allClasses : _labels,
      pinnedHostIds: _mode == HostMode.pinned ? _pinned : const [],
      maxParallel: max ?? 0,
      overflow: switch (_overflow) {
        _OverflowMode.off => const OverflowPolicy.never(),
        _OverflowMode.noHostOnline => OverflowPolicy.noHostOnline(minutes),
        _OverflowMode.wait => OverflowPolicy.afterWait(minutes),
        _OverflowMode.always => const OverflowPolicy.always(),
      },
      overflowMinutesReserve: () => reserve ?? 0,
    );
    return (p, {...validatePipelineProject(p, hosts), ...errors});
  }

  Future<void> _save(PipelineProject p, List<RunnerHost> hosts) async {
    setState(() => (_saving = true, _error = null));
    final before = hostsServing(widget.settings, hosts);
    final r = await ref.read(pipelineProjectStoreProvider).save(p);
    if (!mounted) return;
    switch (r) {
      case Ok():
        final affected = {...before, ...hostsServing(p, hosts)};
        await applyToHosts(context, ref, affected, widget.project.label);
        if (mounted) Navigator.of(context).pop();
      case Err(:final error):
        setState(() => (_saving = false, _error = error.message));
    }
  }

  @override
  Widget build(BuildContext context) {
    final hosts = ref.watch(runnerHostsProvider).value ?? const <RunnerHost>[];
    final allClasses = {'wp-ci', 'wp-deploy', for (final h in hosts) ...h.labels}.toList();
    final (project, errors) = _read(hosts, allClasses);
    const gap = SizedBox(height: 18);
    final waits = _overflow == _OverflowMode.wait || _overflow == _OverflowMode.noHostOnline;

    return AppDialog(
      title: '${widget.project.label} pipelines',
      subtitle: Text(
        widget.settings.repo.fullName,
        style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
      ),
      width: 620,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SettingsHeading('Provider', 'The CI system its pipelines run on'),
          Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: 260,
              child: DropdownButtonFormField<CiProviderKind>(
                key: const Key('projectPipeline.provider'),
                initialValue: CiProviderKind.githubActions,
                isExpanded: true,
                dropdownColor: AppColors.surface,
                style: const TextStyle(fontSize: 14, color: AppColors.text),
                items: const [
                  DropdownMenuItem(value: CiProviderKind.githubActions, child: Text('GitHub Actions')),
                  DropdownMenuItem(
                    enabled: false,
                    value: CiProviderKind.unknown,
                    child: Text('Woodpecker (later)', style: TextStyle(color: AppColors.textFaint)),
                  ),
                ],
                onChanged: (_) {},
              ),
            ),
          ),
          gap,
          const SettingsHeading('Hosts', 'Where its CI and deploy jobs run'),
          Segmented<HostMode>(
            key: const Key('projectPipeline.hostMode'),
            options: const {
              HostMode.pool: 'Any capable',
              HostMode.labels: 'Labels',
              HostMode.pinned: 'Pinned',
              HostMode.hostedOnly: 'GitHub-hosted',
            },
            value: _mode,
            onChanged: (m) => setState(() {
              _mode = m;
              if (m == HostMode.labels && _labels.isEmpty) _labels = [...allClasses];
            }),
          ),
          const SizedBox(height: 10),
          switch (_mode) {
            HostMode.pool => const Text(
              'Any enabled host that serves one of its runner classes',
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
            HostMode.hostedOnly => const Text(
              'Only GitHub-hosted runners; no WorkPulse host serves it',
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
            HostMode.labels => Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final l in allClasses)
                  ToggleChip(
                    key: Key('projectPipeline.label.$l'),
                    label: l,
                    selected: _labels.contains(l),
                    onTap: () => setState(
                      () =>
                          _labels = _labels.contains(l) ? [..._labels.where((x) => x != l)] : [..._labels, l],
                    ),
                  ),
              ],
            ),
            HostMode.pinned =>
              hosts.isEmpty
                  ? const Text(
                      'No runner hosts yet: add one under Hosts',
                      style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                    )
                  : Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final h in hosts)
                          ToggleChip(
                            key: Key('projectPipeline.pin.${h.id}'),
                            label: h.enabled ? h.name : '${h.name} (disabled)',
                            selected: _pinned.contains(h.id),
                            onTap: () => setState(
                              () => _pinned = _pinned.contains(h.id)
                                  ? [..._pinned.where((x) => x != h.id)]
                                  : [..._pinned, h.id],
                            ),
                          ),
                      ],
                    ),
          },
          for (final k in ['hostLabels', 'pinnedHostIds'])
            if (errors[k] case final e?) FieldErrorLine(e, key: Key('projectPipeline.error.$k')),
          gap,
          Align(
            alignment: Alignment.centerLeft,
            child: NumberField(
              fieldKey: 'projectPipeline.maxParallel',
              label: 'Max parallel jobs',
              controller: _maxParallel,
              error: errors['maxParallel'],
              width: 170,
            ),
          ),
          gap,
          const SettingsHeading(
            'Overflow',
            'Run on GitHub-hosted runners when no WorkPulse host can take its jobs',
          ),
          Wrap(
            spacing: 16,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              SizedBox(
                width: 230,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const FieldLabel('Mode'),
                    DropdownButtonFormField<_OverflowMode>(
                      key: const Key('projectPipeline.overflow'),
                      initialValue: _overflow,
                      isExpanded: true,
                      dropdownColor: AppColors.surface,
                      style: const TextStyle(fontSize: 14, color: AppColors.text),
                      items: [
                        const DropdownMenuItem(value: _OverflowMode.off, child: Text('Off')),
                        const DropdownMenuItem(
                          value: _OverflowMode.noHostOnline,
                          child: Text('No host online'),
                        ),
                        const DropdownMenuItem(value: _OverflowMode.wait, child: Text('Waited over N min')),
                        if (_overflow == _OverflowMode.always)
                          const DropdownMenuItem(value: _OverflowMode.always, child: Text('Always')),
                      ],
                      onChanged: (m) => setState(() => _overflow = m ?? _overflow),
                    ),
                  ],
                ),
              ),
              NumberField(
                fieldKey: 'projectPipeline.waitMinutes',
                label: 'Wait',
                controller: _wait,
                error: errors['waitMinutes'],
                suffix: 'min',
                width: 120,
                enabled: waits,
              ),
              NumberField(
                fieldKey: 'projectPipeline.minutesReserve',
                label: 'Keep hosted minutes',
                controller: _reserve,
                error: errors['minutesReserve'],
                suffix: 'min',
                width: 170,
              ),
            ],
          ),
          if (_error case final e?) FieldErrorLine(e, key: const Key('projectPipeline.error')),
        ],
      ),
      footer: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          const SizedBox(width: 8),
          FilledButton(
            key: const Key('projectPipeline.save'),
            onPressed: errors.isNotEmpty || _saving ? null : () => _save(project, hosts),
            child: Text(_saving ? 'Saving…' : 'Save and push'),
          ),
        ],
      ),
    );
  }
}
