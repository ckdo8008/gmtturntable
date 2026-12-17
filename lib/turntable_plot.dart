import 'dart:math' as math;

import 'package:flutter/material.dart';

class TurntablePlotPoint {
  const TurntablePlotPoint(this.t, this.v, {this.breakBefore = false});

  final double t;
  final double? v;
  final bool breakBefore;
}

/// A Y-axis snapshot shared by the automatic and fixed-scale render paths.
class TurntablePlotBounds {
  const TurntablePlotBounds._({
    required this.rpmMin,
    required this.rpmMax,
    required this.deviationMin,
    required this.deviationMax,
  });

  final double rpmMin, rpmMax, deviationMin, deviationMax;

  double get rpmSpan => (rpmMax - rpmMin).abs() < 1e-9 ? 1 : rpmMax - rpmMin;
  double get deviationSpan => (deviationMax - deviationMin).abs() < 1e-9
      ? 1
      : deviationMax - deviationMin;
  int get rpmFractionDigits => _fractionDigits(rpmMin, rpmMax);
  int get deviationFractionDigits =>
      _fractionDigits(deviationMin, deviationMax);

  static TurntablePlotBounds? fromSeries({
    required List<TurntablePlotPoint> rpm,
    required List<TurntablePlotPoint> deviation,
  }) {
    final validRpm = _values(rpm);
    if (rpm.length < 2 || validRpm.length < 2) return null;
    final validDeviation = _values(deviation);
    var dMin = -0.1, dMax = 0.1;
    if (validDeviation.length >= 2) {
      dMin = validDeviation.reduce(math.min);
      dMax = validDeviation.reduce(math.max);
      if ((dMax - dMin).abs() < 1e-6) {
        dMin -= 0.1;
        dMax += 0.1;
      }
    }
    return TurntablePlotBounds._(
      rpmMin: validRpm.reduce(math.min),
      rpmMax: validRpm.reduce(math.max),
      deviationMin: dMin,
      deviationMax: dMax,
    );
  }

  static List<double> _values(List<TurntablePlotPoint> points) => [
    for (final point in points)
      if (point.t.isFinite && point.v?.isFinite == true) point.v!,
  ];

  static int _fractionDigits(double low, double high) {
    final span = (high - low).abs();
    if (span == 0) return 6;
    var digits = 3;
    while (digits < 6 && span < math.pow(10, -digits)) {
      digits++;
    }
    return digits;
  }
}

/// The original FOC plot layout shared by both controller screens.
class TurntablePlotCard extends StatelessWidget {
  const TurntablePlotCard({
    super.key,
    required this.plot,
    this.scaleLocked = false,
    this.onToggleScale,
  });

  final Widget plot;
  final bool scaleLocked;
  final VoidCallback? onToggleScale;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (onToggleScale == null)
            const Text('Plot (RPM / weighted dev%)')
          else
            Row(
              children: [
                const Expanded(child: Text('Plot (RPM / weighted dev%)')),
                TextButton(
                  key: const ValueKey('plot-scale-toggle'),
                  onPressed: onToggleScale,
                  style: TextButton.styleFrom(
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                  ),
                  child: Text(scaleLocked ? '자동 축' : '축 고정'),
                ),
              ],
            ),
          const SizedBox(height: 10),
          plot,
        ],
      ),
    ),
  );
}

class TurntablePlot extends StatelessWidget {
  const TurntablePlot({
    super.key,
    required this.repaint,
    required this.rpm,
    required this.deviation,
    this.height = 180,
    this.bounds,
  });

  final Listenable repaint;
  final List<TurntablePlotPoint> Function() rpm, deviation;
  final double height;
  final TurntablePlotBounds? bounds;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _TurntablePlotPainter(
          repaint: repaint,
          rpm: rpm,
          deviation: deviation,
          bounds: bounds,
        ),
      ),
    ),
  );
}

class _TurntablePlotPainter extends CustomPainter {
  _TurntablePlotPainter({
    required Listenable repaint,
    required this.rpm,
    required this.deviation,
    required this.bounds,
  }) : repaintSource = repaint,
       super(repaint: repaint);

  final Listenable repaintSource;
  final List<TurntablePlotPoint> Function() rpm, deviation;
  final TurntablePlotBounds? bounds;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    // FOC's original "border" paint uses the default fill style. Preserve its
    // translucent background instead of changing it to an outlined rectangle.
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..color = const Color(0x22000000)
        ..strokeWidth = 1,
    );

    final rpmPoints = rpm();
    final deviationPoints = deviation();
    final automaticBounds = TurntablePlotBounds.fromSeries(
      rpm: rpmPoints,
      deviation: deviationPoints,
    );
    if (automaticBounds == null) {
      _drawText(canvas, size, 'no data');
      canvas.restore();
      return;
    }
    final t0 = rpmPoints.first.t;
    final t1 = rpmPoints.last.t;
    final dt = (t1 - t0).abs() < 1e-6 ? 1.0 : t1 - t0;
    final limits = bounds ?? automaticBounds;

    final grid = Paint()
      ..color = const Color(0x11000000)
      ..strokeWidth = 1;
    for (var i = 1; i < 5; i++) {
      final y = size.height * i / 5;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }

    _line(
      canvas,
      size,
      rpmPoints,
      t0,
      dt,
      limits.rpmMin,
      limits.rpmSpan,
      Colors.blue,
    );
    if (TurntablePlotBounds._values(deviationPoints).length >= 2) {
      _line(
        canvas,
        size,
        deviationPoints,
        t0,
        dt,
        limits.deviationMin,
        limits.deviationSpan,
        Colors.orange,
      );
    }
    _drawText(
      canvas,
      size,
      'RPM(blue)  Dev%(w)(orange)\n'
      'rpm:[${limits.rpmMin.toStringAsFixed(limits.rpmFractionDigits)}..${limits.rpmMax.toStringAsFixed(limits.rpmFractionDigits)}]  '
      'dev:[${limits.deviationMin.toStringAsFixed(limits.deviationFractionDigits)}..${limits.deviationMax.toStringAsFixed(limits.deviationFractionDigits)}]',
    );
    canvas.restore();
  }

  void _line(
    Canvas canvas,
    Size size,
    List<TurntablePlotPoint> points,
    double t0,
    double dt,
    double low,
    double span,
    Color color,
  ) {
    final path = Path();
    var connected = false;
    for (final point in points) {
      final value = point.v;
      if (value == null || !value.isFinite || !point.t.isFinite) {
        connected = false;
        continue;
      }
      final x = (point.t - t0) / dt * size.width;
      final y = size.height - (value - low) / span * size.height;
      if (!connected || point.breakBefore) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
      connected = true;
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke,
    );
  }

  void _drawText(Canvas canvas, Size size, String text) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(fontSize: 11, color: Colors.black54),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: math.max(0, size.width - 16));
    painter.paint(canvas, const Offset(8, 8));
  }

  @override
  bool shouldRepaint(covariant _TurntablePlotPainter oldDelegate) =>
      repaintSource != oldDelegate.repaintSource ||
      rpm != oldDelegate.rpm ||
      deviation != oldDelegate.deviation ||
      bounds != oldDelegate.bounds;
}
