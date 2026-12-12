import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../theme/app_theme.dart';

/// An agent's avatar (#93): one geometric figure in the role's colour with
/// the role's accessory, inside a ring that shows what the agent is doing.
/// Drawn in code on a 64-unit grid (the design canvas's `Avatar` component),
/// so it stays sharp from 16 to 96 px.
class AgentAvatar extends StatefulWidget {
  const AgentAvatar({super.key, required this.role, this.size = 28, this.state = AgentState.idle});

  final AgentRole role;
  final double size;
  final AgentState state;

  /// The thinking ring rotates unless this is false or reduced motion is on.
  /// Tests turn it off so `pumpAndSettle` never waits on it.
  static bool animate = true;

  static Color ringColor(AgentState state, Color roleColor) => switch (state) {
    AgentState.idle => AppColors.idle,
    AgentState.thinking => AppColors.accent,
    AgentState.working => roleColor,
    AgentState.waiting => AgentColors.waiting,
    AgentState.blocked => AgentColors.blocked,
    AgentState.done => AppColors.success,
  };

  @override
  State<AgentAvatar> createState() => _AgentAvatarState();
}

/// Colours of the agent screens that the app theme doesn't have.
abstract final class AgentColors {
  static const waiting = Color(0xFFF5B83D);
  static const waitingBg = Color(0xFF2A2110);
  static const blocked = Color(0xFFF25F5C);
  static const blockedText = Color(0xFFF28B89);
  static const blockedBg = Color(0xFF2A1414);
}

class _AgentAvatarState extends State<AgentAvatar> with SingleTickerProviderStateMixin {
  AnimationController? _spin;

  bool get _wantsSpin =>
      widget.state == AgentState.thinking && AgentAvatar.animate && !MediaQuery.disableAnimationsOf(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(AgentAvatar old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (_wantsSpin) {
      _spin ??= AnimationController(vsync: this, duration: const Duration(seconds: 2));
      if (!_spin!.isAnimating) _spin!.repeat();
    } else {
      _spin?.stop();
    }
  }

  @override
  void dispose() {
    _spin?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final painter = _AvatarPainter(
      color: Color(widget.role.color),
      accessory: widget.role.accessory,
      state: widget.state,
      spin: _spin,
    );
    return Semantics(
      label: '${widget.role.name}, ${widget.state.name}',
      image: true,
      child: SizedBox.square(
        dimension: widget.size,
        child: CustomPaint(painter: painter),
      ),
    );
  }
}

class _AvatarPainter extends CustomPainter {
  _AvatarPainter({required this.color, required this.accessory, required this.state, this.spin})
    : super(repaint: spin);

  final Color color;
  final AvatarAccessory accessory;
  final AgentState state;
  final Animation<double>? spin;

  static const _base = Color(0xFF0E1116);
  static const _visor = Color(0xFF0B0E13);

  Color get _bg => Color.lerp(_base, color, .2)!;
  Color get _light => Color.lerp(color, const Color(0xFFFFFFFF), .55)!;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 64);
    final fill = Paint()..isAntiAlias = true;
    Paint stroke(Color c, double w, {StrokeCap cap = StrokeCap.butt}) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = cap;

    // Status ring; dashed (and turning) while thinking.
    final ring = stroke(AgentAvatar.ringColor(state, color), 3, cap: StrokeCap.round);
    const center = Offset(32, 32);
    if (state == AgentState.thinking) {
      _dashedCircle(canvas, center, 30, ring, dash: 34, gap: 13, start: (spin?.value ?? 0) * 2 * math.pi);
    } else {
      canvas.drawCircle(center, 30, ring);
    }
    canvas.drawCircle(center, 26.5, fill..color = _bg);

    // Shoulders, neck, head, visor, eyes.
    final body = Path()
      ..moveTo(12.6, 50)
      ..cubicTo(17, 45, 24, 44, 32, 44)
      ..cubicTo(40, 44, 47, 45, 51.4, 50)
      ..arcToPoint(const Offset(12.6, 50), radius: const Radius.circular(26.5))
      ..close();
    canvas.drawPath(body, fill..color = color.withValues(alpha: .8));
    fill.color = color;
    canvas.drawRect(const Rect.fromLTWH(29, 38, 6, 7), fill);
    canvas.drawRRect(RRect.fromLTRBR(20, 16, 44, 40, const Radius.circular(9)), fill);
    canvas.drawRRect(RRect.fromLTRBR(23, 24, 41, 31, const Radius.circular(3.5)), fill..color = _visor);
    fill.color = _light;
    canvas.drawCircle(const Offset(28, 27.5), 1.7, fill);
    canvas.drawCircle(const Offset(36, 27.5), 1.7, fill);

    _accessory(canvas, fill, stroke);

    if (state == AgentState.waiting) {
      canvas.drawCircle(const Offset(52, 12), 6, Paint()..color = AgentColors.waiting);
      canvas.drawCircle(const Offset(52, 12), 6, stroke(_base, 2));
    }
    canvas.restore();
  }

  void _accessory(Canvas canvas, Paint fill, Paint Function(Color, double, {StrokeCap cap}) stroke) {
    final l = _light;
    Path poly(List<double> xy) {
      final p = Path()..moveTo(xy[0], xy[1]);
      for (var i = 2; i < xy.length; i += 2) {
        p.lineTo(xy[i], xy[i + 1]);
      }
      return p..close();
    }

    switch (accessory) {
      case AvatarAccessory.bubble:
        canvas.drawRRect(RRect.fromLTRBR(37, 5, 55, 17, const Radius.circular(3)), fill);
        canvas.drawPath(poly([46, 16.9, 42, 20.5, 42, 16.9]), fill);
      case AvatarAccessory.crown:
        canvas.drawPath(poly([22, 17, 23.5, 9, 28.5, 13.5, 32, 7, 35.5, 13.5, 40.5, 9, 42, 17]), fill);
      case AvatarAccessory.square:
        canvas.drawRRect(RRect.fromLTRBR(19, 11, 45, 17, const Radius.circular(2)), fill);
        canvas.drawPath(poly([47, 22, 54, 34, 47, 34]), fill);
      case AvatarAccessory.beret:
        canvas.drawOval(Rect.fromCenter(center: const Offset(30, 16), width: 26, height: 10), fill);
        canvas.drawCircle(const Offset(30, 10.5), 2, fill);
      case AvatarAccessory.phones:
        final band = Path()
          ..moveTo(18, 31)
          ..lineTo(18, 25)
          ..arcToPoint(const Offset(46, 25), radius: const Radius.circular(14))
          ..lineTo(46, 31);
        canvas.drawPath(band, stroke(l, 3));
        canvas.drawRRect(RRect.fromLTRBR(15, 27, 21, 36, const Radius.circular(2.5)), fill);
        canvas.drawRRect(RRect.fromLTRBR(43, 27, 49, 36, const Radius.circular(2.5)), fill);
      case AvatarAccessory.lens:
        canvas.drawCircle(const Offset(47, 40), 5.5, stroke(l, 3));
        canvas.drawLine(const Offset(51, 44), const Offset(55.5, 48.5), stroke(l, 3.2, cap: StrokeCap.round));
      case AvatarAccessory.gear:
        canvas.drawLine(const Offset(32, 16), const Offset(32, 12), stroke(l, 2.5));
        _dashedCircle(canvas, const Offset(32, 8), 4.2, stroke(l, 3.4), dash: 2.2, gap: 1.6);
      case AvatarAccessory.dot:
        canvas.drawLine(const Offset(32, 16), const Offset(32, 11), stroke(l, 2.5));
        canvas.drawCircle(const Offset(32, 9), 3, fill);
    }
  }

  /// A circle drawn as dashes of [dash] with [gap] between them (lengths
  /// along the circle), starting at angle [start].
  static void _dashedCircle(
    Canvas canvas,
    Offset c,
    double r,
    Paint paint, {
    required double dash,
    required double gap,
    double start = 0,
  }) {
    final rect = Rect.fromCircle(center: c, radius: r);
    final circumference = 2 * math.pi * r;
    for (var d = 0.0; d < circumference; d += dash + gap) {
      final len = math.min(dash, circumference - d);
      canvas.drawArc(rect, start - math.pi / 2 + d / r, len / r, false, paint);
    }
  }

  @override
  bool shouldRepaint(_AvatarPainter old) =>
      old.color != color || old.accessory != accessory || old.state != state || old.spin != spin;
}
