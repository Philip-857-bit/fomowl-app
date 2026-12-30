import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/app_chain_theme.dart';

/// Paints a partial arc ring (about 100 degrees) for the loading spinner.
class ProcessingArcRingPainter extends CustomPainter {
  const ProcessingArcRingPainter({
    required this.color,
    required this.strokeWidth,
  });

  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(0, 0, size.width, size.height);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(
      rect.deflate(strokeWidth / 2),
      0,
      2 * math.pi,
      false,
      paint..color = color.withValues(alpha: 0.08),
    );

    canvas.drawArc(
      rect.deflate(strokeWidth / 2),
      -math.pi / 2,
      1.7453,
      false,
      paint..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant ProcessingArcRingPainter oldDelegate) => false;
}

BoxDecoration adaptiveProcessingButtonDecoration(
  AppChainTheme chainTheme, {
  double borderRadius = 12,
  double blurRadius = 12,
  Offset shadowOffset = const Offset(0, 4),
}) => BoxDecoration(
  gradient: chainTheme.buttonGradient,
  borderRadius: BorderRadius.circular(borderRadius),
  boxShadow: [
    BoxShadow(
      color: chainTheme.accentColor.withValues(alpha: 0.35),
      offset: shadowOffset,
      blurRadius: blurRadius,
    ),
  ],
);

void scheduleProcessingDismiss(BuildContext context, VoidCallback onDismiss) {
  unawaited(Future<void>.microtask(onDismiss));
}
