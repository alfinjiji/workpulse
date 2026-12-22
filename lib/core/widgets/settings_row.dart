import 'package:material_ui/material_ui.dart';

import '../layout/phone_scope.dart';
import '../theme/app_theme.dart';

/// Title + description on the left, a control on the right.
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.title,
    this.subtitle,
    required this.trailing,
    this.compact = false,
  });

  final String title;
  final String? subtitle;
  final Widget trailing;

  /// The control is icon-sized (a menu, a swatch), so it stays beside the
  /// text on a phone too.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        if (subtitle != null) ...[
          const SizedBox(height: 3),
          Text(subtitle!, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: LayoutBuilder(
        builder: (context, box) {
          // On a phone, buttons and pickers go under the text; switches stay beside it.
          final inline =
              box.maxWidth >= 480 ||
              compact ||
              trailing is SettingsSwitch ||
              trailing is Switch ||
              trailing is Icon;
          if (inline) {
            return Row(
              children: [
                Expanded(child: text),
                const SizedBox(width: 16),
                trailing,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              text,
              const SizedBox(height: 10),
              Align(alignment: Alignment.centerLeft, child: trailing),
            ],
          );
        },
      ),
    );
  }
}

/// A labelled switch with the row's title as its semantic label.
class SettingsSwitch extends StatelessWidget {
  const SettingsSwitch({super.key, required this.label, required this.value, required this.onChanged});

  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    child: Switch(
      key: Key('switch.$label'),
      value: value,
      onChanged: onChanged,
      activeTrackColor: AppColors.accent,
      inactiveTrackColor: AppColors.navActive,
    ),
  );
}

/// A compact dropdown of `T` values with labels.
class SettingsSelect<T> extends StatelessWidget {
  const SettingsSelect({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    child: Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: AppColors.input,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: AppColors.borderInput),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          dropdownColor: AppColors.surface,
          style: const TextStyle(fontSize: 13, color: AppColors.text, fontFamily: AppFonts.sans),
          items: [for (final e in options.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: (v) => v == null ? null : onChanged(v),
        ),
      ),
    ),
  );
}

/// A titled settings group: rows in a bordered card, with dividers.
class SettingsSection extends StatelessWidget {
  const SettingsSection({super.key, required this.title, this.subtitle, this.action, required this.children});

  final String title;
  final String? subtitle;
  final Widget? action;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => isPhone(context) ? _phone() : _desktop();

  /// On a phone the app bar names the screen, so the group gets a small
  /// heading, its action goes under the description, and the card is the
  /// same as the phone's other grouped lists.
  Widget _phone() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 12, 4, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title.toUpperCase(), style: AppText.overline.copyWith(color: AppColors.textFaint)),
            if (subtitle != null) ...[
              const SizedBox(height: 6),
              Text(subtitle!, style: const TextStyle(fontSize: 13, height: 1.35, color: AppColors.textMuted)),
            ],
            if (action != null) ...[const SizedBox(height: 12), action!],
          ],
        ),
      ),
      if (children.isNotEmpty)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          decoration: BoxDecoration(
            color: AppColors.surface,
            border: Border.all(color: AppColors.borderStrong),
            borderRadius: BorderRadius.circular(AppRadii.xl),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, c) in children.indexed) ...[if (i > 0) const Divider(height: 1), c],
            ],
          ),
        ),
    ],
  );

  Widget _desktop() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                if (subtitle != null) ...[
                  const SizedBox(height: 4),
                  Text(subtitle!, style: const TextStyle(fontSize: 13, color: AppColors.textMuted)),
                ],
              ],
            ),
          ),
          ?action,
        ],
      ),
      const SizedBox(height: 12),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
        decoration: BoxDecoration(
          color: AppColors.column,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(AppRadii.xl),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, c) in children.indexed) ...[if (i > 0) const Divider(), c],
          ],
        ),
      ),
    ],
  );
}
