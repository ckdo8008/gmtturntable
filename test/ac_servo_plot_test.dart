import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:GMTTurnTableBLE/ac_servo_plot.dart';
import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';
import 'package:GMTTurnTableBLE/ac_servo_telemetry.dart';
import 'package:GMTTurnTableBLE/wow_flutter_meter.dart';

const _target = 6990507;

ServoTelemetrySample _sample(
  int cycle,
  int elapsedUs, {
  int velocity = _target,
  int target = _target,
  int wkc = 3,
  int error = 0,
  int session = 1,
  int boot = 1,
  int? beginElapsedUs,
}) => ServoTelemetrySample(
  boot: BigInt.from(boot),
  session: BigInt.from(session),
  cycle: cycle,
  beginUs: BigInt.from(1000000 + (beginElapsedUs ?? elapsedUs)),
  rxUs: BigInt.from(1000500 + elapsedUs),
  controlword: 15,
  targetRaw: target,
  velocityRaw: velocity,
  positionRaw: 0,
  statusword: 0x0627,
  driveError: error,
  wkcWire: wkc,
);

ServoStatus _status(
  int elapsedUs, {
  int session = 1,
  int boot = 1,
  int sequence = 1,
  int age = 1000,
  int evidence = 0x10,
  int velocity = _target,
  int target = _target,
  int state = 7,
  int ratioN = 10,
}) => ServoStatus(
  boot: BigInt.from(boot),
  token: BigInt.one,
  state: state,
  owner: 1,
  evidence: evidence,
  session: BigInt.from(session),
  snapshotSeq: sequence,
  feedbackUs: BigInt.from(1000500 + elapsedUs),
  ageUs: age,
  targetRaw: target,
  velocityRaw: velocity,
  positionRaw: 0,
  unwrappedCounts: 0,
  ratioN: ratioN,
  ratioD: 1,
  controlword: 15,
  statusword: 0x0627,
  driveError: 0,
  wkcWire: 3,
);

void main() {
  test(
    'weighted curve matches FOC sample-rate EMA and previous-sample ordering',
    () {
      final model = AcServoPlotModel();
      addTearDown(model.dispose);
      final foc = WowFlutterMeter(windowSec: 20);
      var elapsedUs = 0;
      double? fs;
      for (var i = 0; i < 150; i++) {
        final dtUs = [20000, 18000, 22000][i % 3];
        if (i > 0) {
          elapsedUs += dtUs;
          final instant = 1e6 / dtUs;
          fs = fs == null ? instant : fs * 0.9 + instant * 0.1;
          foc.updateFs(fs);
        }
        final raw = _sample(
          i + 1,
          elapsedUs,
          target: -_target,
          velocity: -_target + (1400 * math.sin(i * 0.2)).round(),
        );
        final previousWeighted = foc.lastWeightedDevPct;
        model.ingestTelemetry(raw, ratioN: 10, ratioD: 1, cwMotorSign: -1);
        if (i == 0) {
          expect(model.points.last.weightedDeviationPct, isNull);
        } else {
          expect(
            model.points.last.weightedDeviationPct,
            closeTo(previousWeighted, 1e-12),
          );
          expect(model.weightedSampleHz, closeTo(fs!, 1e-12));
        }
        final rpm = -raw.outputRpm(10, 1);
        final target = -raw.outputTargetRpm(10, 1);
        foc.pushSampleOnly(
          100 * (rpm - target) / target,
          timeSec: raw.rxUs.toDouble() / 1e6,
        );
      }
      expect(model.rmsDeviationPct, greaterThan(0));
      expect(model.sampleCount, 150);
    },
  );

  test(
    'weighted curve is invariant to product sign while raw deviation is retained',
    () {
      final a = AcServoPlotModel();
      final b = AcServoPlotModel();
      addTearDown(a.dispose);
      addTearDown(b.dispose);
      for (var i = 0; i < 40; i++) {
        final raw = _sample(
          i + 1,
          i * 20000,
          target: -_target,
          velocity: -_target + i * 14,
        );
        a.ingestTelemetry(raw, ratioN: 10, ratioD: 1, cwMotorSign: -1);
        b.ingestTelemetry(raw, ratioN: 10, ratioD: 1, cwMotorSign: 1);
        expect(
          a.points.last.weightedDeviationPct,
          b.points.last.weightedDeviationPct,
        );
      }
      expect(a.points.last.rpm, -b.points.last.rpm!);
      expect(a.points.last.deviationPct, -b.points.last.deviationPct!);
      expect(a.rmsDeviationPct, b.rmsDeviationPct);
    },
  );

  test(
    'invalid feedback, faults, missing cycles and changed targets reset orange only',
    () {
      final model = AcServoPlotModel();
      addTearDown(model.dispose);
      for (var i = 0; i < 4; i++) {
        model.ingestTelemetry(
          _sample(i + 1, i * 20000, velocity: _target + i * 1000),
          ratioN: 10,
          ratioD: 1,
        );
      }
      expect(model.points.last.weightedDeviationPct, isNot(0));
      model.ingestTelemetry(_sample(5, 80000, wkc: 1), ratioN: 10, ratioD: 1);
      expect(model.points.last.weightedDeviationPct, isNull);
      expect(model.points.last.rpm, isNull);
      expect(model.weightedSampleHz, isNull);
      model.ingestTelemetry(
        _sample(6, 100000, velocity: _target + 50000),
        ratioN: 10,
        ratioD: 1,
      );
      expect(model.points.last.weightedDeviationPct, isNull);
      model.ingestTelemetry(
        _sample(7, 120000, velocity: _target + 50000),
        ratioN: 10,
        ratioD: 1,
      );
      expect(model.points.last.weightedDeviationPct, 0);
      model.ingestTelemetry(
        _sample(8, 140000, error: 12),
        ratioN: 10,
        ratioD: 1,
      );
      expect(model.points.last.rpm, isNotNull);
      expect(model.points.last.weightedDeviationPct, isNull);
      model.ingestTelemetry(_sample(9, 160000), ratioN: 10, ratioD: 1);
      expect(model.points.last.weightedDeviationPct, isNull);
      model.ingestTelemetry(_sample(11, 200000), ratioN: 10, ratioD: 1);
      expect(model.points.last.weightedDeviationPct, isNull);
      expect(model.missingCount, 1);
      model.ingestTelemetry(
        _sample(12, 220000, target: 0),
        ratioN: 10,
        ratioD: 1,
      );
      expect(model.points.last.weightedDeviationPct, isNull);
      model.ingestTelemetry(
        _sample(13, 240000, target: _target * 2),
        ratioN: 10,
        ratioD: 1,
      );
      expect(model.points.last.weightedDeviationPct, isNull);
      model.ingestTelemetry(
        _sample(14, 260000, target: _target * 2),
        ratioN: 10,
        ratioD: 1,
      );
      expect(model.points.last.weightedDeviationPct, 0);
      model.ingestTelemetry(
        _sample(15, 280000, target: _target),
        ratioN: 10,
        ratioD: 1,
      );
      expect(model.points.last.weightedDeviationPct, isNull);
      expect(model.invalidCount, 1);
      expect(model.faultCount, 1);
      expect(model.rmsDeviationPct, isNotNull);
      model.ingestTelemetry(_sample(1, 0, session: 2), ratioN: 10, ratioD: 1);
      expect(model.points.single.weightedDeviationPct, isNull);
      expect(model.weightedSampleHz, isNull);
    },
  );

  test(
    'duplicate STATUS time clears filter and sampling history without held orange',
    () {
      final model = AcServoPlotModel();
      addTearDown(model.dispose);
      model.ingestStatus(_status(0));
      model.ingestStatus(_status(250000, velocity: _target + 1000));
      model.ingestStatus(_status(500000, velocity: _target + 2000));
      expect(model.weightedSampleHz, 4);
      model.ingestStatus(_status(500000, velocity: _target + 9999));
      expect(model.weightedSampleHz, isNull);
      expect(model.duplicateCount, 1);
      model.ingestStatus(_status(750000));
      expect(model.points.last.weightedDeviationPct, isNull);
      expect(model.points.last.breakBefore, isTrue);
      expect(model.retainedCount, 4);
    },
  );

  test('confirmed telemetry mapping converts both speed and target once', () {
    final model = AcServoPlotModel();
    addTearDown(model.dispose);
    final raw = _sample(1, 0, velocity: -1100000, target: -1000000);
    model.ingestTelemetry(raw, ratioN: 10, ratioD: 1, cwMotorSign: -1);
    expect(model.latestRpm, closeTo(1100000 * 60 / 8388608 / 10, 1e-12));
    expect(model.latestTargetRpm, closeTo(1000000 * 60 / 8388608 / 10, 1e-12));
    expect(model.points.single.deviationPct, closeTo(10, 1e-10));
    expect(model.rmsDeviationPct, closeTo(10, 1e-10));
    expect(model.meanRpm, greaterThan(0));
    expect(model.directionLabel, contains('CW 정상 재생 +'));
    expect(raw.velocityRaw, -1100000);
    expect(raw.targetRaw, -1000000);
    model.ingestTelemetry(
      _sample(2, 20000, velocity: 1100000, target: 1000000),
      ratioN: 10,
      ratioD: 1,
      cwMotorSign: -1,
    );
    expect(model.latestRpm, lessThan(0));
    expect(model.latestTargetRpm, lessThan(0));
    expect(model.points.last.deviationPct, closeTo(-10, 1e-10));
    expect(model.sampleCount, 2);
  });

  test(
    'STATUS mapping preserves raw signs and supports both confirmed signs',
    () {
      final model = AcServoPlotModel();
      addTearDown(model.dispose);
      final raw = _status(0, velocity: -1100000, target: -1000000);
      model.ingestStatus(raw, cwMotorSign: -1);
      expect(model.latestRpm, closeTo(-raw.outputEstimatedRpm, 1e-12));
      expect(model.latestTargetRpm, closeTo(-raw.outputTargetRpm, 1e-12));
      expect(model.points.single.deviationPct, closeTo(10, 1e-10));
      model.ingestStatus(raw, cwMotorSign: 1);
      expect(model.retainedCount, 1);
      expect(model.latestRpm, raw.outputEstimatedRpm);
      expect(model.latestTargetRpm, raw.outputTargetRpm);
      expect(model.points.single.deviationPct, closeTo(-10, 1e-10));
      expect(raw.velocityRaw, -1100000);
      expect(raw.targetRaw, -1000000);
    },
  );

  test(
    'mapping changes clear incompatible telemetry coordinates and counters',
    () {
      final model = AcServoPlotModel();
      addTearDown(model.dispose);
      final raw = _sample(1, 0, velocity: -_target, target: -_target);
      model.ingestTelemetry(raw, ratioN: 10, ratioD: 1);
      expect(model.latestRpm, lessThan(0));
      expect(model.directionLabel, contains('모터/BLE 기준'));
      expect(model.directionLabel, contains('미확정'));
      for (final sign in <int?>[1, -1, null]) {
        model.ingestTelemetry(raw, ratioN: 10, ratioD: 1, cwMotorSign: sign);
        expect(model.retainedCount, 1);
        expect(model.receivedCount, 1);
        expect(model.duplicateCount, 0);
        expect(
          model.latestRpm,
          closeTo(raw.outputRpm(10, 1) * (sign ?? 1), 1e-12),
        );
        expect(model.points.single.timeSec, 0);
      }
      model.ingestTelemetry(raw, ratioN: 10, ratioD: 1, cwMotorSign: -1);
      model.reset();
      expect(model.directionLabel, contains('미확정'));
      expect(model.points, isEmpty);
    },
  );

  test(
    'changed mapping clears high-rate history even during active capture',
    () {
      final model = AcServoPlotModel();
      addTearDown(model.dispose);
      model.ingestTelemetry(
        _sample(1, 0),
        ratioN: 10,
        ratioD: 1,
        cwMotorSign: 1,
      );
      model.ingestTelemetry(
        _sample(2, 20000),
        ratioN: 10,
        ratioD: 1,
        cwMotorSign: 1,
      );
      model.ingestStatus(_status(0), highRateExpected: true, cwMotorSign: -1);
      expect(model.source, ServoPlotSource.status);
      expect(model.retainedCount, 1);
      expect(model.latestRpm, lessThan(0));
      model.ingestTelemetry(
        _sample(3, 40000),
        ratioN: 10,
        ratioD: 1,
        cwMotorSign: -1,
      );
      expect(model.source, ServoPlotSource.telemetry);
      expect(model.retainedCount, 1);
      expect(model.latestRpm, lessThan(0));
    },
  );

  test('invalid mapping values cannot alter the graph domain', () {
    final model = AcServoPlotModel();
    addTearDown(model.dispose);
    model.ingestStatus(_status(0));
    for (final invalid in [0, 2, -2]) {
      expect(
        () => model.ingestTelemetry(
          _sample(1, 0),
          ratioN: 10,
          ratioD: 1,
          cwMotorSign: invalid,
        ),
        throwsArgumentError,
      );
      expect(
        () => model.ingestStatus(_status(250000), cwMotorSign: invalid),
        throwsArgumentError,
      );
    }
    expect(model.retainedCount, 1);
    expect(model.receivedCount, 1);
    expect(model.directionLabel, contains('미확정'));
  });

  test(
    '1000 high-rate samples retain micro variations and use device time',
    () {
      final model = AcServoPlotModel();
      addTearDown(model.dispose);
      for (var i = 0; i < 1000; i++) {
        model.ingestTelemetry(
          _sample(
            i + 1,
            i * 20000,
            velocity: _target + (i.isEven ? -140 : 140),
          ),
          ratioN: 10,
          ratioD: 1,
        );
      }
      expect(model.sampleCount, 1000);
      expect(model.retainedCount, 1000);
      expect(model.source, ServoPlotSource.telemetry);
      expect(model.points.last.timeSec, closeTo(19.98, 1e-9));
      expect(model.estimatedSampleHz, closeTo(50, 1e-9));
      expect(model.peakToPeakRpm, closeTo(280 * 60 / 8388608 / 10, 1e-12));
      expect(model.rpmMax - model.rpmMin, lessThan(0.001));
      expect(model.rpmMax - model.rpmMin, greaterThan(model.peakToPeakRpm!));
      expect(model.rmsDeviationPct, greaterThan(0));
    },
  );

  test(
    'window is twenty device seconds and never an index-based 120-point trace',
    () {
      final model = AcServoPlotModel();
      addTearDown(model.dispose);
      for (var i = 0; i <= 1500; i++) {
        model.ingestTelemetry(_sample(i + 1, i * 20000), ratioN: 10, ratioD: 1);
      }
      expect(model.retainedCount, 1001);
      expect(model.points.first.timeSec, 10);
      expect(model.points.last.timeSec, 30);
      expect(model.timeStartSec, 10);
      expect(model.timeEndSec, 30);
    },
  );

  test(
    'device timestamps preserve irregular intervals without creating samples',
    () {
      final model = AcServoPlotModel();
      addTearDown(model.dispose);
      final timestamps = [0, 20000, 40000, 100000];
      for (var i = 0; i < timestamps.length; i++) {
        model.ingestTelemetry(
          _sample(i + 1, timestamps[i]),
          ratioN: 10,
          ratioD: 1,
        );
      }
      expect(model.points.map((p) => p.timeSec), [0, 0.02, 0.04, 0.1]);
      expect(model.retainedCount, 4);
      expect(model.estimatedSampleHz, closeTo(30, 1e-9));
    },
  );

  test(
    'cycle gaps break the trace while duplicates and reverse packets are rejected',
    () {
      final model = AcServoPlotModel();
      addTearDown(model.dispose);
      for (final cycle in [1, 2, 5, 5, 4, 6]) {
        model.ingestTelemetry(
          _sample(cycle, cycle * 20000),
          ratioN: 10,
          ratioD: 1,
        );
      }
      expect(model.points.length, 4);
      expect(model.points[2].breakBefore, isTrue);
      expect(model.points[3].breakBefore, isFalse);
      expect(model.missingCount, 2);
      expect(model.duplicateCount, 1);
      expect(model.outOfOrderCount, 1);
      expect(model.gapCount, 1);
    },
  );

  for (final invalidElapsedUs in [20000, 40000]) {
    test(
      'a newer cycle with nonmonotonic time $invalidElapsedUs is not counted as missing later',
      () {
        final model = AcServoPlotModel();
        addTearDown(model.dispose);
        model.ingestTelemetry(_sample(1, 40000), ratioN: 10, ratioD: 1);
        model.ingestTelemetry(
          _sample(2, invalidElapsedUs),
          ratioN: 10,
          ratioD: 1,
        );
        model.ingestTelemetry(_sample(3, 60000), ratioN: 10, ratioD: 1);
        expect(model.receivedCount, 3);
        expect(model.lastCycle, 3);
        expect(model.outOfOrderCount, 1);
        expect(model.duplicateCount, 0);
        expect(model.missingCount, 0);
        expect(model.points.length, 2);
        expect(model.points.last.breakBefore, isTrue);
        expect(model.points.map((p) => p.timeSec), [0, 0.02]);
      },
    );
  }

  test(
    'regressing preparation times cannot hide behind increasing receive times',
    () {
      final model = AcServoPlotModel();
      addTearDown(model.dispose);
      model.ingestTelemetry(_sample(1, 20000), ratioN: 10, ratioD: 1);
      model.ingestTelemetry(
        _sample(2, 40000, beginElapsedUs: 10000),
        ratioN: 10,
        ratioD: 1,
      );
      model.ingestTelemetry(
        _sample(3, 60000, beginElapsedUs: 20000),
        ratioN: 10,
        ratioD: 1,
      );
      model.ingestTelemetry(_sample(4, 80000), ratioN: 10, ratioD: 1);
      expect(model.outOfOrderCount, 2);
      expect(model.missingCount, 0);
      expect(model.lastCycle, 4);
      expect(model.points.length, 2);
      expect(model.points.last.breakBefore, isTrue);
      model.ingestTelemetry(_sample(1, 0, session: 2), ratioN: 10, ratioD: 1);
      expect(model.outOfOrderCount, 0);
      expect(model.points.single.timeSec, 0);
    },
  );

  test(
    'invalid WKC makes a gap and fault feedback is plotted but excluded from statistics',
    () {
      final model = AcServoPlotModel();
      addTearDown(model.dispose);
      model.ingestTelemetry(_sample(1, 0), ratioN: 10, ratioD: 1);
      model.ingestTelemetry(
        _sample(2, 20000, wkc: 0, velocity: 0),
        ratioN: 10,
        ratioD: 1,
      );
      model.ingestTelemetry(_sample(3, 40000), ratioN: 10, ratioD: 1);
      model.ingestTelemetry(
        _sample(4, 60000, error: 12, velocity: _target * 2),
        ratioN: 10,
        ratioD: 1,
      );
      expect(model.points[1].rpm, isNull);
      expect(model.points[2].breakBefore, isTrue);
      expect(model.points[3].rpm, isNotNull);
      expect(model.points[3].normal, isFalse);
      expect(model.invalidCount, 1);
      expect(model.faultCount, 1);
      expect(model.sampleCount, 3);
      expect(model.normalSampleCount, 2);
      expect(model.meanRpm, closeTo(_target * 60 / 8388608 / 10, 1e-12));
      expect(model.peakToPeakRpm, 0);
      expect(model.rmsDeviationPct, 0);
    },
  );

  test(
    'target error RMS includes a constant target offset and handles zero target',
    () {
      final model = AcServoPlotModel();
      addTearDown(model.dispose);
      model.ingestTelemetry(
        _sample(1, 0, target: 1000000, velocity: 1100000),
        ratioN: 10,
        ratioD: 1,
      );
      model.ingestTelemetry(
        _sample(2, 20000, target: 1000000, velocity: 1100000),
        ratioN: 10,
        ratioD: 1,
      );
      expect(model.rmsDeviationPct, closeTo(10, 1e-10));
      model.reset();
      model.ingestTelemetry(
        _sample(1, 0, target: 0, velocity: 0),
        ratioN: 10,
        ratioD: 1,
      );
      expect(model.rmsDeviationPct, isNull);
      expect(model.points.single.deviationPct, isNull);
    },
  );

  test(
    'terminal cycle cannot wrap into the same capture and new session resets it',
    () {
      final model = AcServoPlotModel();
      addTearDown(model.dispose);
      model.ingestTelemetry(_sample(0xffffffff, 0), ratioN: 10, ratioD: 1);
      model.ingestTelemetry(_sample(0, 20000), ratioN: 10, ratioD: 1);
      model.ingestTelemetry(_sample(1, 40000), ratioN: 10, ratioD: 1);
      expect(model.retainedCount, 1);
      expect(model.outOfOrderCount, 2);
      model.ingestTelemetry(_sample(1, 0, session: 2), ratioN: 10, ratioD: 1);
      expect(model.retainedCount, 1);
      expect(model.outOfOrderCount, 0);
      expect(model.points.single.timeSec, 0);
    },
  );

  test(
    'STATUS snapshot jumps are not counted as packet loss and stale feedback is invalid',
    () {
      final model = AcServoPlotModel();
      addTearDown(model.dispose);
      model.ingestStatus(_status(0));
      model.ingestStatus(_status(250000, sequence: 13));
      model.ingestStatus(_status(500000, sequence: 26, age: 0xffffffff));
      expect(model.source, ServoPlotSource.status);
      expect(model.missingCount, 0);
      expect(model.estimatedSampleHz, closeTo(4, 1e-10));
      expect(model.points.last.rpm, isNull);
      expect(model.invalidCount, 1);
    },
  );

  test(
    'active telemetry excludes lower-rate STATUS even when its session snapshot lags',
    () {
      var now = DateTime(2026);
      final model = AcServoPlotModel(now: () => now);
      addTearDown(model.dispose);
      model.ingestStatus(_status(0));
      model.ingestTelemetry(_sample(1, 0, session: 2), ratioN: 10, ratioD: 1);
      model.ingestTelemetry(
        _sample(2, 20000, session: 2),
        ratioN: 10,
        ratioD: 1,
      );
      now = now.add(const Duration(seconds: 2));
      model.ingestStatus(_status(250000, session: 1), highRateExpected: true);
      expect(model.source, ServoPlotSource.telemetry);
      expect(model.retainedCount, 2);
      model.ingestStatus(_status(250000, session: 2));
      expect(model.source, ServoPlotSource.status);
      expect(model.retainedCount, 1);
      expect(model.sourceLabel, contains('STATUS'));
    },
  );

  test(
    'ratio changes reset the graph instead of blending incompatible output speeds',
    () {
      final model = AcServoPlotModel();
      addTearDown(model.dispose);
      model.ingestTelemetry(_sample(1, 0), ratioN: 10, ratioD: 1);
      model.ingestTelemetry(_sample(2, 20000), ratioN: 20, ratioD: 1);
      expect(model.retainedCount, 1);
      expect(model.latestRpm, closeTo(_target * 60 / 8388608 / 20, 1e-12));
    },
  );

  test(
    'joining an existing capture distinguishes earlier unobserved cycles from loss',
    () {
      final model = AcServoPlotModel();
      addTearDown(model.dispose);
      model.ingestTelemetry(_sample(50, 0), ratioN: 10, ratioD: 1);
      model.ingestTelemetry(_sample(51, 20000), ratioN: 10, ratioD: 1);
      expect(model.firstCycle, 50);
      expect(model.lastCycle, 51);
      expect(model.initialUnobservedCount, 49);
      expect(model.missingCount, 0);
      model.ingestTelemetry(_sample(53, 60000), ratioN: 10, ratioD: 1);
      expect(model.missingCount, 1);
      expect(model.initialUnobservedCount, 49);
      model.reset();
      expect(model.firstCycle, isNull);
      expect(model.lastCycle, isNull);
      expect(model.initialUnobservedCount, 0);
    },
  );

  test(
    'fresh old STATUS is ignored but a later stopped session and stopped ratio can reset it',
    () {
      var now = DateTime(2026);
      final model = AcServoPlotModel(now: () => now);
      addTearDown(model.dispose);
      model.ingestTelemetry(_sample(1, 0, session: 2), ratioN: 10, ratioD: 1);
      model.ingestTelemetry(
        _sample(2, 20000, session: 2),
        ratioN: 10,
        ratioD: 1,
      );
      model.ingestStatus(
        _status(250000, session: 1, state: 2),
        highRateExpected: true,
      );
      expect(model.source, ServoPlotSource.telemetry);
      expect(model.retainedCount, 2);
      now = now.add(const Duration(seconds: 2));
      model.ingestStatus(
        _status(500000, session: 3, state: 2),
        highRateExpected: true,
      );
      expect(model.source, ServoPlotSource.status);
      expect(model.retainedCount, 1);
      model.ingestTelemetry(
        _sample(1, 600000, session: 4),
        ratioN: 10,
        ratioD: 1,
      );
      model.ingestStatus(
        _status(620000, session: 4, state: 4, ratioN: 20),
        highRateExpected: true,
      );
      expect(model.source, ServoPlotSource.status);
      expect(model.latestRpm, closeTo(_target * 60 / 8388608 / 20, 1e-12));
    },
  );

  testWidgets(
    'drawing is throttled to 20 FPS while all high-rate samples are kept',
    (tester) async {
      final model = AcServoPlotModel();
      addTearDown(model.dispose);
      var notifications = 0;
      model.addListener(() => notifications++);
      for (var i = 0; i < 1000; i++) {
        model.ingestTelemetry(_sample(i + 1, i * 20000), ratioN: 10, ratioD: 1);
      }
      expect(model.retainedCount, 1000);
      expect(notifications, 0);
      await tester.pump(const Duration(milliseconds: 49));
      expect(notifications, 0);
      await tester.pump(const Duration(milliseconds: 1));
      expect(notifications, 1);
    },
  );

  for (final width in [280.0, 360.0, 800.0]) {
    testWidgets('plot paints an empty and signed trace at width $width', (
      tester,
    ) async {
      final model = AcServoPlotModel();
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: width,
              child: AcServoPlot(model: model),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      for (var i = 0; i < 51; i++) {
        model.ingestTelemetry(
          _sample(
            i + 1,
            i * 20000,
            target: -_target,
            velocity: -_target + (i.isEven ? 100 : -100),
          ),
          ratioN: 10,
          ratioD: 1,
        );
      }
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
      expect(model.meanRpm, lessThan(0));
      await tester.pumpWidget(const SizedBox());
      model.dispose();
    });
  }
}
