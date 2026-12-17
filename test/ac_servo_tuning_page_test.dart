import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:GMTTurnTableBLE/ac_servo_controller.dart';
import 'package:GMTTurnTableBLE/ac_servo_page.dart';
import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';
import 'package:GMTTurnTableBLE/ac_servo_telemetry.dart';

class _Controller extends AcServoController {
  int reads = 0;

  @override
  bool get feedbackFresh => connected;

  @override
  bool get telemetryFresh => connected && lastTelemetry?.feedbackValid == true;

  @override
  Future<void> readAllParameters() async => reads++;
}

ServoStatus _runningStatus() => ServoStatus(
  boot: BigInt.one,
  token: BigInt.one,
  state: 7,
  owner: 1,
  evidence: 0x10,
  session: BigInt.one,
  snapshotSeq: 1,
  feedbackUs: BigInt.from(1000500),
  ageUs: 1000,
  targetRaw: -13981013,
  velocityRaw: -12582912,
  positionRaw: 0,
  unwrappedCounts: 0,
  ratioN: 10,
  ratioD: 1,
  controlword: 15,
  statusword: 0x627,
  driveError: 0,
  wkcWire: 3,
);

ServoTelemetrySample _sample({int wkc = 3}) => ServoTelemetrySample(
  boot: BigInt.one,
  session: BigInt.one,
  cycle: 2,
  beginUs: BigInt.from(1020000),
  rxUs: BigInt.from(1020500),
  controlword: 15,
  targetRaw: -27962027,
  velocityRaw: -25165824,
  positionRaw: 0,
  statusword: 0x627,
  driveError: 0,
  wkcWire: wkc,
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'tuning shows device command and feedback separately from request',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = _Controller()
        ..connected = true
        ..deviceId = 'test-servo'
        ..info = ServoInfo(
          major: 2,
          minor: 2,
          maxMessage: 220,
          boot: BigInt.one,
          features: 0x7f,
          motorLimitMrpm: 450000,
        )
        ..status = _runningStatus()
        ..statusReceivedAt = DateTime.now();
      controller.parameters[0x2002] = ServoParameterValue(
        definition: ServoParameterDefinition.byIndex(0x2002),
        value: 0,
        min: 0,
        max: 34,
        unit: 6,
        valid: true,
      );
      await tester.pumpWidget(
        MaterialApp(home: AcServoPage(controller: controller)),
      );
      await tester.pump();
      await tester.tap(find.text('설정화면'));
      await tester.pump();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('servo-speed-request')),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      Finder metric(String key, String value) => find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.text(value),
      );
      expect(metric('servo-command-rpm', '10.000000'), findsOneWidget);
      expect(metric('servo-actual-rpm', '9.000000'), findsOneWidget);
      final request = tester
          .widget<TextField>(find.byKey(const ValueKey('servo-speed-request')))
          .controller!;
      expect(request.text, '5');
      expect(controller.reads, 0); // No parameter transaction while RUNNING.

      controller.lastTelemetry = _sample();
      controller.telemetryReceivedAt = DateTime.now();
      controller.notifyListeners();
      await tester.pump();
      expect(metric('servo-command-rpm', '20.000000'), findsOneWidget);
      expect(metric('servo-actual-rpm', '18.000000'), findsOneWidget);
      expect(request.text, '5');

      controller.lastTelemetry = _sample(wkc: 1);
      controller.notifyListeners();
      await tester.pump();
      expect(metric('servo-command-rpm', '—'), findsOneWidget);
      expect(metric('servo-actual-rpm', '—'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );
}
