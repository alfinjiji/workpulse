import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';

/// Amber from [warn], red from [bad] (fractions 0–1).
Color loadColor(double v, {double warn = .6, double bad = .9}) =>
    v >= bad ? AppColors.danger : (v >= warn ? AppColors.warning : AppColors.accent);

/// A bordered box with a bold title and an optional muted note on the right.
class SystemBox extends StatelessWidget {
  const SystemBox({super.key, required this.title, this.note, required this.child, this.action});
  final String title;
  final String? note;
  final Widget child;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.column,
      border: Border.all(color: AppColors.border),
      borderRadius: BorderRadius.circular(AppRadii.xl),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                note ?? '',
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
            ),
            if (action != null) ...[const SizedBox(width: 8), action!],
          ],
        ),
        const SizedBox(height: 12),
        child,
      ],
    ),
  );
}

/// Boxes side by side when there is room, stacked otherwise.
class BoxGrid extends StatelessWidget {
  const BoxGrid({super.key, required this.children, this.minWidth = 340});
  final List<Widget> children;
  final double minWidth;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final cols = math.max(1, math.min(children.length, (c.maxWidth / minWidth).floor()));
      final w = (c.maxWidth - (cols - 1) * 16) / cols;
      return Wrap(
        spacing: 16,
        runSpacing: 16,
        children: [for (final child in children) SizedBox(width: w, child: child)],
      );
    },
  );
}

/// A label on the left, a value on the right, a hairline below.
class InfoRow extends StatelessWidget {
  const InfoRow(this.label, this.value, {super.key, this.valueWidget, this.last = false});
  final String label;
  final String value;
  final Widget? valueWidget;
  final bool last;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(vertical: 6),
    decoration: BoxDecoration(
      border: last ? null : const Border(bottom: BorderSide(color: AppColors.border)),
    ),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
          ),
        ),
        const SizedBox(width: 12),
        valueWidget ?? Text(value, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      ],
    ),
  );
}

/// A thin bar filled to [value] (0–1).
class MeterBar extends StatelessWidget {
  const MeterBar(this.value, {super.key, this.color, this.height = 6});
  final double value;
  final Color? color;
  final double height;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(height / 2),
    child: SizedBox(
      height: height,
      child: LinearProgressIndicator(
        value: value.clamp(0, 1).toDouble(),
        color: color ?? loadColor(value),
        backgroundColor: const Color(0xFF252D39),
      ),
    ),
  );
}

/// A small line chart of [values] (0–1, oldest first).
class Sparkline extends StatelessWidget {
  const Sparkline(this.values, {super.key, this.color = AppColors.accent, this.height = 26});
  final List<double> values;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    width: double.infinity,
    child: CustomPaint(painter: _SparkPainter(values, color)),
  );
}

class _SparkPainter extends CustomPainter {
  _SparkPainter(this.values, this.color);
  final List<double> values;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final path = Path();
    for (var i = 0; i < values.length; i++) {
      final x = i / (values.length - 1) * size.width;
      final y = size.height - values[i].clamp(0, 1) * size.height;
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    final fill = Path.from(path)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(fill, Paint()..color = color.withValues(alpha: .16));
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(_SparkPainter old) => old.values != values || old.color != color;
}

/// Stacked areas (each series a list of 0–1 values, same length), drawn
/// bottom-up in order, with faint 25% gridlines.
class StackedChart extends StatelessWidget {
  const StackedChart({super.key, required this.series, required this.colors, this.height = 120, this.label});
  final List<List<double>> series;
  final List<Color> colors;
  final double height;
  final String? label;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    child: SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(painter: _StackPainter(series, colors)),
    ),
  );
}

class _StackPainter extends CustomPainter {
  _StackPainter(this.series, this.colors);
  final List<List<double>> series;
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = AppColors.border
      ..strokeWidth = 1;
    for (var i = 1; i < 4; i++) {
      final y = size.height * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    if (series.isEmpty || series.first.length < 2) return;
    final n = series.first.length;
    var base = List<double>.filled(n, 0);
    for (var s = 0; s < series.length; s++) {
      final top = [
        for (var i = 0; i < n; i++) (base[i] + (i < series[s].length ? series[s][i] : 0)).clamp(0.0, 1.0),
      ];
      final path = Path();
      for (var i = 0; i < n; i++) {
        final x = i / (n - 1) * size.width;
        final y = size.height - top[i] * size.height;
        i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
      }
      for (var i = n - 1; i >= 0; i--) {
        path.lineTo(i / (n - 1) * size.width, size.height - base[i] * size.height);
      }
      path.close();
      canvas.drawPath(path, Paint()..color = colors[s % colors.length].withValues(alpha: .55));
      base = top;
    }
  }

  @override
  bool shouldRepaint(_StackPainter old) => old.series != series;
}

/// A charge ring with the percentage in the middle.
class ChargeRing extends StatelessWidget {
  const ChargeRing({super.key, required this.percent, this.size = 96});
  final int percent;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = percent <= 15 ? AppColors.danger : (percent <= 30 ? AppColors.warning : AppColors.success);
    return Semantics(
      label: 'Battery $percent percent',
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            SizedBox.expand(
              child: CircularProgressIndicator(
                value: percent / 100,
                strokeWidth: 8,
                color: c,
                backgroundColor: const Color(0xFF252D39),
              ),
            ),
            Text('$percent%', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }
}

/// Muted explanatory line.
class Hint extends StatelessWidget {
  const Hint(this.text, {super.key, this.color = AppColors.textFaint});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Text(text, style: TextStyle(fontSize: 12, color: color)),
  );
}

/// Section heading between boxes.
class SectionHeading extends StatelessWidget {
  const SectionHeading(this.title, {super.key, this.action});
  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(0, 24, 0, 10),
    child: Row(
      children: [
        Expanded(
          child: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        ),
        ?action,
      ],
    ),
  );
}

/// A simple table in a bordered box. Cells are text or widgets.
class SystemTable extends StatelessWidget {
  const SystemTable({super.key, required this.header, required this.rows, this.flex});
  final List<String> header;
  final List<List<Object>> rows;
  final List<int>? flex;

  @override
  Widget build(BuildContext context) {
    Widget cell(Object v, {bool head = false}) => v is Widget
        ? Align(alignment: Alignment.centerLeft, child: v)
        : Text(
            head ? '$v'.toUpperCase() : '$v',
            style: head
                ? const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: .6,
                    color: AppColors.textFaint,
                  )
                : const TextStyle(fontSize: 13),
          );
    return Container(
      decoration: BoxDecoration(
        color: AppColors.column,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      child: Column(
        children: [
          for (final (i, r) in [header, ...rows].indexed) ...[
            if (i > 0) const Divider(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  for (final (j, v) in r.indexed)
                    Expanded(
                      flex: flex?[j] ?? 1,
                      child: cell(v, head: i == 0),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
