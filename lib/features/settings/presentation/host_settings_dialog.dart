import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../../core/widgets/settings_row.dart';
import 'pipeline_settings_widgets.dart';

/// Settings → Pipelines → Hosts → Edit (#60): slot mode, per-job budget,
/// host reserve, gate thresholds, reserved slots per class, runner classes,
/// enabled and drain. Save stores them and pushes the host's config.json;
/// an unreachable host shows "Pending" and gets it once it is back.
class HostSettingsDialog extends ConsumerStatefulWidget {
  const HostSettingsDialog({super.key, required this.host});
  final RunnerHost host;

  @override
  ConsumerState<HostSettingsDialog> createState() => _HostSettingsDialogState();
}

class _HostSettingsDialogState extends ConsumerState<HostSettingsDialog> {
  late SlotsMode _mode;
  late final _slots = TextEditingController();
  late final _cpu = TextEditingController();
  late final _ram = TextEditingController();
  late final _reserveCpu = TextEditingController();
  late final _reserveRam = TextEditingController();
  late final _load = TextEditingController();
  late final _mem = TextEditingController();
  late final _disk = TextEditingController();
  late final Map<String, TextEditingController> _reserved;
  late List<String> _labels;
  late bool _enabled;
  late bool _draining;
  bool _saving = false;
  String? _error;

  RunnerHost get _host => widget.host;
  int? get _cores => switch (_host.status?.capability.cpus ?? _host.probe?.cpus) {
    final c? when c > 0 => c,
    _ => null,
  };
  double? get _ramGb => switch (_host.status?.capability.memoryMb ?? _host.probe?.memoryMb) {
    final m? when m > 0 => m / 1024,
    _ => null,
  };
  int? get _suggested =>
      _host.probe?.suggestedSlots ??
      (_cores != null && _ramGb != null ? autoSlots(cores: _cores!, ramGb: _ramGb!) : null);

  @override
  void initState() {
    super.initState();
    final s = _host.settings ?? const HostSettings();
    final c = s.capacity;
    _mode = c.slotsMode;
    _slots.text = '${c.slots ?? _suggested ?? 1}';
    _cpu.text = fmtNum(c.cpuPerJob);
    _ram.text = fmtNum(c.ramPerJobGb);
    _reserveCpu.text = fmtNum(c.reserveCpu);
    _reserveRam.text = fmtNum(c.reserveRamGb);
    _load.text = fmtNum(c.loadFactor);
    _mem.text = fmtNum(c.maxMemoryUsedPercent);
    _disk.text = fmtNum(c.minDiskFreeGb);
    _reserved = {
      for (final cls in priorityClasses) cls: TextEditingController(text: '${s.reserved[cls] ?? 0}'),
    };
    _labels = [..._host.labels];
    _enabled = _host.enabled;
    _draining = _host.draining;
    for (final c in [_slots, _cpu, _ram, _reserveCpu, _reserveRam, _load, _mem, _disk, ..._reserved.values]) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final c in [_slots, _cpu, _ram, _reserveCpu, _reserveRam, _load, _mem, _disk, ..._reserved.values]) {
      c.dispose();
    }
    super.dispose();
  }

  /// The settings as typed, and field errors (unreadable numbers included).
  (HostSettings, FieldErrors) _read() {
    final errors = <String, String>{};
    double num_(String key, TextEditingController c) {
      final v = doubleOf(c);
      if (v == null) errors[key] = 'Enter a number';
      return v ?? 0;
    }

    final slots = _mode == SlotsMode.fixed ? intOf(_slots) : null;
    final reserved = <String, int>{};
    for (final e in _reserved.entries) {
      final v = intOf(e.value);
      if (v == null) {
        errors['reserved'] = 'Enter a number for each class';
      } else if (v > 0) {
        reserved[e.key] = v;
      }
    }
    final settings = HostSettings(
      capacity: CapacityConfig(
        slotsMode: _mode,
        slots: slots,
        cpuPerJob: num_('cpuPerJob', _cpu),
        ramPerJobGb: num_('ramPerJobGb', _ram),
        reserveCpu: num_('reserveCpu', _reserveCpu),
        reserveRamGb: num_('reserveRamGb', _reserveRam),
        loadFactor: num_('loadFactor', _load),
        maxMemoryUsedPercent: num_('maxMemoryUsedPercent', _mem),
        minDiskFreeGb: num_('minDiskFreeGb', _disk),
      ),
      reserved: reserved,
    );
    return (
      settings,
      {...validateHostSettings(settings, labels: _labels, cores: _cores, ramGb: _ramGb), ...errors},
    );
  }

  Future<void> _save(HostSettings settings) async {
    setState(() => (_saving = true, _error = null));
    final r = await ref
        .read(runnerHostRepoProvider)
        .saveSettings(_host.id, settings: settings, labels: _labels, enabled: _enabled, draining: _draining);
    if (!mounted) return;
    switch (r) {
      case Ok(:final value):
        final messenger = ScaffoldMessenger.of(context);
        Navigator.of(context).pop();
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              value == null
                  ? "${_host.name}: saved. It can't be reached now; WorkPulse pushes the config when it is back"
                  : '${_host.name}: saved and pushed as config v$value',
            ),
          ),
        );
      case Err(:final error):
        setState(() => (_saving = false, _error = error.message));
    }
  }

  @override
  Widget build(BuildContext context) {
    final (settings, errors) = _read();
    final auto = settings.slotCount(cores: _cores, ramGb: _ramGb);
    final classes = {'wp-ci', 'wp-deploy', ..._host.labels}.toList();
    Widget field(
      String key,
      String label,
      TextEditingController c, {
      String? suffix,
      bool decimal = true,
      double width = 150,
    }) => NumberField(
      fieldKey: 'hostSettings.$key',
      label: label,
      controller: c,
      error: errors[key],
      suffix: suffix,
      decimal: decimal,
      width: width,
    );
    const gap = SizedBox(height: 18);

    return AppDialog(
      title: '${_host.name} settings',
      width: 640,
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(children: [ConfigStatusPill(_host, key: const Key('hostSettings.status'))]),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SettingsHeading('Slots', 'How many jobs the host runs at once'),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Segmented<SlotsMode>(
                key: const Key('hostSettings.mode'),
                options: const {SlotsMode.auto: 'Auto', SlotsMode.fixed: 'Fixed'},
                value: _mode,
                onChanged: (m) => setState(() => _mode = m),
              ),
              const SizedBox(width: 16),
              if (_mode == SlotsMode.fixed)
                field('slots', 'Slots', _slots, decimal: false, width: 120)
              else
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    auto == null
                        ? 'From cores and RAM once the host is probed'
                        : '$auto slot${auto == 1 ? '' : 's'} from ${_cores ?? '?'} cores and '
                              '${_ramGb?.round() ?? '?'} GB with the budget below',
                    key: const Key('hostSettings.auto'),
                    style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
                  ),
                ),
              if (_mode == SlotsMode.fixed && _suggested != null)
                Padding(
                  padding: const EdgeInsets.only(left: 12, top: 30),
                  child: TextButton(
                    key: const Key('hostSettings.useSuggested'),
                    onPressed: () => _slots.text = '$_suggested',
                    child: Text('Use suggested ($_suggested)'),
                  ),
                ),
            ],
          ),
          gap,
          const SettingsHeading(
            'Per-job budget',
            'Each job may use this much (its containers are limited to it)',
          ),
          Wrap(
            spacing: 16,
            runSpacing: 12,
            children: [
              field('cpuPerJob', 'CPU per job', _cpu, suffix: 'cores'),
              field('ramPerJobGb', 'RAM per job', _ram, suffix: 'GB'),
            ],
          ),
          gap,
          const SettingsHeading('Host reserve', 'Kept for the host itself when sizing Auto slots'),
          Wrap(
            spacing: 16,
            runSpacing: 12,
            children: [
              field('reserveCpu', 'CPU', _reserveCpu, suffix: 'cores'),
              field('reserveRamGb', 'RAM', _reserveRam, suffix: 'GB'),
            ],
          ),
          gap,
          const SettingsHeading('Thresholds', 'No new jobs start while the host is past any of these'),
          Wrap(
            spacing: 16,
            runSpacing: 12,
            children: [
              field('loadFactor', 'Load factor', _load, suffix: '× cores'),
              field('maxMemoryUsedPercent', 'RAM used', _mem, suffix: '%'),
              field('minDiskFreeGb', 'Disk free at least', _disk, suffix: 'GB', width: 170),
            ],
          ),
          gap,
          const SettingsHeading(
            'Reserved slots',
            'Kept free for a class (and the classes above it) with priority dispatch',
          ),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final cls in priorityClasses)
                NumberField(
                  fieldKey: 'hostSettings.reserved.$cls',
                  label: priorityClassLabel(cls),
                  controller: _reserved[cls]!,
                  width: 108,
                ),
            ],
          ),
          if (errors['reserved'] case final e?)
            FieldErrorLine(e, key: const Key('hostSettings.error.reserved')),
          gap,
          const SettingsHeading('Runner classes', 'The runs-on labels this host serves'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final l in classes)
                ToggleChip(
                  key: Key('hostSettings.label.$l'),
                  label: l,
                  selected: _labels.contains(l),
                  onTap: () => setState(
                    () => _labels = _labels.contains(l) ? [..._labels.where((x) => x != l)] : [..._labels, l],
                  ),
                ),
            ],
          ),
          if (errors['labels'] case final e?) FieldErrorLine(e, key: const Key('hostSettings.error.labels')),
          gap,
          SettingsRow(
            title: 'Enabled',
            subtitle: 'Off: drained on the host and WorkPulse stops reading it',
            trailing: SettingsSwitch(
              label: 'Host enabled',
              value: _enabled,
              onChanged: (v) => setState(() => _enabled = v),
            ),
          ),
          SettingsRow(
            title: 'Drain',
            subtitle: 'No new runners; running jobs finish',
            trailing: SettingsSwitch(
              label: 'Drain host',
              value: _draining,
              onChanged: (v) => setState(() => _draining = v),
            ),
          ),
          if (_error case final e?) FieldErrorLine(e, key: const Key('hostSettings.error')),
        ],
      ),
      footer: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          const SizedBox(width: 8),
          FilledButton(
            key: const Key('hostSettings.save'),
            onPressed: errors.isNotEmpty || _saving ? null : () => _save(settings),
            child: Text(_saving ? 'Saving…' : 'Save and push'),
          ),
        ],
      ),
    );
  }
}
