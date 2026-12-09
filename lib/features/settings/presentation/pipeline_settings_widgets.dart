import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../../deployments/presentation/deployments_providers.dart';

/// Shared bits of the Settings → Pipelines editors (#60).

/// The priority classes as the editors name them.
String priorityClassLabel(String cls) => switch (cls) {
  prodDeploy => 'Prod deploy',
  stagingDeploy => 'Staging deploy',
  ciMain => 'CI on main',
  ciPr => 'CI on PRs',
  otherClass => 'Other',
  _ => cls,
};

/// "Applied v4", "Pending (host offline)" … for a host's config; its colour.
(String, Color) configStatus(RunnerHost h) {
  if (h.configPushError case final e?) return ('Not applied: $e', AppColors.dangerText);
  if (h.configPushPending) return ('Pending (host offline)', AppColors.warning);
  final v = h.configVersion;
  final applied = h.status?.appliedConfigVersion;
  if (v == null) {
    return (applied == null ? 'Config not pushed yet' : 'Applied v$applied', AppColors.textMuted);
  }
  if (applied == v) return ('Applied v$v', AppColors.success);
  return ('Pushed v$v · applying…', AppColors.warning);
}

/// A small pill with [configStatus].
class ConfigStatusPill extends StatelessWidget {
  const ConfigStatusPill(this.host, {super.key});
  final RunnerHost host;

  @override
  Widget build(BuildContext context) {
    final (text, color) = configStatus(host);
    return StatusPill(label: text, fg: color, bg: color.withValues(alpha: 0.12), dot: color);
  }
}

/// A labelled number field with an inline error.
class NumberField extends StatelessWidget {
  const NumberField({
    super.key,
    required this.fieldKey,
    required this.label,
    required this.controller,
    this.error,
    this.suffix,
    this.hint,
    this.decimal = false,
    this.width = 150,
    this.enabled = true,
  });

  final String fieldKey;
  final String label;
  final TextEditingController controller;
  final String? error;
  final String? suffix;
  final String? hint;
  final bool decimal;
  final double width;
  final bool enabled;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        FieldLabel(label),
        TextField(
          key: Key(fieldKey),
          controller: controller,
          enabled: enabled,
          keyboardType: TextInputType.numberWithOptions(decimal: decimal),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(decimal ? r'[0-9.]' : '[0-9]'))],
          style: const TextStyle(fontSize: 14),
          decoration: InputDecoration(
            isDense: true,
            suffixText: suffix,
            hintText: hint,
            errorText: error,
            errorMaxLines: 3,
          ),
        ),
      ],
    ),
  );
}

/// Parses an int field; null when empty or not a number.
int? intOf(TextEditingController c) => int.tryParse(c.text.trim());

/// Parses a decimal field; null when empty or not a number.
double? doubleOf(TextEditingController c) => double.tryParse(c.text.trim());

/// `2`, `1.5` (no trailing `.0`).
String fmtNum(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

/// Pushes the config of each of [hostIds] (after a project or the queue
/// changed) and says how it went in a snackbar: applied, pending (offline)
/// or the reason it was refused.
Future<void> applyToHosts(BuildContext context, WidgetRef ref, Iterable<String> hostIds, String what) async {
  final repo = ref.read(runnerHostRepoProvider);
  final messenger = ScaffoldMessenger.of(context);
  final hosts = {for (final h in ref.read(runnerHostsProvider).value ?? const <RunnerHost>[]) h.id: h};
  final ids = [
    for (final id in hostIds)
      if (hosts[id]?.enabled ?? false) id,
  ];
  if (ids.isEmpty) {
    messenger.showSnackBar(SnackBar(content: Text('$what saved')));
    return;
  }
  final results = await Future.wait([for (final id in ids) repo.applyConfig(id)]);
  final parts = <String>[];
  for (final (i, r) in results.indexed) {
    final name = hosts[ids[i]]?.name ?? ids[i];
    parts.add(switch (r) {
      Ok(value: final v?) => '$name: v$v',
      Ok() => '$name: pending (host offline)',
      Err(:final error) => '$name: ${error.message}',
    });
  }
  messenger.showSnackBar(SnackBar(content: Text('$what saved · ${parts.join(' · ')}')));
}

/// A group title and its explanation inside an editor.
class SettingsHeading extends StatelessWidget {
  const SettingsHeading(this.title, this.subtitle, {super.key});
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        const SizedBox(height: 2),
        Text(subtitle, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
      ],
    ),
  );
}

/// An error under a group of fields.
class FieldErrorLine extends StatelessWidget {
  const FieldErrorLine(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Text(text, style: const TextStyle(fontSize: 12, color: AppColors.dangerText)),
  );
}
