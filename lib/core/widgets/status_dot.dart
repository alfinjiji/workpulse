import 'package:material_ui/material_ui.dart';

class StatusDot extends StatelessWidget {
  const StatusDot(this.color, {super.key, this.size = 8, this.glow = false});

  final Color color;
  final double size;
  final bool glow;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      boxShadow: glow ? [BoxShadow(color: color.withValues(alpha: .2), spreadRadius: 3)] : null,
    ),
  );
}
