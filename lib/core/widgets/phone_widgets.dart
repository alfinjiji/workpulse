import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// A muted, centred message with an optional action (empty lists, states).
class PhoneEmpty extends StatelessWidget {
  const PhoneEmpty({super.key, required this.icon, required this.title, this.text, this.action});

  final IconData icon;
  final String title;
  final String? text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 40, color: AppColors.textFaint),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          if (text != null) ...[
            const SizedBox(height: 6),
            Text(
              text!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textMuted),
            ),
          ],
          if (action != null) ...[const SizedBox(height: 16), action!],
        ],
      ),
    ),
  );
}

/// The small upper-case heading over a group of rows.
class PhoneSectionTitle extends StatelessWidget {
  const PhoneSectionTitle(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
    child: Row(
      children: [
        Expanded(
          child: Text(text.toUpperCase(), style: AppText.overline.copyWith(color: AppColors.textFaint)),
        ),
        ?trailing,
      ],
    ),
  );
}

/// Rows in one rounded, bordered group, divided by hairlines.
class PhoneGroup extends StatelessWidget {
  const PhoneGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadii.xl),
      border: Border.all(color: AppColors.borderStrong),
    ),
    child: Material(
      type: MaterialType.transparency,
      child: Column(
        children: [
          for (final (i, c) in children.indexed) ...[
            if (i > 0) const Divider(height: 1, thickness: 1, color: AppColors.border),
            c,
          ],
        ],
      ),
    ),
  );
}

/// A rounded filter or section chip (40 dp high), as in the phone design.
class PhoneChip extends StatelessWidget {
  const PhoneChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.count,
    this.dot,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int? count;
  final Color? dot;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    button: true,
    child: Material(
      color: selected ? AppColors.accentBg : Colors.transparent,
      shape: StadiumBorder(
        side: BorderSide(color: selected ? const Color(0xFF3B5BA8) : AppColors.borderInput),
      ),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (dot != null) ...[
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 8),
                ],
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? AppColors.textStrong : AppColors.textSecondary,
                  ),
                ),
                if (count != null) ...[
                  const SizedBox(width: 6),
                  Text('$count', style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// A horizontally scrolling row of [PhoneChip]s.
class PhoneChipBar extends StatelessWidget {
  const PhoneChipBar({
    super.key,
    required this.children,
    this.padding = const EdgeInsets.fromLTRB(16, 8, 16, 8),
  });

  final List<Widget> children;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 56,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: padding,
      itemCount: children.length,
      separatorBuilder: (_, _) => const SizedBox(width: 8),
      itemBuilder: (_, i) => Center(child: children[i]),
    ),
  );
}
