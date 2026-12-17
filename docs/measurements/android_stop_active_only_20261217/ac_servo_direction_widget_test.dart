import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:GMTTurnTableBLE/ac_servo_controller.dart';
import 'package:GMTTurnTableBLE/ac_servo_button_speeds.dart';
import 'package:GMTTurnTableBLE/ac_servo_page.dart';
import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';
import 'package:GMTTurnTableBLE/ac_servo_speed_profiles.dart';
import 'package:GMTTurnTableBLE/ble_permissions.dart';

class _GrantedPermissions extends BlePermissions {
  @override
  Future<BlePermissionState> check({bool request = false}) async =>
      const BlePermissionState(BlePermissionStatus.granted);
}

ServoStatus _snapshot({int state = 4}) => ServoStatus(
  boot: BigInt.one,
  token: BigInt.one,
  state: state,
  owner: 1,
  evidence: 0x1f,
  session: BigInt.one,
  snapshotSeq: 1,
  feedbackUs: BigInt.from(1000000),
  ageUs: 1000,
  targetRaw: 6990507,
  velocityRaw: 6990507,
  positionRaw: 0,
  unwrappedCounts: 8388608,
  ratioN: 10,
  ratioD: 1,
  controlword: 15,
  statusword: 0x627,
  driveError: 0,
  wkcWire: 3,
);

/// Product APIs remain real; only the final raw BLE boundary is recorded.
class _RecordingController extends AcServoController {
  _RecordingController({int state = 4}) {
    connected = true;
    deviceId = 'test-device';
    deviceName = 'Test Servo';
    info = ServoInfo(
      major: 2,
      minor: 2,
      maxMessage: 220,
      boot: BigInt.one,
      features: 0x7f,
      motorLimitMrpm: 450000,
    );
    status = _snapshot(state: state);
    statusReceivedAt = DateTime.now();
    phase = '준비 완료';
  }

  final commands = <String>[];

  // This command-boundary fake represents a controller with ongoing STATUS.
  // Real freshness expiry is covered by the stale-status page regression.
  @override
  bool get statusFresh => connected;

  // Profile application is covered over a real packet boundary in its own
  // suite. Keep this direction-only fake at the existing signed API boundary.
  @override
  Future<void> playProductPreset(
    int preset, {
    ServoSpeedProfile? profile,
    ServoSpeedProfilesStore? profilesStore,
    ServoButtonSpeedsStore? buttonSpeedsStore,
  }) => const [6, 7].contains(status?.state)
      ? setProductSpeed(preset == 0 ? 100 / 3 : 45)
      : startProductPreset(preset);

  @override
  Future<void> startPreset(int preset, {int direction = 1}) async {
    commands.add('preset:$preset:$direction');
  }

  @override
  Future<void> startRpm(double rpm) async {
    commands.add('start:$rpm');
  }

  @override
  Future<void> setSpeed(double rpm) async {
    commands.add('speed:$rpm');
  }

  @override
  Future<void> stop() async {
    commands.add('stop');
  }

  @override
  Future<void> refreshStatus() async {
    statusReceivedAt = DateTime.now();
    notifyListeners();
  }
}

Finder _key(String value) => find.byKey(ValueKey(value));

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.pumpAndSettle();
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

Future<void> _mount(
  WidgetTester tester,
  _RecordingController controller,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: AcServoPage(
        controller: controller,
        permissions: _GrantedPermissions(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openSettings(WidgetTester tester) async {
  await tester.tap(find.text('설정화면'));
  await tester.pumpAndSettle();
}

Future<void> _customRpm(WidgetTester tester, String value) async {
  final rpm = find.byWidgetPredicate(
    (widget) =>
        widget is TextField && widget.decoration?.labelText == '사용자 지정 출력축 RPM',
  );
  await tester.scrollUntilVisible(
    rpm,
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.enterText(rpm, value);
  await _tap(tester, 'servo-start');
}

bool _enabled(WidgetTester tester, String key) =>
    tester.widget<ElevatedButton>(_key(key)).onPressed != null;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'fixed negative default enables playback without a direction setup UI',
    (tester) async {
      final controller = _RecordingController();
      await _mount(tester, controller);
      expect(controller.cwMotorSign, -1);
      expect(controller.commands, isEmpty);
      expect(_enabled(tester, 'servo-preset-33'), isTrue);
      expect(_enabled(tester, 'servo-preset-45'), isTrue);
      expect(_enabled(tester, 'servo-stop'), isFalse);
      expect(_key('servo-direction-open'), findsNothing);
      await _openSettings(tester);
      for (final key in [
        'servo-direction-configure',
        'servo-direction-reset',
        'servo-direction-sign',
        'servo-direction-verified',
      ]) {
        expect(_key(key), findsNothing);
      }
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('역회전 (플래터 상면 CCW)'), findsNothing);
      await tester.scrollUntilVisible(
        _key('servo-start'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        tester.widget<FilledButton>(_key('servo-start')).onPressed,
        isNotNull,
      );
      expect(_enabled(tester, 'servo-stop'), isFalse);
      expect(controller.commands, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  testWidgets(
    'preset and positive custom requests use the negative BLE sign once',
    (tester) async {
      final controller = _RecordingController();
      await _mount(tester, controller);
      await _tap(tester, 'servo-preset-33');
      await _tap(tester, 'servo-preset-45');
      expect(controller.commands, ['preset:0:-1', 'preset:1:-1']);
      await _openSettings(tester);
      await _customRpm(tester, '5');
      expect(controller.commands, ['preset:0:-1', 'preset:1:-1', 'start:-5.0']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  testWidgets(
    'legacy saved positive mapping cannot override the app default after reconnect',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'acServo.direction.v1.test-device':
            '{"version":1,"deviceId":"test-device","deviceName":"Test Servo",'
            '"cwMotorSign":1,"mechanism":"legacy","observationFace":"legacy",'
            '"confirmedAt":"2026-12-15T01:00:00.000Z"}',
      });
      final controller = _RecordingController(state: 7);
      await _mount(tester, controller);
      expect(controller.cwMotorSign, -1);
      expect(controller.commands, isEmpty);
      controller.connected = false;
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(_enabled(tester, 'servo-preset-45'), isFalse);
      controller.connected = true;
      controller.statusReceivedAt = DateTime.now();
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(controller.cwMotorSign, -1);
      expect(controller.status!.state, 7);
      expect(controller.commands, isEmpty);
      expect(_enabled(tester, 'servo-preset-45'), isTrue);
      await _tap(tester, 'servo-preset-45');
      expect(controller.commands, ['speed:-45.0']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  testWidgets(
    'running custom speed changes preserve motion until explicitly requested',
    (tester) async {
      final controller = _RecordingController(state: 7);
      await _mount(tester, controller);
      await _openSettings(tester);
      expect(controller.commands, isEmpty);
      expect(controller.status!.state, 7);
      await _customRpm(tester, '12.5');
      expect(controller.commands, ['speed:-12.5']);
      expect(controller.status!.state, 7);
      expect(_enabled(tester, 'servo-stop'), isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );
}
