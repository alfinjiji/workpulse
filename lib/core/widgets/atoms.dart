import 'package:material_ui/material_ui.dart';

import '../layout/phone_scope.dart';

import '../theme/app_theme.dart';

/// Small rounded label, e.g. a card's `backend` chip.
class TagChip extends StatelessWidget {
  const TagChip(
    this.label, {
    super.key,
    this.fg = AppColors.textSecondary,
    this.border = AppColors.borderInput,
    this.bg,
  });

  /// Bug-style red chip.
  const TagChip.danger(this.label, {super.key})
    : fg = AppColors.dangerText,
      border = AppColors.dangerBorder,
      bg = null;

  final String label;
  final Color fg;
  final Color border;
  final Color? bg;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: border),
    ),
    child: Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 11, color: fg),
    ),
  );
}

/// A GitHub label in its GitHub colour ([hex] `rrggbb`), toned for the dark
/// theme the way github.com does: tinted fill, stronger border, light text.
/// Without a colour it is a plain [TagChip] (red for `bug`).
class LabelChip extends StatelessWidget {
  const LabelChip(this.label, {super.key, this.hex});

  final String label;
  final String? hex;

  /// The label's colour, or null when [hex] is missing or malformed.
  static Color? colorOf(String? hex) {
    final v = hex == null || hex.length != 6 ? null : int.tryParse(hex, radix: 16);
    return v == null ? null : Color(0xFF000000 | v);
  }

  /// Readable text on the dark theme in the label's hue.
  static Color textOn(Color c) {
    final hsl = HSLColor.fromColor(c);
    return hsl.withLightness(hsl.lightness < .72 ? .72 : hsl.lightness).toColor();
  }

  @override
  Widget build(BuildContext context) {
    final c = colorOf(hex);
    if (c == null) return label == 'bug' ? TagChip.danger(label) : TagChip(label);
    return Container(
      constraints: const BoxConstraints(maxWidth: 200),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: c.withValues(alpha: .18),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: c.withValues(alpha: .5)),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: textOn(c)),
      ),
    );
  }
}

/// Filled status pill, e.g. `12/12 passed` or `Approved`.
class StatusPill extends StatelessWidget {
  const StatusPill({super.key, required this.label, required this.fg, required this.bg, this.dot});

  final String label;
  final Color fg;
  final Color bg;
  final Color? dot;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (dot != null) ...[
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
        ],
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: fg),
          ),
        ),
      ],
    ),
  );
}

class InitialsAvatar extends StatelessWidget {
  const InitialsAvatar(this.initials, {super.key, this.size = 22});

  final String initials;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: const BoxDecoration(color: AppColors.avatar, shape: BoxShape.circle),
    child: Text(
      initials,
      style: TextStyle(fontSize: size * .45, fontWeight: FontWeight.w600, color: const Color(0xFFCFD7E3)),
    ),
  );
}

/// Two-letter initials for a GitHub login when we have no display name.
String initialsForLogin(String login, {String? knownLogin, String? knownInitials}) {
  if (login == knownLogin && knownInitials != null) return knownInitials;
  final clean = login.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
  return (clean.length >= 2 ? clean.substring(0, 2) : clean).toUpperCase();
}

/// The search field used in page headers.
class SearchField extends StatelessWidget {
  const SearchField({
    super.key,
    required this.hint,
    required this.onChanged,
    this.width = 240,
    this.controller,
  });

  final String hint;
  final ValueChanged<String> onChanged;
  final double width;
  final TextEditingController? controller;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: 36,
    // Fills the 36 px box so it lines up with 36 px buttons beside it.
    child: TextField(
      controller: controller,
      onChanged: onChanged,
      expands: true,
      maxLines: null,
      textAlignVertical: TextAlignVertical.center,
      style: const TextStyle(fontSize: 13),
      decoration: InputDecoration(
        hintText: hint,
        fillColor: AppColors.column,
        prefixIcon: const Icon(Icons.search, size: 16, color: AppColors.textFaint),
        prefixIconConstraints: const BoxConstraints(minWidth: 34),
        contentPadding: const EdgeInsets.symmetric(vertical: 8),
      ),
    ),
  );
}

/// A pressed/unpressed filter chip, e.g. the Status chips.
class ToggleChip extends StatelessWidget {
  const ToggleChip({super.key, required this.label, required this.selected, required this.onTap, this.count});

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int? count;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    child: Material(
      color: selected ? AppColors.accentBg : AppColors.surface,
      shape: StadiumBorder(side: BorderSide(color: selected ? AppColors.accent : AppColors.borderStrong)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: selected ? AppColors.textStrong : AppColors.textBody,
                ),
              ),
              if (count != null) ...[
                const SizedBox(width: 6),
                Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 12,
                    color: selected ? AppColors.accentSoft : AppColors.textFaint,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

/// Segmented control (e.g. Issue / Draft).
class Segmented<T> extends StatelessWidget {
  const Segmented({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.semanticLabel,
    this.selectedBg = AppColors.navActive,
    this.selectedFg = AppColors.textStrong,
  });

  final Map<T, String> options;
  final T value;
  final ValueChanged<T> onChanged;
  final String? semanticLabel;
  final Color selectedBg;
  final Color selectedFg;

  @override
  Widget build(BuildContext context) => Semantics(
    label: semanticLabel,
    child: Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppColors.input,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: AppColors.borderInput),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final e in options.entries)
            Semantics(
              inMutuallyExclusiveGroup: true,
              checked: e.key == value,
              child: InkWell(
                borderRadius: BorderRadius.circular(7),
                onTap: () => onChanged(e.key),
                child: Container(
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: e.key == value ? selectedBg : null,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Text(
                    e.value,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: e.key == value ? FontWeight.w600 : FontWeight.w500,
                      color: e.key == value ? selectedFg : AppColors.textNav,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

/// Label above a form field.
class FieldLabel extends StatelessWidget {
  const FieldLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      text,
      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
    ),
  );
}

/// A dialog's title row: title (and optional subtitle) on the left, the
/// close button pinned to the top-right corner.
///
/// The title group is one [Expanded], so a subtitle can never leave unused
/// space between itself and the close button.
class DialogHeader extends StatelessWidget {
  const DialogHeader({super.key, required this.title, this.subtitle, this.titleColor, this.onClose});

  final String title;
  final Widget? subtitle;
  final Color? titleColor;

  /// Defaults to closing the dialog.
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('dialog.header'),
    padding: const EdgeInsets.fromLTRB(22, 12, 12, 12),
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: AppColors.borderStrong)),
    ),
    child: Row(
      children: [
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.dialogTitle.copyWith(color: titleColor),
                ),
              ),
              if (subtitle != null) ...[const SizedBox(width: 12), Flexible(child: subtitle!)],
            ],
          ),
        ),
        const SizedBox(width: 8),
        SizedBox.square(
          dimension: 32,
          child: IconButton(
            key: const Key('dialog.close'),
            tooltip: 'Close',
            iconSize: 16,
            padding: EdgeInsets.zero,
            color: AppColors.textMuted,
            onPressed: onClose ?? () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.close),
          ),
        ),
      ],
    ),
  );
}

/// Standard dialog frame: title row with close, body, footer bar.
class AppDialog extends StatelessWidget {
  const AppDialog({
    super.key,
    required this.title,
    required this.body,
    required this.footer,
    this.subtitle,
    this.width = 600,
    this.titleColor,
  });

  final String title;
  final Widget? subtitle;
  final Widget body;
  final Widget footer;
  final double width;
  final Color? titleColor;

  @override
  Widget build(BuildContext context) {
    // A phone gets the whole screen: header, scrolling body, footer at the bottom.
    if (MediaQuery.sizeOf(context).width < kPhoneBreakpoint) {
      return Dialog.fullscreen(
        backgroundColor: AppColors.surface,
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DialogHeader(title: title, subtitle: subtitle, titleColor: titleColor),
              Expanded(
                child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 16), child: body),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                decoration: const BoxDecoration(
                  color: Color(0xFF12171F),
                  border: Border(top: BorderSide(color: AppColors.borderStrong)),
                ),
                child: footer,
              ),
            ],
          ),
        ),
      );
    }
    return _desktop();
  }

  Widget _desktop() => Dialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 56),
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: width),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DialogHeader(title: title, subtitle: subtitle, titleColor: titleColor),
          Flexible(
            child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(22, 20, 22, 20), child: body),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
            decoration: const BoxDecoration(
              color: Color(0xFF12171F),
              border: Border(top: BorderSide(color: AppColors.borderStrong)),
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(AppRadii.xxl)),
            ),
            child: footer,
          ),
        ],
      ),
    ),
  );
}
