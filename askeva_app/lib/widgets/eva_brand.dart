import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_assets.dart';
import '../theme/app_typography.dart';

/// "ASK EVA" speech-bubble logo, using the real brand asset.
/// [onGreen] uses the white cut-out (for green surfaces); otherwise the
/// full green branded mark.
class EvaLogo extends StatelessWidget {
  final double height;
  final bool onGreen;

  const EvaLogo({super.key, this.height = 40, this.onGreen = true});

  @override
  Widget build(BuildContext context) {
    if (onGreen) {
      return Image.asset(AppAssets.logoWhite, height: height, fit: BoxFit.contain);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(height * 0.22),
      child: Image.asset(AppAssets.logoGreen, height: height, fit: BoxFit.contain),
    );
  }
}

/// Programmatic "ASK EVA" speech-bubble wordmark (black on transparent),
/// matching the brand mark used on white surfaces (login badge, profile
/// avatar). Used where a black-on-white asset isn't bundled.
class EvaMark extends StatelessWidget {
  final double size;
  final Color color;
  const EvaMark({super.key, this.size = 56, this.color = const Color(0xFF15231A)});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _EvaMarkPainter(color),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Umlaut dots over the "A" in ASK.
              Padding(
                padding: EdgeInsets.only(bottom: size * 0.02),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _dot(size * 0.045),
                    SizedBox(width: size * 0.05),
                    _dot(size * 0.045),
                  ],
                ),
              ),
              Text('ASK',
                  style: AppText.poppins(size: size * 0.27, height: 0.95, weight: FontWeight.w900, color: color, letterSpacing: size * 0.005)),
              Text('EVA',
                  style: AppText.poppins(size: size * 0.27, height: 0.95, weight: FontWeight.w900, color: color, letterSpacing: size * 0.005)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dot(double d) => Container(width: d, height: d, decoration: BoxDecoration(color: color, shape: BoxShape.circle));
}

class _EvaMarkPainter extends CustomPainter {
  final Color color;
  _EvaMarkPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.055;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeJoin = StrokeJoin.round;
    final r = size.width * 0.18;
    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(stroke / 2, stroke / 2, size.width - stroke, size.height - stroke * 1.6),
      Radius.circular(r),
    );
    canvas.drawRRect(rect, paint);
    // Speech-bubble tail at bottom-left.
    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    final tail = Path()
      ..moveTo(size.width * 0.24, size.height * 0.86)
      ..lineTo(size.width * 0.24, size.height * 0.99)
      ..lineTo(size.width * 0.40, size.height * 0.86)
      ..close();
    canvas.drawPath(tail, fill);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// The friendly white-and-green Eva mascot (real brand asset).
class EvaMascot extends StatelessWidget {
  final double size;
  const EvaMascot({super.key, this.size = 120});

  @override
  Widget build(BuildContext context) {
    return Image.asset(AppAssets.mascot, width: size, height: size, fit: BoxFit.contain);
  }
}

/// Eva's head, cropped from the mascot, as a round chat avatar.
class EvaAvatar extends StatelessWidget {
  final double size;
  const EvaAvatar({super.key, this.size = 36});

  @override
  Widget build(BuildContext context) {
    const border = 2.0;
    final inner = size - border * 2;
    final full = size * 5 / 3; // whole mascot, so the head fills the circle
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: border),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 10, offset: const Offset(0, 4)),
        ],
      ),
      child: ClipOval(
        child: Stack(
          children: [
            Positioned(
              left: (inner - full) / 2,
              top: -size / 6,
              width: full,
              height: full,
              // The source is 4500 px; decode it at avatar size.
              child: Image.asset(AppAssets.mascot, cacheWidth: 180, fit: BoxFit.contain),
            ),
          ],
        ),
      ),
    );
  }
}

/// Green backdrop of the splash and login screens (after the logo artwork).
const kEvaBackdrop = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [Color(0xFF7BD62B), Color(0xFF3DC838), Color(0xFF2FAE35)],
  stops: [0, 0.55, 1],
);

/// Faint chat bubbles drifting up the backdrop, and — given [ringCenter] —
/// signal ripples spreading from it. [loop] is a repeating 0–1 animation
/// (one cycle ≈ 12 s); [strength] fades it all in from 0.
class EvaAmbientPainter extends CustomPainter {
  final Animation<double> loop;
  final double strength;
  final Offset? ringCenter;
  final double ringBase; // radius the ripples start from

  EvaAmbientPainter({required this.loop, this.strength = 1, this.ringCenter, this.ringBase = 0})
      : super(repaint: loop);

  /// x (fraction of width), size, laps per loop, phase, tail on the right.
  static const _bubbles = [
    (0.10, 30.0, 1, 0.05, false),
    (0.82, 44.0, 1, 0.20, true),
    (0.30, 20.0, 2, 0.35, false),
    (0.65, 26.0, 2, 0.55, true),
    (0.92, 18.0, 2, 0.80, false),
    (0.18, 38.0, 1, 0.62, true),
    (0.50, 22.0, 1, 0.90, false),
    (0.74, 34.0, 1, 0.45, false),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (strength <= 0) return;
    final t = loop.value;

    // Ripples: three rings, a third of a cycle apart, expanding past the screen.
    final center = ringCenter;
    if (center != null) {
      final maxR = math.max(size.width, size.height) * 0.75;
      final ring = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6;
      for (var i = 0; i < 3; i++) {
        final p = (t * 5 + i / 3) % 1;
        final r = ringBase + (maxR - ringBase) * Curves.easeOut.transform(p);
        ring.color = Colors.white.withValues(alpha: 0.28 * (1 - p) * strength);
        canvas.drawCircle(center, r, ring);
      }
    }

    // Bubbles: whole laps per loop so the loop is seamless.
    final fill = Paint();
    for (final (fx, s, laps, phase, right) in _bubbles) {
      final p = (t * laps + phase) % 1;
      final y = size.height + s - p * (size.height + 2 * s);
      final x = fx * size.width + math.sin((p + phase) * math.pi * 2) * 10;
      final edgeFade = math.min(1.0, math.min(p, 1 - p) * 6);
      fill.color = Colors.white.withValues(alpha: 0.13 * edgeFade * strength);
      final rect = Rect.fromCenter(center: Offset(x, y), width: s * 1.35, height: s);
      canvas.drawRRect(RRect.fromRectAndRadius(rect, Radius.circular(s * 0.36)), fill);
      final tx = right ? rect.right - s * 0.32 : rect.left + s * 0.32;
      final dir = right ? 1 : -1;
      canvas.drawPath(
        Path()
          ..moveTo(tx - dir * s * 0.16, rect.bottom - 1)
          ..lineTo(tx + dir * s * 0.18, rect.bottom + s * 0.28)
          ..lineTo(tx + dir * s * 0.08, rect.bottom - 1)
          ..close(),
        fill,
      );
    }
  }

  @override
  bool shouldRepaint(EvaAmbientPainter old) =>
      old.loop != loop || old.strength != strength || old.ringCenter != ringCenter || old.ringBase != ringBase;
}
