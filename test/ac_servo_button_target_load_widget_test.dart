import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:GMTTurnTableBLE/ac_servo_button_speeds.dart';
import 'package:GMTTurnTableBLE/ac_servo_controller.dart';
import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';
import 'package:GMTTurnTableBLE/ac_servo_speed_profiles.dart';
import 'package:GMTTurnTableBLE/ac_servo_tuning.dart';
import 'package:GMTTurnTableBLE/ac_servo_tuning_settings.dart';

ServoStatus _status(int state) => ServoStatus(
  boot: BigInt.one,
  token: BigInt.one,
  state: state,
  owner: 1,
  evidence: state == 0 ? 0 : 7,
  session: BigInt.zero,
  snapshotSeq: 1,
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

class _Controller extends AcServoController {
  _Controller({int state = 0, int? mode}) {
    connected = true;
    deviceId = 'device-a';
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
    if (mode != null) setMode(mode);
  }
  final deviceCalls = <String>[];
  final loadTypes = <ServoLoadType>[];
  @override
  bool get statusFresh => connected;
  void setMode(int mode) {
    parameters[0x2002] = ServoParameterValue(
      definition: ServoParameterDefinition.byIndex(0x2002),
      value: mode,
      min: 0,
      max: 34,
      unit: 6,
      valid: true,
    );
  }

  void changeDevice(String id) {
    deviceId = id;
    notifyListeners();
  }

  @override
  Future<void> readAllParameters() async {
    deviceCalls.add('read');
    notifyListeners();
  }

  @override
  Future<void> setLoadType(ServoLoadType type) async {
    deviceCalls.add('load:${type.name}');
    loadTypes.add(type);
    setMode(servoWithLoadType(parameters[0x2002]!.value, type));
    notifyListeners();
  }
}

class _Targets implements ServoButtonSpeedsStore {
  final values = <String, Map<ServoSpeedPreset, int>>{};
  final saves = <(String, ServoSpeedPreset, int)>[];
  final removals = <(String, ServoSpeedPreset)>[];
  final delayed = <String, Completer<Map<ServoSpeedPreset, int>>>{};
  bool failLoad = false;
  @override
  Future<Map<ServoSpeedPreset, int>> load(String deviceId) async {
    if (failLoad) throw const FormatException('손상된 저장값');
    if (delayed[deviceId] case final pending?) return pending.future;
    return Map.unmodifiable(values[deviceId] ?? {});
  }

  @override
  Future<void> save(
    String deviceId,
    ServoSpeedPreset preset,
    int microRpm,
  ) async {
    saves.add((deviceId, preset, microRpm));
    (values[deviceId] ??= {})[preset] = microRpm;
  }

  @override
  Future<void> remove(String deviceId, ServoSpeedPreset preset) async {
    removals.add((deviceId, preset));
    values[deviceId]?.remove(preset);
  }
}

class _Gains implements ServoSpeedProfilesStore {
  int saves = 0, removes = 0;
  @override
  Future<Map<ServoSpeedPreset, ServoSpeedProfile>> load(
    String deviceId,
  ) async => const {};
  @override
  Future<void> save(String deviceId, ServoSpeedProfile profile) async =>
      saves++;
  @override
  Future<void> remove(String deviceId, ServoSpeedPreset preset) async =>
      removes++;
}

Finder _key(String s) => find.byKey(ValueKey(s));
Future<void> _mount(
  WidgetTester tester,
  _Controller c,
  _Targets targets, {
  _Gains? gains,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: AcServoTuningSettings(
            controller: c,
            active: true,
            autoRead: false,
            buttonSpeedsStore: targets,
            speedProfilesStore: gains,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  await tester.ensureVisible(_key(key));
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String text) async {
  await tester.ensureVisible(_key('servo-button-target-value'));
  await tester.enterText(_key('servo-button-target-value'), text);
  await tester.pump();
}

Future<void> _select(WidgetTester tester, ServoSpeedPreset preset) async {
  tester
      .widget<SegmentedButton<ServoSpeedPreset>>(
        _key('servo-speed-profile-selector'),
      )
      .onSelectionChanged!({preset});
  await tester.pumpAndSettle();
}

String _input(WidgetTester tester) => tester
    .widget<TextField>(_key('servo-button-target-value'))
    .controller!
    .text;
Future<void> _finish(WidgetTester tester, _Controller c) async {
  await tester.pumpWidget(const SizedBox());
  c.dispose();
}

void main() {
  testWidgets(
    'each button target saves exact RPM without gain store, parameter reads or initialization',
    (tester) async {
      final c = _Controller(), targets = _Targets();
      await _mount(tester, c, targets);
      expect(find.text('저장 목표: 기본 33⅓ RPM'), findsOneWidget);
      expect(c.parameters, isEmpty);
      expect(c.deviceCalls, isEmpty);
      expect(
        tester.widget<TextField>(_key('servo-button-target-value')).enabled,
        isTrue,
      );
      await _enter(tester, '33.412345');
      await _tap(tester, 'servo-button-target-save');
      await _select(tester, ServoSpeedPreset.rpm45);
      await _enter(tester, '45.2');
      await _tap(tester, 'servo-button-target-save');
      expect(targets.saves, [
        ('device-a', ServoSpeedPreset.rpm33, 33412345),
        ('device-a', ServoSpeedPreset.rpm45, 45200000),
      ]);
      expect(c.deviceCalls, isEmpty);
      await _select(tester, ServoSpeedPreset.rpm33);
      expect(_input(tester), '33.412345');
      expect(tester.takeException(), isNull);
      await _finish(tester, c);
    },
  );

  testWidgets(
    'target save works in automatic running mode without changing or saving gains',
    (tester) async {
      final c = _Controller(state: 7, mode: 0x22),
          targets = _Targets(),
          gains = _Gains();
      await _mount(tester, c, targets, gains: gains);
      await _enter(tester, '33.4');
      await _tap(tester, 'servo-button-target-save');
      expect(targets.values['device-a']![ServoSpeedPreset.rpm33], 33400000);
      expect(gains.saves, 0);
      expect(gains.removes, 0);
      expect(c.parameters[0x2002]!.value, 0x22);
      expect(c.deviceCalls, isEmpty);
      await _finish(tester, c);
    },
  );

  testWidgets('reset restores native default only for selected button', (
    tester,
  ) async {
    final c = _Controller(), targets = _Targets();
    targets.values[c.deviceId] = {
      ServoSpeedPreset.rpm33: 33400000,
      ServoSpeedPreset.rpm45: 45200000,
    };
    await _mount(tester, c, targets);
    await _tap(tester, 'servo-button-target-reset');
    expect(targets.values[c.deviceId], {ServoSpeedPreset.rpm45: 45200000});
    expect(_input(tester), '');
    expect(find.text('저장 목표: 기본 33⅓ RPM'), findsOneWidget);
    await _select(tester, ServoSpeedPreset.rpm45);
    expect(_input(tester), '45.2');
    expect(c.deviceCalls, isEmpty);
    await _finish(tester, c);
  });

  testWidgets('invalid target does not save or send device commands', (
    tester,
  ) async {
    final c = _Controller(), targets = _Targets();
    await _mount(tester, c, targets);
    await _enter(tester, '33.1234567');
    await _tap(tester, 'servo-button-target-save');
    expect(targets.saves, isEmpty);
    expect(_key('servo-button-target-error'), findsOneWidget);
    expect(c.deviceCalls, isEmpty);
    await _finish(tester, c);
  });

  testWidgets(
    'drafts stay separate through selector, status and reconnect updates',
    (tester) async {
      final c = _Controller(), targets = _Targets();
      await _mount(tester, c, targets);
      await _enter(tester, '33.6');
      await _select(tester, ServoSpeedPreset.rpm45);
      await _enter(tester, '45.6');
      c.notifyListeners();
      await tester.pump();
      c.connected = false;
      c.notifyListeners();
      await tester.pump();
      c.connected = true;
      c.notifyListeners();
      await tester.pump();
      expect(_input(tester), '45.6');
      await _select(tester, ServoSpeedPreset.rpm33);
      expect(_input(tester), '33.6');
      expect(targets.saves, isEmpty);
      expect(c.deviceCalls, isEmpty);
      await _finish(tester, c);
    },
  );

  testWidgets(
    'late previous device target load cannot replace current device target',
    (tester) async {
      final c = _Controller(), targets = _Targets();
      final old = Completer<Map<ServoSpeedPreset, int>>();
      targets.delayed['device-a'] = old;
      targets.values['device-b'] = {ServoSpeedPreset.rpm33: 33900000};
      await _mount(tester, c, targets);
      c.changeDevice('device-b');
      await tester.pumpAndSettle();
      expect(_input(tester), '33.9');
      old.complete({ServoSpeedPreset.rpm33: 33100000});
      await tester.pumpAndSettle();
      expect(_input(tester), '33.9');
      await _enter(tester, '34');
      await _tap(tester, 'servo-button-target-save');
      expect(targets.saves.single, (
        'device-b',
        ServoSpeedPreset.rpm33,
        34000000,
      ));
      await _finish(tester, c);
    },
  );

  testWidgets(
    'corrupt target store is not shown as native default or allowed to save',
    (tester) async {
      final c = _Controller(), targets = _Targets()..failLoad = true;
      await _mount(tester, c, targets);
      expect(_key('servo-button-target-load-error'), findsOneWidget);
      expect(find.text('저장 목표: 기본 33⅓ RPM'), findsNothing);
      expect(
        tester
            .widget<ElevatedButton>(_key('servo-button-target-save'))
            .onPressed,
        isNull,
      );
      expect(targets.saves, isEmpty);
      expect(c.deviceCalls, isEmpty);
      await _finish(tester, c);
    },
  );

  testWidgets(
    'explicit load type selection preserves positioning automatic mode and refreshes',
    (tester) async {
      final c = _Controller(state: 2, mode: 0x12), targets = _Targets();
      await _mount(tester, c, targets);
      final segment = tester.widget<SegmentedButton<ServoLoadType>>(
        _key('servo-load-type'),
      );
      expect(segment.selected, {ServoLoadType.highInertia});
      expect(c.deviceCalls, isEmpty);
      segment.onSelectionChanged!({ServoLoadType.softBody});
      await tester.pumpAndSettle();
      expect(c.loadTypes, [ServoLoadType.softBody]);
      expect(c.parameters[0x2002]!.value, 0x22);
      expect(c.deviceCalls, ['load:softBody', 'read']);
      await _finish(tester, c);
    },
  );

  for (final mode in [null, 0x12]) {
    testWidgets(
      'load type is disabled when ${mode == null ? 'not read' : 'running'}',
      (tester) async {
        final c = _Controller(state: mode == null ? 2 : 7, mode: mode),
            targets = _Targets();
        await _mount(tester, c, targets);
        expect(
          tester
              .widget<SegmentedButton<ServoLoadType>>(_key('servo-load-type'))
              .onSelectionChanged,
          isNull,
        );
        expect(c.deviceCalls, isEmpty);
        await _finish(tester, c);
      },
    );
  }

  testWidgets('target and load type controls fit a narrow phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = _Controller(state: 2, mode: 0x12), targets = _Targets();
    await _mount(tester, c, targets);
    await tester.ensureVisible(_key('servo-button-target-value'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await _finish(tester, c);
  });
}
