import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:GMTTurnTableBLE/ac_servo_controller.dart';
import 'package:GMTTurnTableBLE/ac_servo_page.dart';
import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';
import 'package:GMTTurnTableBLE/ble_permissions.dart';

class _GrantedPermissions extends BlePermissions {
  @override
  Future<BlePermissionState> check({bool request = false}) async =>
      const BlePermissionState(BlePermissionStatus.granted);
}

ServoStatus _status(int state) => ServoStatus(
  boot: BigInt.one,
  token: BigInt.one,
  state: state,
  owner: 1,
  evidence: state == 2 ? 7 : 0,
  session: BigInt.one,
  snapshotSeq: 0,
  feedbackUs: BigInt.zero,
  ageUs: 0xffffffff,
  targetRaw: 0,
  velocityRaw: 0,
  positionRaw: 0,
  unwrappedCounts: 0,
  ratioN: 10,
  ratioD: 1,
  controlword: 0,
  statusword: 0,
  driveError: 0,
  wkcWire: 0,
);

class _StopController extends AcServoController {
  _StopController(int state) {
    connected = true;
    deviceId = 'stop-guard-device';
    info = ServoInfo(
      major: 2,
      minor: 3,
      maxMessage: 220,
      boot: BigInt.one,
      features: 0x7fff,
      motorLimitMrpm: 450000,
    );
    status = _status(state);
    statusReceivedAt = DateTime.now();
  }
  final commands = <String>[];
  Completer<void>? completion;
  @override
  bool get statusFresh => connected;
  @override
  Future<void> refreshStatus() async {}
  @override
  Future<void> stop() async {
    if (!canStop) return;
    commands.add('stop');
    stopping = true;
    notifyListeners();
    await completion?.future;
    status = _status(4);
    stopping = false;
    notifyListeners();
  }
}

Finder _key(String value) => find.byKey(ValueKey(value));
bool _stopEnabled(WidgetTester tester) =>
    tester.widget<ElevatedButton>(_key('servo-stop')).onPressed != null;
Future<void> _mount(WidgetTester tester, _StopController c) async {
  await tester.pumpWidget(
    MaterialApp(
      home: AcServoPage(controller: c, permissions: _GrantedPermissions()),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final state in [0, 2, 4, 5, 10]) {
    testWidgets('inactive state $state disables STOP in both screens', (
      tester,
    ) async {
      final c = _StopController(state);
      await _mount(tester, c);
      expect(_stopEnabled(tester), isFalse);
      await tester.tap(_key('servo-stop'), warnIfMissed: false);
      await tester.pumpAndSettle();
      await tester.tap(find.text('설정화면'));
      await tester.pumpAndSettle();
      expect(_stopEnabled(tester), isFalse);
      expect(c.commands, isEmpty);
      expect(c.status!.state, state);
      await tester.pumpWidget(const SizedBox.shrink());
      c.dispose();
    });
  }
  testWidgets(
    'running STOP disables duplicate taps and stays disabled after completion',
    (tester) async {
      final c = _StopController(7)..completion = Completer<void>();
      await _mount(tester, c);
      expect(_stopEnabled(tester), isTrue);
      await tester.tap(_key('servo-stop'));
      await tester.pump();
      expect(c.commands, ['stop']);
      expect(_stopEnabled(tester), isFalse);
      c.completion!.complete();
      await tester.pumpAndSettle();
      expect(_stopEnabled(tester), isFalse);
      expect(c.commands, ['stop']);
      await tester.pumpWidget(const SizedBox.shrink());
      c.dispose();
    },
  );
}
