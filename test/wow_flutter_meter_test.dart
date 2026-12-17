import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import 'package:GMTTurnTableBLE/wow_flutter_meter.dart';

void main() {
  test('FOC coefficient refresh keeps its existing per-update state reset', () {
    final meter = WowFlutterMeter(windowSec: 20);
    final bandSine = math.sin(2 * math.pi * 4 / 50);
    final bandGain = (bandSine / 2) / (1 + bandSine / 2);
    final lowOmega = 2 * math.pi * 22.5 / 50;
    final lowGain =
        ((1 - math.cos(lowOmega)) / 2) / (1 + math.sin(lowOmega) / (2 * 0.707));
    final firstStepGain = bandGain * lowGain;
    meter.pushSampleOnly(0, timeSec: 0);
    meter.updateFs(50);
    meter.pushSampleOnly(1, timeSec: 0.02);
    expect(meter.lastWeightedDevPct, closeTo(firstStepGain * 0.5, 1e-15));
    final plottedPrevious = meter.lastWeightedDevPct;
    meter.updateFs(50);
    expect(meter.lastWeightedDevPct, plottedPrevious);
    meter.pushSampleOnly(3, timeSec: 0.04);
    expect(
      meter.lastWeightedDevPct,
      closeTo(firstStepGain * (3 - 4 / 3), 1e-15),
    );
  });

  test(
    'device time bounds the window independently of host execution speed',
    () {
      final deviceTimed = WowFlutterMeter(windowSec: 0.5);
      final wallClock = WowFlutterMeter(windowSec: 20);
      for (var i = 0; i < 60; i++) {
        final value = math.sin(i / 4);
        deviceTimed.pushSampleOnly(value, timeSec: i * 0.02);
        wallClock.pushSampleOnly(value);
      }
      expect(deviceTimed.computeNow(), isNull);
      expect(wallClock.computeNow(), isNotNull);
    },
  );

  test('optional device times preserve existing FOC numerical processing', () {
    final deviceTimed = WowFlutterMeter(windowSec: 20);
    final existingCalls = WowFlutterMeter(windowSec: 20);
    for (var i = 0; i < 100; i++) {
      if (i > 0) {
        deviceTimed.updateFs(50);
        existingCalls.updateFs(50);
      }
      final value = 0.2 + math.sin(i * 0.2) / 100;
      expect(deviceTimed.lastWeightedDevPct, existingCalls.lastWeightedDevPct);
      deviceTimed.pushSampleOnly(value, timeSec: i * 0.02);
      existingCalls.pushSampleOnly(value);
    }
    final device = deviceTimed.computeNow()!;
    final existing = existingCalls.computeNow()!;
    expect(device.wrmsPct, existing.wrmsPct);
    expect(device.twoSigmaPct, existing.twoSigmaPct);
    expect(device.wWrmsPct, existing.wWrmsPct);
    expect(device.wTwoSigmaPct, existing.wTwoSigmaPct);
  });

  test(
    'existing mean removal keeps constant target offset out of this curve',
    () {
      final offset = WowFlutterMeter(windowSec: 20);
      final zeroMean = WowFlutterMeter(windowSec: 20);
      for (var i = 0; i < 60; i++) {
        offset.updateFs(50);
        zeroMean.updateFs(50);
        final value = i.isEven ? -1.0 : 1.0;
        offset.pushSampleOnly(10 + value, timeSec: i * 0.02);
        zeroMean.pushSampleOnly(value, timeSec: i * 0.02);
        expect(
          offset.lastWeightedDevPct,
          closeTo(zeroMean.lastWeightedDevPct, 1e-12),
        );
      }
      final result = offset.computeNow()!;
      expect(result.wrmsPct, 1);
      expect(result.twoSigmaPct, 2);
    },
  );

  test(
    'reset preserves FOC coefficient readiness but clears its sample window',
    () {
      final meter = WowFlutterMeter(windowSec: 20)..updateFs(50);
      for (var i = 0; i < 60; i++) {
        meter.pushSampleOnly(i.isEven ? 1 : -1, timeSec: i * 0.02);
      }
      expect(meter.computeNow(), isNotNull);
      meter.reset();
      expect(meter.lastWeightedDevPct, 0);
      expect(meter.computeNow(), isNull);
      final fresh = WowFlutterMeter(windowSec: 20)..updateFs(50);
      for (final value in [0.2, -0.1, 0.5]) {
        meter.pushSampleOnly(value, timeSec: 5);
        fresh.pushSampleOnly(value, timeSec: 5);
        expect(meter.lastWeightedDevPct, fresh.lastWeightedDevPct);
      }
    },
  );
}
