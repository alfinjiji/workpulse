import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../../core/widgets/settings_row.dart';
import '../../deployments/presentation/deployments_providers.dart';
import 'pipeline_settings_widgets.dart';

/// Settings → Pipelines → Queue policy (#60): dispatch mode, class order
/// (highest first), per-class limits, idle timeout and the hosted-minutes
/// budget overflow spends. Shared by every host; Save pushes them all.
class QueuePolicySection extends ConsumerStatefulWidget {
  const QueuePolicySection({super.key});

  @override
  ConsumerState<QueuePolicySection> createState() => _QueuePolicySectionState();
}

class _QueuePolicySectionState extends ConsumerState<QueuePolicySection> {
  PipelineQueueSettings? _loaded;
  late bool _priority;
  late List<String> _order;
  final _limits = {for (final c in priorityClasses) c: TextEditingController()};
  final _idle = TextEditingController();
  final _minutes = TextEditingController();
  final _billing = TextEditingController();
  bool _saving = false;

  /// Filling the fields from the store (in build): no setState then.
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _load(const PipelineQueueSettings());
    for (final c in [..._limits.values, _idle, _minutes, _billing]) {
      c.addListener(() => _syncing ? null : setState(() {}));
    }
  }

  void _load(PipelineQueueSettings q) {
    _priority = q.priorityDispatch;
    _order = [...q.order];
    for (final e in _limits.entries) {
      e.value.text = q.limits[e.key]?.toString() ?? '';
    }
    _idle.text = '${q.idleTimeoutSeconds}';
    _minutes.text = '${q.monthlyMinutes}';
    _billing.text = q.billingAccount ?? '';
  }

  @override
  void dispose() {
    for (final c in [..._limits.values, _idle, _minutes, _billing]) {
      c.dispose();
    }
    super.dispose();
  }

  (PipelineQueueSettings, FieldErrors) _read() {
    final errors = <String, String>{};
    final limits = <String, int>{};
    for (final e in _limits.entries) {
      if (e.value.text.trim().isEmpty) continue;
      final v = intOf(e.value);
      if (v == null) {
        errors['limits'] = 'Enter a number or leave it empty';
      } else {
        limits[e.key] = v;
      }
    }
    final idle = intOf(_idle);
    if (idle == null) errors['idleTimeoutSeconds'] = 'Enter a number';
    final minutes = intOf(_minutes);
    if (minutes == null) errors['monthlyMinutes'] = 'Enter a number';
    final billing = _billing.text.trim();
    final q = PipelineQueueSettings(
      priorityDispatch: _priority,
      order: _order,
      limits: limits,
      idleTimeoutSeconds: idle ?? 0,
      monthlyMinutes: minutes ?? 0,
      billingAccount: billing.isEmpty ? null : billing,
    );
    return (q, {...validateQueueSettings(q), ...errors});
  }

  void _move(int i, int by) => setState(() {
    final c = _order.removeAt(i);
    _order.insert(i + by, c);
  });

  Future<void> _save(PipelineQueueSettings q) async {
    setState(() => _saving = true);
    final r = await ref.read(pipelineQueueStoreProvider).save(q);
    if (!mounted) return;
    switch (r) {
      case Ok():
        _loaded = q;
        final hosts = ref.read(runnerHostsProvider).value ?? const <RunnerHost>[];
        await applyToHosts(context, ref, [for (final h in hosts) h.id], 'Queue policy');
      case Err(:final error):
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message)));
    }
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    // Take the stored policy once it arrives (and after it changes elsewhere).
    final stored = ref.watch(pipelineQueueSettingsProvider).value;
    if (stored != null && stored != _loaded) {
      _loaded = stored;
      _syncing = true;
      _load(stored);
      _syncing = false;
    }
    final (queue, errors) = _read();
    final dirty = queue != (_loaded ?? const PipelineQueueSettings()) || _loaded == null;

    return SettingsSection(
      key: const Key('settings.queue'),
      title: 'Queue policy',
      subtitle: 'How every host orders and limits waiting jobs, and the hosted minutes overflow may use',
      action: FilledButton(
        key: const Key('queue.save'),
        onPressed: errors.isNotEmpty || _saving || !dirty ? null : () => _save(queue),
        child: Text(_saving ? 'Saving…' : 'Save and push'),
      ),
      children: [
        SettingsRow(
          title: 'Dispatch',
          subtitle: _priority
              ? 'Priority: one runner per queued job, highest class first, across projects'
              : 'Simple: every configured slot keeps a runner registered',
          trailing: Segmented<bool>(
            key: const Key('queue.dispatch'),
            options: const {false: 'Simple', true: 'Priority'},
            value: _priority,
            onChanged: (v) => setState(() => _priority = v),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SettingsHeading('Class order and limits', 'Highest priority first; empty limit = none'),
              for (final (i, cls) in _order.indexed)
                Padding(
                  key: Key('queue.class.$cls'),
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 24,
                        child: Text(
                          '${i + 1}',
                          style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
                        ),
                      ),
                      SizedBox(
                        width: 160,
                        child: Text(priorityClassLabel(cls), style: const TextStyle(fontSize: 14)),
                      ),
                      IconButton(
                        key: Key('queue.up.$cls'),
                        tooltip: 'Move ${priorityClassLabel(cls)} up',
                        icon: const Icon(Icons.arrow_upward, size: 16),
                        onPressed: i == 0 ? null : () => _move(i, -1),
                      ),
                      IconButton(
                        key: Key('queue.down.$cls'),
                        tooltip: 'Move ${priorityClassLabel(cls)} down',
                        icon: const Icon(Icons.arrow_downward, size: 16),
                        onPressed: i == _order.length - 1 ? null : () => _move(i, 1),
                      ),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 120,
                        child: TextField(
                          key: Key('queue.limit.$cls'),
                          controller: _limits[cls],
                          style: const TextStyle(fontSize: 14),
                          decoration: const InputDecoration(isDense: true, hintText: 'No limit'),
                        ),
                      ),
                    ],
                  ),
                ),
              if (errors['limits'] case final e?) FieldErrorLine(e, key: const Key('queue.error.limits')),
              const SizedBox(height: 12),
              Wrap(
                spacing: 16,
                runSpacing: 12,
                children: [
                  NumberField(
                    fieldKey: 'queue.idleTimeoutSeconds',
                    label: 'Idle runner timeout',
                    controller: _idle,
                    error: errors['idleTimeoutSeconds'],
                    suffix: 's',
                    width: 170,
                  ),
                  NumberField(
                    fieldKey: 'queue.monthlyMinutes',
                    label: 'Hosted minutes / month',
                    controller: _minutes,
                    error: errors['monthlyMinutes'],
                    suffix: 'min',
                    width: 190,
                  ),
                  SizedBox(
                    width: 220,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const FieldLabel('Billing account'),
                        TextField(
                          key: const Key('queue.billingAccount'),
                          controller: _billing,
                          style: const TextStyle(fontSize: 14),
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: "Each repo's owner",
                            errorText: errors['billingAccount'],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
