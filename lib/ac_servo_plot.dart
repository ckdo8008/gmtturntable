import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'ac_servo_protocol.dart';
import 'ac_servo_telemetry.dart';
import 'turntable_plot.dart';
import 'wow_flutter_meter.dart';

enum ServoPlotSource { status, telemetry }

class ServoPlotPoint {
  const ServoPlotPoint({
    required this.timeSec,
    required this.rpm,
    required this.targetRpm,
    required this.deviationPct,
    required this.weightedDeviationPct,
    required this.normal,
    required this.breakBefore,
  });

  final double timeSec;
  final double? rpm, targetRpm, deviationPct;

  /// FOC-compatible approximate weighted curve; raw deviation/RMS stay separate.
  final double? weightedDeviationPct;
  final bool normal, breakBefore;
}

/// Retains device-timed samples independently of the 20 FPS presentation rate.
/// Invalid feedback is retained as a gap marker, never as a zero/held speed.
class AcServoPlotModel extends ChangeNotifier {
  AcServoPlotModel({
    this.window = const Duration(seconds: 20),
    this.maxPoints = 1200,
    this.uiInterval = const Duration(milliseconds: 50),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    if (window <= Duration.zero ||
        maxPoints < 2 ||
        uiInterval <= Duration.zero) {
      throw ArgumentError('그래프 시간 범위, 표본 수와 갱신 간격을 확인하세요.');
    }
  }

  final Duration window, uiInterval;
  final int maxPoints;
  final DateTime Function() _now;
  final ListQueue<ServoPlotPoint> _points = ListQueue();
  Timer? _uiTimer;
  bool _disposed = false, _metricsDirty = true;
  ServoPlotSource? _source;
  BigInt? _boot, _session, _originUs, _lastUs, _lastBeginUs;
  int? _firstCycle, _lastCycle, _ratioN, _ratioD, _cwMotorSign;
  DateTime? _lastTelemetryAt;
  bool _pendingBreak = false;
  double _quantumRpm = 60 / 8388608;
  late WowFlutterMeter _weightedMeter = _newWeightedMeter();
  BigInt? _weightedLastUs;
  double? _weightedTargetRpm, _weightedFsHz;
  int receivedCount = 0, missingCount = 0, duplicateCount = 0;
  int outOfOrderCount = 0, invalidCount = 0, faultCount = 0, gapCount = 0;
  int _sampleCount = 0, _normalSampleCount = 0;
  double? _meanRpm, _rmsDeviationPct, _peakToPeakRpm, _estimatedSampleHz;
  double _rpmMin = 0, _rpmMax = 1, _deviationMin = -0.1, _deviationMax = 0.1;

  ServoPlotSource? get source => _source;
  String get sourceLabel => switch (_source) {
    ServoPlotSource.telemetry => '1005 · 20ms 계측',
    ServoPlotSource.status => 'STATUS · 상태 조회',
    null => '수신 대기',
  };
  String get directionLabel => _cwMotorSign == null
      ? '모터/BLE 기준 · 방향 매핑 미확정'
      : 'CW 정상 재생 + · 출력축 Estimated';
  List<ServoPlotPoint> get points => List.unmodifiable(_points);
  int get droppedCount => missingCount;
  int? get firstCycle => _firstCycle;
  int? get lastCycle => _lastCycle;

  /// Earlier cycles were outside the observed interval, not proven packet loss.
  int get initialUnobservedCount => (_firstCycle ?? 1) - 1;
  int get retainedCount => _points.length;
  double? get weightedSampleHz => _weightedFsHz;
  int get sampleCount {
    _updateMetrics();
    return _sampleCount;
  }

  int get normalSampleCount {
    _updateMetrics();
    return _normalSampleCount;
  }

  double? get meanRpm {
    _updateMetrics();
    return _meanRpm;
  }

  /// RMS of target error; includes constant offset and applies no weighting.
  double? get rmsDeviationPct {
    _updateMetrics();
    return _rmsDeviationPct;
  }

  double? get peakToPeakRpm {
    _updateMetrics();
    return _peakToPeakRpm;
  }

  double? get estimatedSampleHz {
    _updateMetrics();
    return _estimatedSampleHz;
  }

  double get rpmMin {
    _updateMetrics();
    return _rpmMin;
  }

  double get rpmMax {
    _updateMetrics();
    return _rpmMax;
  }

  double get deviationMin {
    _updateMetrics();
    return _deviationMin;
  }

  double get deviationMax {
    _updateMetrics();
    return _deviationMax;
  }

  double? get latestRpm => _points.isEmpty ? null : _points.last.rpm;
  double? get latestTargetRpm =>
      _points.isEmpty ? null : _points.last.targetRpm;
  double get timeStartSec =>
      math.max(0, _lastTimeSec - window.inMicroseconds / 1e6);
  double get timeEndSec => math.max(window.inMicroseconds / 1e6, _lastTimeSec);
  double get _lastTimeSec => _lastUs == null || _originUs == null
      ? 0
      : (_lastUs! - _originUs!).toDouble() / 1e6;

  void ingestTelemetry(
    ServoTelemetrySample sample, {
    required int ratioN,
    required int ratioD,
    int? cwMotorSign,
  }) {
    if (_disposed) return;
    _validateRatio(ratioN, ratioD);
    _validateDirection(cwMotorSign);
    _selectDomain(
      ServoPlotSource.telemetry,
      sample.boot,
      sample.session,
      ratioN,
      ratioD,
      cwMotorSign,
    );
    _lastTelemetryAt = _now();
    receivedCount++;
    if (sample.cycle < 1 || sample.cycle > 0xffffffff) {
      outOfOrderCount++;
      _markDirty();
      return;
    }
    if (_lastCycle != null && sample.cycle <= _lastCycle!) {
      if (sample.cycle == _lastCycle) {
        duplicateCount++;
      } else {
        outOfOrderCount++;
      }
      _markDirty();
      return;
    }
    var sequenceGap = false;
    if (_lastCycle != null && sample.cycle != _lastCycle! + 1) {
      missingCount += sample.cycle - _lastCycle! - 1;
      sequenceGap = true;
    }
    _firstCycle ??= sample.cycle;
    _lastCycle = sample.cycle;
    final timeUs = sample.rxUs >= sample.beginUs ? sample.rxUs : sample.beginUs;
    // A packet with an invalid clock was still received. Advance the observed
    // sequence so it is not later reported again as radio packet loss.
    if (_lastBeginUs != null && sample.beginUs <= _lastBeginUs!) {
      outOfOrderCount++;
      _pendingBreak = true;
      gapCount++;
      _resetWeighted();
      _markDirty();
      return;
    }
    if (!_acceptTime(timeUs, sequenceAdvanced: true)) {
      _pendingBreak = true;
      gapCount++;
      return;
    }
    _lastBeginUs = sample.beginUs;
    _append(
      timeUs,
      valid: sample.feedbackValid,
      rpm: sample.outputRpm(ratioN, ratioD) * (cwMotorSign ?? 1),
      targetRpm: sample.outputTargetRpm(ratioN, ratioD) * (cwMotorSign ?? 1),
      driveError: sample.driveError,
      sequenceGap: sequenceGap,
      expectedGap: const Duration(milliseconds: 60),
    );
  }

  void ingestStatus(
    ServoStatus status, {
    bool highRateExpected = false,
    int? cwMotorSign,
  }) {
    if (_disposed) return;
    _validateDirection(cwMotorSign);
    if (_source == ServoPlotSource.telemetry &&
        _boot == status.boot &&
        _cwMotorSign == cwMotorSign) {
      // STATUS may lag a newly started telemetry session by one polling tick.
      // Do not replace the high-rate domain with that old session or a 4 Hz line.
      final freshTelemetry =
          _lastTelemetryAt != null &&
          _now().difference(_lastTelemetryAt!) <= const Duration(seconds: 1);
      final stopped = const [0, 2, 4].contains(status.state);
      final changedStoppedRatio =
          stopped &&
          _session == status.session &&
          (_ratioN != status.ratioN || _ratioD != status.ratioD);
      final newIdleSession =
          !freshTelemetry && stopped && _session != status.session;
      if (!changedStoppedRatio &&
          !newIdleSession &&
          (highRateExpected || freshTelemetry)) {
        return;
      }
    }
    _validateRatio(status.ratioN, status.ratioD);
    _selectDomain(
      ServoPlotSource.status,
      status.boot,
      status.session,
      status.ratioN,
      status.ratioD,
      cwMotorSign,
    );
    receivedCount++;
    if (!_acceptTime(status.feedbackUs)) return;
    // snapshot_seq is feedback_us/20000, not a per-notification packet counter.
    // Its normal 250 ms jumps must not be counted as lost samples.
    _append(
      status.feedbackUs,
      valid: status.feedbackValid && status.wkcSigned == 3,
      rpm: status.outputEstimatedRpm * (cwMotorSign ?? 1),
      targetRpm: status.outputTargetRpm * (cwMotorSign ?? 1),
      driveError: status.driveError,
      sequenceGap: false,
      expectedGap: const Duration(milliseconds: 600),
    );
  }

  void _validateRatio(int n, int d) {
    if (n < 1 || n > 10000 || d < 1 || d > 10000) {
      throw ArgumentError('감속비 분자와 분모는 각각 1~10000이어야 합니다.');
    }
  }

  void _validateDirection(int? sign) {
    if (sign != null && sign != 1 && sign != -1) {
      throw ArgumentError('CW 방향 매핑은 미확정 또는 +1/-1이어야 합니다.');
    }
  }

  void _selectDomain(
    ServoPlotSource source,
    BigInt boot,
    BigInt session,
    int n,
    int d,
    int? cwMotorSign,
  ) {
    if (_source == source &&
        _boot == boot &&
        _session == session &&
        _ratioN == n &&
        _ratioD == d &&
        _cwMotorSign == cwMotorSign) {
      return;
    }
    _clear();
    _source = source;
    _boot = boot;
    _session = session;
    _ratioN = n;
    _ratioD = d;
    _cwMotorSign = cwMotorSign;
    _quantumRpm = 60 / 8388608 * d / n;
  }

  bool _acceptTime(BigInt timeUs, {bool sequenceAdvanced = false}) {
    if (_lastUs != null && timeUs <= _lastUs!) {
      if (timeUs == _lastUs && !sequenceAdvanced) {
        duplicateCount++;
      } else {
        outOfOrderCount++;
      }
      _resetWeighted();
      _pendingBreak = true;
      _markDirty();
      return false;
    }
    return true;
  }

  void _append(
    BigInt timeUs, {
    required bool valid,
    required double rpm,
    required double targetRpm,
    required int driveError,
    required bool sequenceGap,
    required Duration expectedGap,
  }) {
    _originUs ??= timeUs;
    final timeGap =
        _lastUs != null &&
        (timeUs - _lastUs!).toInt() > expectedGap.inMicroseconds;
    final breakBefore =
        _lastUs == null || _pendingBreak || sequenceGap || timeGap;
    if (sequenceGap || timeGap) gapCount++;
    _lastUs = timeUs;
    if (!valid) invalidCount++;
    if (valid && driveError != 0) faultCount++;
    final weighted = _weightedValue(
      timeUs,
      normal: valid && driveError == 0,
      breakBefore: breakBefore,
      rpm: rpm,
      targetRpm: targetRpm,
    );
    _points.add(
      ServoPlotPoint(
        timeSec: (timeUs - _originUs!).toDouble() / 1e6,
        rpm: valid ? rpm : null,
        targetRpm: valid ? targetRpm : null,
        deviationPct: valid && targetRpm.abs() > 1e-12
            ? 100 * (rpm - targetRpm) / targetRpm.abs()
            : null,
        weightedDeviationPct: weighted,
        normal: valid && driveError == 0,
        breakBefore: breakBefore,
      ),
    );
    _pendingBreak = !valid;
    final cutoff = _lastTimeSec - window.inMicroseconds / 1e6;
    while (_points.isNotEmpty &&
        (_points.first.timeSec < cutoff || _points.length > maxPoints)) {
      _points.removeFirst();
    }
    _markDirty();
  }

  WowFlutterMeter _newWeightedMeter() =>
      WowFlutterMeter(windowSec: window.inMicroseconds / 1e6);

  void _resetWeighted() {
    // Use a new meter to clear sampling-frequency readiness as well as its
    // window and filter state, without changing the existing FOC reset API.
    _weightedMeter = _newWeightedMeter();
    _weightedLastUs = null;
    _weightedTargetRpm = null;
    _weightedFsHz = null;
  }

  double? _weightedValue(
    BigInt timeUs, {
    required bool normal,
    required bool breakBefore,
    required double rpm,
    required double targetRpm,
  }) {
    if (!normal || targetRpm.abs() <= 1e-6) {
      _resetWeighted();
      return null;
    }
    if (breakBefore ||
        (_weightedTargetRpm != null && targetRpm != _weightedTargetRpm)) {
      _resetWeighted();
    }
    final previousUs = _weightedLastUs;
    if (previousUs != null) {
      final dt = (timeUs - previousUs).toDouble() / 1e6;
      final instantaneousHz = 1 / dt;
      _weightedFsHz = _weightedFsHz == null
          ? instantaneousHz
          : _weightedFsHz! * 0.9 + instantaneousHz * 0.1;
      // FOC sets coefficients before plotting the previous weighted sample.
      // Its updateFs reset behavior and one-sample lag are preserved here.
      _weightedMeter.updateFs(_weightedFsHz!);
    }
    final plotted = previousUs == null
        ? null
        : _weightedMeter.lastWeightedDevPct;
    final devPct = 100 * (rpm - targetRpm) / targetRpm;
    _weightedMeter.pushSampleOnly(
      devPct,
      timeSec: (timeUs - _originUs!).toDouble() / 1e6,
    );
    _weightedLastUs = timeUs;
    _weightedTargetRpm = targetRpm;
    return plotted;
  }

  void _markDirty() {
    _metricsDirty = true;
    _uiTimer ??= Timer(uiInterval, () {
      _uiTimer = null;
      if (!_disposed) notifyListeners();
    });
  }

  void _updateMetrics() {
    if (!_metricsDirty) return;
    _metricsDirty = false;
    final valid = _points.where((p) => p.rpm != null).toList(growable: false);
    final normal = valid.where((p) => p.normal).toList(growable: false);
    final deviations = valid
        .where((p) => p.deviationPct != null)
        .map((p) => p.deviationPct!)
        .toList(growable: false);
    final normalDeviations = normal
        .where((p) => p.deviationPct != null)
        .map((p) => p.deviationPct!)
        .toList(growable: false);
    _sampleCount = valid.length;
    _normalSampleCount = normal.length;
    _meanRpm = normal.isEmpty
        ? null
        : normal.fold<double>(0, (sum, p) => sum + p.rpm!) / normal.length;
    _peakToPeakRpm = normal.isEmpty
        ? null
        : normal.map((p) => p.rpm!).reduce(math.max) -
              normal.map((p) => p.rpm!).reduce(math.min);
    _rmsDeviationPct = normalDeviations.isEmpty
        ? null
        : math.sqrt(
            normalDeviations.fold<double>(0, (sum, v) => sum + v * v) /
                normalDeviations.length,
          );
    final elapsed = _points.length >= 2
        ? _points.last.timeSec - _points.first.timeSec
        : 0.0;
    _estimatedSampleHz = elapsed > 0 ? (_points.length - 1) / elapsed : null;
    if (valid.isEmpty) {
      _rpmMin = 0;
      _rpmMax = 1;
    } else {
      final low = valid.map((p) => p.rpm!).reduce(math.min);
      final high = valid.map((p) => p.rpm!).reduce(math.max);
      final span = math.max((high - low) * 1.2, _quantumRpm * 4);
      final center = (low + high) / 2;
      _rpmMin = center - span / 2;
      _rpmMax = center + span / 2;
    }
    if (deviations.isEmpty) {
      _deviationMin = -0.1;
      _deviationMax = 0.1;
    } else {
      final low = deviations.reduce(math.min),
          high = deviations.reduce(math.max);
      final span = math.max((high - low) * 1.2, 1e-6);
      final center = (high + low) / 2;
      _deviationMin = center - span / 2;
      _deviationMax = center + span / 2;
    }
  }

  void _clear() {
    _resetWeighted();
    _points.clear();
    _originUs = null;
    _lastUs = null;
    _lastBeginUs = null;
    _lastCycle = null;
    _firstCycle = null;
    _pendingBreak = false;
    _lastTelemetryAt = null;
    receivedCount = 0;
    missingCount = 0;
    duplicateCount = 0;
    outOfOrderCount = 0;
    invalidCount = 0;
    faultCount = 0;
    gapCount = 0;
    _metricsDirty = true;
  }

  void reset() {
    if (_disposed) return;
    _clear();
    _source = null;
    _boot = null;
    _session = null;
    _ratioN = null;
    _ratioD = null;
    _cwMotorSign = null;
    _markDirty();
  }

  @override
  void dispose() {
    _disposed = true;
    _uiTimer?.cancel();
    super.dispose();
  }
}

class AcServoPlot extends StatelessWidget {
  const AcServoPlot({
    super.key,
    required this.model,
    this.height = 180,
    this.bounds,
  });
  final AcServoPlotModel model;
  final double height;
  final TurntablePlotBounds? bounds;

  @override
  Widget build(BuildContext context) => TurntablePlot(
    repaint: model,
    height: height,
    bounds: bounds,
    rpm: () => model.points
        .map(
          (p) =>
              TurntablePlotPoint(p.timeSec, p.rpm, breakBefore: p.breakBefore),
        )
        .toList(growable: false),
    deviation: () => model.points
        .map(
          (p) => TurntablePlotPoint(
            p.timeSec,
            p.weightedDeviationPct,
            breakBefore: p.breakBefore,
          ),
        )
        .toList(growable: false),
  );
}
