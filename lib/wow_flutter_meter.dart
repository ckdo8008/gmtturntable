import 'dart:math' as math;

/// Existing FOC mean-removal and approximate weighted-deviation filter.
///
/// Shared for visual parity; this is not a standards-compliant W&F meter.
/// updateFs intentionally retains the FOC behavior of resetting biquad states
/// whenever coefficients are set. Callers plot lastWeightedDevPct before push
/// to preserve the original one-sample presentation lag.
class WowFlutterMeter {
  WowFlutterMeter({required this.windowSec});
  final double windowSec;

  // raw dev% buffer
  final List<_WfPoint> _buf = [];

  // last weighted dev for plot
  double lastWeightedDevPct = 0.0;

  // filter state
  final _Biquad _bp = _Biquad();
  final _Biquad _lp = _Biquad();
  bool _ready = false;

  double? _fs;

  void updateFs(double fs) {
    _fs = fs;
    _recalc();
  }

  void _recalc() {
    if (_fs == null || _fs! <= 0) return;
    final fs = _fs!;
    final f0 = math.min(4.0, fs * 0.45); // 4Hz center (근사)
    final fLp = math.min(200.0, fs * 0.45);

    _bp.setBandpass(fs: fs, f0: f0, q: 1.0);
    _lp.setLowpass(fs: fs, f0: fLp, q: 0.707);
    _ready = true;
  }

  void reset() {
    _buf.clear();
    lastWeightedDevPct = 0.0;
    _bp.reset();
    _lp.reset();
  }

  void pushSampleOnly(double devPctRaw, {double? timeSec}) {
    final nowSec = timeSec ?? DateTime.now().millisecondsSinceEpoch / 1000.0;
    _buf.add(_WfPoint(nowSec, devPctRaw));
    final cutoff = nowSec - windowSec;
    while (_buf.isNotEmpty && _buf.first.tSec < cutoff) {
      _buf.removeAt(0);
    }

    // update lastWeighted for plot quickly
    if (_buf.length >= 2) {
      final mean = _mean();
      final x = devPctRaw - mean;
      double y = x;
      if (_ready) {
        y = _bp.process(y);
        y = _lp.process(y);
      }
      lastWeightedDevPct = y;
    }
  }

  WowFlutterResult? computeNow() {
    if (_buf.length < 50) return null;

    // ----- UNWEIGHTED (다른 앱과 스케일 맞추기 좋음) -----
    final mean = _mean();
    double sumSq = 0.0;
    double sum = 0.0;
    double sum2 = 0.0;

    for (final p in _buf) {
      final x = p.y - mean; // dev% mean 제거
      sumSq += x * x;
      sum += x;
      sum2 += x * x;
    }

    final n = _buf.length.toDouble();
    final rms = math.sqrt(sumSq / n);

    // stddev = sqrt(E[x^2] - E[x]^2)
    final ex = sum / n;
    final ex2 = sum2 / n;
    final std = math.sqrt(math.max(0.0, ex2 - ex * ex));
    final twoSigma = 2.0 * std;

    // ----- WEIGHTED (현재 근사 필터) -----
    final bp = _Biquad.cloneOf(_bp);
    final lp = _Biquad.cloneOf(_lp);

    double wSumSq = 0.0;
    double wSum = 0.0;
    double wSum2 = 0.0;

    for (final p in _buf) {
      final x0 = p.y - mean;
      double y = x0;
      if (_ready) {
        y = bp.process(y);
        y = lp.process(y);
      }
      wSumSq += y * y;
      wSum += y;
      wSum2 += y * y;
    }

    final wRms = math.sqrt(wSumSq / n);
    final wEx = wSum / n;
    final wEx2 = wSum2 / n;
    final wStd = math.sqrt(math.max(0.0, wEx2 - wEx * wEx));
    final wTwoSigma = 2.0 * wStd;

    return WowFlutterResult(
      wrmsPct: rms,
      twoSigmaPct: twoSigma,
      wWrmsPct: wRms,
      wTwoSigmaPct: wTwoSigma,
    );
  }

  double _mean() {
    double s = 0.0;
    for (final p in _buf) {
      s += p.y;
    }
    return s / _buf.length;
  }
}

class _WfPoint {
  final double tSec;
  final double y;
  _WfPoint(this.tSec, this.y);
}

class WowFlutterResult {
  final double wrmsPct; // (표시용: UNWEIGHTED)
  final double twoSigmaPct; // (표시용: UNWEIGHTED)
  final double wWrmsPct; // (참고용: WEIGHTED)
  final double wTwoSigmaPct; // (참고용: WEIGHTED)
  WowFlutterResult({
    required this.wrmsPct,
    required this.twoSigmaPct,
    required this.wWrmsPct,
    required this.wTwoSigmaPct,
  });
}

// RBJ biquad
class _Biquad {
  double b0 = 1, b1 = 0, b2 = 0, a0 = 1, a1 = 0, a2 = 0;
  double z1 = 0, z2 = 0;

  _Biquad();

  _Biquad.cloneOf(_Biquad other) {
    b0 = other.b0;
    b1 = other.b1;
    b2 = other.b2;
    a0 = other.a0;
    a1 = other.a1;
    a2 = other.a2;
    z1 = 0;
    z2 = 0;
  }

  void reset() {
    z1 = 0;
    z2 = 0;
  }

  double process(double x) {
    final y = (b0 / a0) * x + z1;
    z1 = (b1 / a0) * x - (a1 / a0) * y + z2;
    z2 = (b2 / a0) * x - (a2 / a0) * y;
    return y;
  }

  void setLowpass({required double fs, required double f0, required double q}) {
    final w0 = 2.0 * math.pi * f0 / fs;
    final cosw0 = math.cos(w0);
    final sinw0 = math.sin(w0);
    final alpha = sinw0 / (2.0 * q);

    b0 = (1.0 - cosw0) / 2.0;
    b1 = 1.0 - cosw0;
    b2 = (1.0 - cosw0) / 2.0;
    a0 = 1.0 + alpha;
    a1 = -2.0 * cosw0;
    a2 = 1.0 - alpha;
    reset();
  }

  void setBandpass({
    required double fs,
    required double f0,
    required double q,
  }) {
    final w0 = 2.0 * math.pi * f0 / fs;
    final cosw0 = math.cos(w0);
    final sinw0 = math.sin(w0);
    final alpha = sinw0 / (2.0 * q);

    b0 = sinw0 / 2.0;
    b1 = 0.0;
    b2 = -sinw0 / 2.0;
    a0 = 1.0 + alpha;
    a1 = -2.0 * cosw0;
    a2 = 1.0 - alpha;
    reset();
  }
}
