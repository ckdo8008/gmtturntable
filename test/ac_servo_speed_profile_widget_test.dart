import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:GMTTurnTableBLE/ac_servo_controller.dart';
import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';
import 'package:GMTTurnTableBLE/ac_servo_speed_profiles.dart';
import 'package:GMTTurnTableBLE/ac_servo_tuning_settings.dart';

ServoStatus _status(int state, BigInt boot) => ServoStatus(
  boot: boot,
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

ServoParameterValue _value(int index, int raw) {
  final (unit, min, max) = switch (index) {
    0x2002 => (6, 0, 34),
    0x2004 => (7, 0, 20000),
    0x2101 => (2, 1, 32767),
    0x2102 => (3, 0, 10000),
    0x2103 => (4, 0, 31),
    0x2104 => (5, 0, 2500),
    _ => (1, 1, 2147483647),
  };
  return ServoParameterValue(
    definition: ServoParameterDefinition.byIndex(index),
    value: raw,
    min: min,
    max: max,
    unit: unit,
    valid: true,
  );
}

class _Controller extends AcServoController {
  _Controller({int state = 2, String device = 'device-a', bool seeded = true}) {
    connected = true;
    token = BigInt.one;
    setDevice(device, state: state, seeded: seeded);
  }
  final raw = <int, int>{
    0x2002: 0,
    0x2004: 65,
    0x2101: 350,
    0x2102: 160,
    0x2103: 15,
    0x2104: 84,
    0x6083: 1398101333,
    0x6084: 1398101333,
  };
  final writes = <(int, int)>[];
  final modes = <bool>[];
  int reads = 0, captures = 0;
  Completer<void>? holdCapture;
  @override
  bool get statusFresh => connected;

  void setDevice(
    String device, {
    int state = 2,
    bool seeded = true,
    int boot = 1,
  }) {
    deviceId = device;
    info = ServoInfo(
      major: 2,
      minor: 3,
      maxMessage: 220,
      boot: BigInt.from(boot),
      features: 0x7fff,
      motorLimitMrpm: 450000,
    );
    status = _status(state, info!.boot);
    statusReceivedAt = DateTime.now();
    parameters.clear();
    if (seeded) seed();
    notifyListeners();
  }

  void seed() {
    for (final e in raw.entries) {
      parameters[e.key] = _value(e.key, e.value);
    }
  }

  void tick() {
    statusReceivedAt = DateTime.now();
    notifyListeners();
  }

  Future<void> capture() async {
    captures++;
    await holdCapture?.future;
    status = _status(2, info!.boot);
    await readAllParameters();
    tick();
  }

  @override
  Future<void> readAllParameters() async {
    reads++;
    seed();
    tick();
  }

  @override
  Future<ServoParameterValue> readParameter(int index) async {
    reads++;
    final value = _value(index, raw[index]!);
    parameters[index] = value;
    tick();
    return value;
  }

  @override
  Future<void> writeParameter(int index, int value) async {
    writes.add((index, value));
    raw[index] = value;
    parameters[index] = _value(index, value);
    tick();
  }

  @override
  Future<void> setAutomaticMode(bool automatic) async {
    modes.add(automatic);
    raw[0x2002] = automatic ? 1 : 0;
    seed();
    tick();
  }
}

class _Store implements ServoSpeedProfilesStore {
  final data = <String, Map<ServoSpeedPreset, ServoSpeedProfile>>{};
  final saves = <(String, ServoSpeedProfile)>[];
  final removals = <(String, ServoSpeedPreset)>[];
  final loadDevices = <String>[];
  final delayed =
      <String, Completer<Map<ServoSpeedPreset, ServoSpeedProfile>>>{};
  @override
  Future<Map<ServoSpeedPreset, ServoSpeedProfile>> load(String deviceId) async {
    loadDevices.add(deviceId);
    if (delayed.containsKey(deviceId)) return delayed[deviceId]!.future;
    return Map.unmodifiable(data[deviceId] ?? {});
  }

  @override
  Future<void> save(String deviceId, ServoSpeedProfile profile) async {
    saves.add((deviceId, profile));
    (data[deviceId] ??= {})[profile.preset] = profile;
  }

  @override
  Future<void> remove(String deviceId, ServoSpeedPreset preset) async {
    removals.add((deviceId, preset));
    data[deviceId]?.remove(preset);
  }
}

ServoSpeedProfile _profile(ServoSpeedPreset preset, {int gain = 350}) =>
    ServoSpeedProfile.fromParameters(
      preset: preset,
      parameters: {
        0x2101: _value(0x2101, gain),
        0x2102: _value(0x2102, 160),
        0x2103: _value(0x2103, 15),
        0x2104: _value(0x2104, 84),
      },
    );

Finder _key(String key) => find.byKey(ValueKey(key));
Finder _input(int index) =>
    _key('servo-profile-${index.toRadixString(16)}-value');
String _text(WidgetTester tester, int index) =>
    tester.widget<TextField>(_input(index)).controller!.text;
Future<void> _tap(WidgetTester tester, Finder finder) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _select(WidgetTester tester, ServoSpeedPreset preset) async {
  final segmented = tester.widget<SegmentedButton<ServoSpeedPreset>>(
    _key('servo-speed-profile-selector'),
  );
  segmented.onSelectionChanged!({preset});
  await tester.pumpAndSettle();
}

Future<void> _mount(
  WidgetTester tester,
  _Controller c,
  _Store store, {
  bool callback = true,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: AcServoTuningSettings(
            controller: c,
            active: true,
            speedProfilesStore: store,
            onReadCurrent: callback ? c.capture : null,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _finish(WidgetTester tester, _Controller c) async {
  await tester.pumpWidget(const SizedBox());
  c.dispose();
}

void main() {
  testWidgets(
    'profile mount and selector load saved values without BLE or default seeding',
    (tester) async {
      final c = _Controller();
      final s = _Store();
      s.data[c.deviceId] = {
        ServoSpeedPreset.rpm33: _profile(ServoSpeedPreset.rpm33),
        ServoSpeedPreset.rpm45: _profile(ServoSpeedPreset.rpm45, gain: 550),
      };
      await _mount(tester, c, s);
      expect(_text(tester, 0x2101), '35.0');
      await _select(tester, ServoSpeedPreset.rpm45);
      expect(_text(tester, 0x2101), '55.0');
      expect(c.reads, 0);
      expect(c.captures, 0);
      expect(c.writes, isEmpty);
      expect(c.modes, isEmpty);
      expect(s.saves, isEmpty);
      expect(find.text('수동 게인 / 필터'), findsNothing);
      await _finish(tester, c);
    },
  );

  testWidgets(
    'UNINIT explicit import uses automatic read callback and saves selected speed in app only',
    (tester) async {
      final c = _Controller(state: 0, seeded: false);
      final s = _Store();
      await _mount(tester, c, s);
      expect(c.captures, 0);
      expect(_text(tester, 0x2101), '');
      expect(
        tester.widget<OutlinedButton>(_key('servo-profile-import')).onPressed,
        isNotNull,
      );
      await _tap(tester, _key('servo-profile-import'));
      expect(c.captures, 1);
      expect(c.reads, 1);
      expect(_text(tester, 0x2101), '35.0');
      expect(s.saves, isEmpty);
      await _tap(tester, _key('servo-profile-save'));
      expect(s.saves.single.$1, 'device-a');
      expect(s.saves.single.$2.preset, ServoSpeedPreset.rpm33);
      expect(s.saves.single.$2.values[0x2101]!.raw, 350);
      expect(s.data['device-a']!.containsKey(ServoSpeedPreset.rpm45), isFalse);
      await _select(tester, ServoSpeedPreset.rpm45);
      expect(_text(tester, 0x2101), '');
      expect(c.writes, isEmpty);
      expect(c.modes, isEmpty);
      await _finish(tester, c);
    },
  );

  testWidgets(
    'speed drafts survive selector STATUS and same-device reconnect without changing current values',
    (tester) async {
      final c = _Controller();
      final s = _Store();
      s.data[c.deviceId] = {
        for (final p in ServoSpeedPreset.values) p: _profile(p),
      };
      await _mount(tester, c, s);
      await tester.enterText(_input(0x2101), '36.5');
      await _tap(tester, _key('servo-profile-integral-disabled'));
      await _select(tester, ServoSpeedPreset.rpm45);
      await tester.enterText(_input(0x2101), '52.3');
      await _select(tester, ServoSpeedPreset.rpm33);
      c.raw[0x2101] = 400;
      c.seed();
      c.tick();
      await tester.pumpAndSettle();
      expect(_text(tester, 0x2101), '36.5');
      expect(
        tester
            .widget<CheckboxListTile>(_key('servo-profile-integral-disabled'))
            .value,
        isTrue,
      );
      c.connected = false;
      c.tick();
      await tester.pumpAndSettle();
      c.connected = true;
      c.setDevice('device-a', boot: 2);
      await tester.pumpAndSettle();
      expect(_text(tester, 0x2101), '36.5');
      await _tap(tester, _key('servo-profile-save'));
      expect(s.saves.single.$2.values[0x2101]!.raw, 365);
      expect(s.saves.single.$2.values[0x2102]!.raw, 10000);
      await _select(tester, ServoSpeedPreset.rpm45);
      expect(_text(tester, 0x2101), '52.3');
      expect(c.raw[0x2101], 400);
      expect(c.writes, isEmpty);
      expect(c.reads, 0);
      await _finish(tester, c);
    },
  );

  testWidgets(
    'profile save validates device units ranges and exact decimal precision without writes',
    (tester) async {
      final c = _Controller();
      final s = _Store();
      s.data[c.deviceId] = {
        ServoSpeedPreset.rpm33: _profile(ServoSpeedPreset.rpm33),
      };
      await _mount(tester, c, s);
      expect(find.text('입력 코드 15 → 800 Hz (매뉴얼 기준)'), findsOneWidget);
      await tester.enterText(_input(0x2101), '35.55');
      await _tap(tester, _key('servo-profile-save'));
      expect(s.saves, isEmpty);
      expect(find.byKey(const ValueKey('servo-profile-error')), findsOneWidget);
      await tester.enterText(_input(0x2101), '37.50');
      await tester.enterText(_input(0x2103), '32');
      await _tap(tester, _key('servo-profile-save'));
      expect(s.saves, isEmpty);
      await tester.enterText(_input(0x2103), '14');
      await tester.pump();
      expect(find.text('입력 코드 14 → 850 Hz (매뉴얼 기준)'), findsOneWidget);
      await _tap(tester, _key('servo-profile-save'));
      expect(s.saves.single.$2.values[0x2101]!.raw, 375);
      expect(s.saves.single.$2.values[0x2103]!.raw, 14);
      expect(c.writes, isEmpty);
      expect(c.reads, 0);
      await _finish(tester, c);
    },
  );

  testWidgets(
    'saved profile remains visible but cannot be edited until actual READ metadata exists',
    (tester) async {
      final c = _Controller(seeded: false);
      final s = _Store();
      s.data[c.deviceId] = {
        ServoSpeedPreset.rpm45: _profile(ServoSpeedPreset.rpm45, gain: 600),
      };
      await _mount(tester, c, s);
      await _select(tester, ServoSpeedPreset.rpm45);
      expect(_text(tester, 0x2101), '60.0');
      expect(tester.widget<TextField>(_input(0x2101)).enabled, isFalse);
      expect(
        tester.widget<ElevatedButton>(_key('servo-profile-save')).onPressed,
        isNull,
      );
      expect(c.reads, 0);
      expect(c.writes, isEmpty);
      await _finish(tester, c);
    },
  );

  testWidgets(
    'import result belongs to original selected profile when tab changes during read',
    (tester) async {
      final c = _Controller()..holdCapture = Completer<void>();
      final s = _Store();
      await _mount(tester, c, s);
      await tester.ensureVisible(_key('servo-profile-import'));
      await tester.tap(_key('servo-profile-import'));
      await tester.pump();
      final selector = tester.widget<SegmentedButton<ServoSpeedPreset>>(
        _key('servo-speed-profile-selector'),
      );
      selector.onSelectionChanged!({ServoSpeedPreset.rpm45});
      await tester.pump();
      c.holdCapture!.complete();
      await tester.pumpAndSettle();
      expect(_text(tester, 0x2101), '');
      await _select(tester, ServoSpeedPreset.rpm33);
      expect(_text(tester, 0x2101), '35.0');
      expect(c.captures, 1);
      expect(s.saves, isEmpty);
      expect(c.writes, isEmpty);
      await _finish(tester, c);
    },
  );

  testWidgets(
    'late profile load from another device cannot overwrite active device draft',
    (tester) async {
      final c = _Controller();
      final s = _Store();
      s.delayed['device-a'] =
          Completer<Map<ServoSpeedPreset, ServoSpeedProfile>>();
      s.data['device-b'] = {
        ServoSpeedPreset.rpm33: _profile(ServoSpeedPreset.rpm33, gain: 720),
      };
      await _mount(tester, c, s);
      c.setDevice('device-b');
      await tester.pumpAndSettle();
      expect(_text(tester, 0x2101), '72.0');
      await tester.enterText(_input(0x2101), '73.5');
      s.delayed['device-a']!.complete({
        ServoSpeedPreset.rpm33: _profile(ServoSpeedPreset.rpm33, gain: 100),
      });
      await tester.pumpAndSettle();
      expect(_text(tester, 0x2101), '73.5');
      await _tap(tester, _key('servo-profile-save'));
      expect(s.saves.single.$1, 'device-b');
      expect(c.reads, 0);
      expect(c.writes, isEmpty);
      await _finish(tester, c);
    },
  );

  testWidgets(
    'removing one saved speed profile keeps other speed and actual tuning unchanged',
    (tester) async {
      final c = _Controller();
      final s = _Store();
      s.data[c.deviceId] = {
        for (final p in ServoSpeedPreset.values) p: _profile(p),
      };
      await _mount(tester, c, s);
      await _tap(tester, _key('servo-profile-clear'));
      expect(s.removals, [(c.deviceId, ServoSpeedPreset.rpm33)]);
      expect(s.data[c.deviceId]!.containsKey(ServoSpeedPreset.rpm45), isTrue);
      expect(_text(tester, 0x2101), '');
      expect(c.raw[0x2101], 350);
      expect(c.reads, 0);
      expect(c.writes, isEmpty);
      await _finish(tester, c);
    },
  );

  testWidgets(
    'automatic mode explains skipped manual profile and local save still does not write mode or gains',
    (tester) async {
      final c = _Controller();
      c.raw[0x2002] = 1;
      c.seed();
      final s = _Store();
      s.data[c.deviceId] = {
        ServoSpeedPreset.rpm33: _profile(ServoSpeedPreset.rpm33),
      };
      await _mount(tester, c, s);
      expect(find.textContaining('저장된 수동 튜닝값은 적용하지 않습니다'), findsOneWidget);
      await tester.enterText(_input(0x2101), '42.0');
      await _tap(tester, _key('servo-profile-save'));
      expect(s.saves.single.$2.values[0x2101]!.raw, 420);
      expect(c.writes, isEmpty);
      expect(c.modes, isEmpty);
      expect(c.raw[0x2002], 1);
      await _finish(tester, c);
    },
  );

  testWidgets(
    'profile card fits narrow phone and local editing does not affect common inertia',
    (tester) async {
      tester.view.physicalSize = const Size(320, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = _Controller();
      final s = _Store();
      s.data[c.deviceId] = {
        ServoSpeedPreset.rpm33: _profile(ServoSpeedPreset.rpm33),
      };
      await _mount(tester, c, s);
      await _tap(tester, _key('servo-profile-save'));
      expect(c.raw[0x2004], 65);
      expect(c.writes, isEmpty);
      expect(tester.takeException(), isNull);
      await _finish(tester, c);
    },
  );
}
