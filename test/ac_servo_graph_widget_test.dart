import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:GMTTurnTableBLE/ac_servo_controller.dart';
import 'package:GMTTurnTableBLE/ac_servo_page.dart';
import 'package:GMTTurnTableBLE/ac_servo_plot.dart';
import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';
import 'package:GMTTurnTableBLE/ac_servo_telemetry.dart';
import 'package:GMTTurnTableBLE/turntable_plot.dart';

class _GraphController extends AcServoController {
  final frames = StreamController<ServoTelemetrySample>.broadcast(sync: true);

  @override
  Stream<ServoTelemetrySample> get telemetrySamples => frames.stream;
}

ServoStatus _status() => ServoStatus(
  boot: BigInt.one,
  token: BigInt.one,
  state: 7,
  owner: 1,
  evidence: 0x10,
  session: BigInt.one,
  snapshotSeq: 1,
  feedbackUs: BigInt.from(1000000),
  ageUs: 1000,
  targetRaw: -6990507,
  velocityRaw: -6990507,
  positionRaw: 0,
  unwrappedCounts: 0,
  ratioN: 10,
  ratioD: 1,
  controlword: 15,
  statusword: 0x627,
  driveError: 0,
  wkcWire: 3,
);

ServoTelemetrySample _sample(int cycle, {int wkc = 3}) => ServoTelemetrySample(
  boot: BigInt.one,
  session: BigInt.one,
  cycle: cycle,
  beginUs: BigInt.from(1000000 + (cycle - 1) * 20000),
  rxUs: BigInt.from(1000500 + (cycle - 1) * 20000),
  controlword: 15,
  targetRaw: -6990507,
  velocityRaw: -6990507 + (cycle.isEven ? 14 : -14),
  positionRaw: cycle * 100,
  statusword: 0x627,
  driveError: 0,
  wkcWire: wkc,
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'page keeps 1000 telemetry samples and displays actual rate and invalid gaps',
    (tester) async {
      final c = _GraphController()
        ..connected = true
        ..deviceId = 'test-device'
        ..deviceName = 'Test Servo'
        ..info = ServoInfo(
          major: 2,
          minor: 2,
          maxMessage: 220,
          boot: BigInt.one,
          features: 0x3f,
          motorLimitMrpm: 450000,
        )
        ..status = _status()
        ..statusReceivedAt = DateTime.now()
        ..telemetrySubscribed = true
        ..telemetryArmed = true
        ..telemetrySession = BigInt.one;
      await tester.pumpWidget(MaterialApp(home: AcServoPage(controller: c)));
      await tester.pump();
      for (var cycle = 1; cycle <= 1000; cycle++) {
        final sample = _sample(cycle);
        c.lastTelemetry = sample;
        c.telemetryReceivedAt = DateTime.now();
        c.frames.add(sample);
      }
      await tester.pump(const Duration(milliseconds: 50));
      await tester.scrollUntilVisible(
        find.text('Plot (RPM / weighted dev%)'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byType(TurntablePlotCard), findsOneWidget);
      expect(tester.getSize(find.byType(TurntablePlot)).height, 180);
      expect(
        tester.widget<AcServoPlot>(find.byType(AcServoPlot)).bounds,
        isNull,
      );
      await tester.tap(find.byKey(const ValueKey('plot-scale-toggle')));
      await tester.pump();
      final frozen = tester
          .widget<AcServoPlot>(find.byType(AcServoPlot))
          .bounds;
      expect(frozen, isNotNull);
      expect(frozen!.rpmMin, lessThan(5));
      expect(frozen.rpmMax, greaterThan(5));
      expect(
        tester
            .widget<TurntablePlotCard>(find.byType(TurntablePlotCard))
            .scaleLocked,
        isTrue,
      );
      await tester.tap(find.byKey(const ValueKey('plot-scale-toggle')));
      await tester.pump();
      expect(
        tester.widget<AcServoPlot>(find.byType(AcServoPlot)).bounds,
        isNull,
      );
      await tester.scrollUntilVisible(
        find.text('계측 정보'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.textContaining('수신 표본율: 50.0 Hz · 최근 20초 유효 1000 / 1000 표본'),
        findsOneWidget,
      );
      expect(find.text('0.000020'), findsOneWidget);
      expect(find.text('5.000000'), findsOneWidget);
      expect(find.textContaining('수집 구간 #1–#1000'), findsOneWidget);
      final invalid = _sample(1001, wkc: 1);
      c.lastTelemetry = invalid;
      c.telemetryReceivedAt = DateTime.now();
      c.frames.add(invalid);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.textContaining('무효 1'), findsOneWidget);
      expect(find.textContaining('최근 20초 유효 1000 / 1001 표본'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await c.frames.close();
      c.dispose();
    },
  );
}
