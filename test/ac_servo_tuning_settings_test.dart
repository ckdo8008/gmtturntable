import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:GMTTurnTableBLE/ac_servo_controller.dart';
import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';
import 'package:GMTTurnTableBLE/ac_servo_tuning_settings.dart';

ServoStatus _status(int state) => ServoStatus(
  boot: BigInt.one,
  token: BigInt.one,
  state: state,
  owner: 1,
  evidence: 0x17,
  session: BigInt.one,
  snapshotSeq: 1,
  feedbackUs: BigInt.from(1000000),
  ageUs: 1000,
  targetRaw: 0,
  velocityRaw: 0,
  positionRaw: 0,
  unwrappedCounts: 0,
  ratioN: 10,
  ratioD: 1,
  controlword: 0,
  statusword: 0,
  driveError: 0,
  wkcWire: 3,
);

ServoParameterValue _value(int index, int raw) {
  final (unit, min, max) = switch (index) {
    0x2002 => (6, 0, 34),
    0x2004 => (7, 0, 20000),
    0x2101 => (2, 1, 32767),
    0x2102 => (3, 0, 10000),
    0x2103 => (4, 0, 10000),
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

class _TuningController extends AcServoController {
  _TuningController({int mode = 0x11, int state = 4, bool inertia = true}) {
    connected = true;
    deviceId = 'test-device';
    info = ServoInfo(
      major: 2,
      minor: 2,
      maxMessage: 220,
      boot: BigInt.one,
      features: inertia ? 0x7f : 0x3f,
      motorLimitMrpm: 450000,
    );
    status = _status(state);
    statusReceivedAt = DateTime.now();
    raw[0x2002] = mode;
  }

  final raw = <int, int>{
    0x2002: 0x11,
    0x2004: 73,
    0x2101: 1150,
    0x2102: 70,
    0x2103: 14,
    0x2104: 20,
    0x6083: 1398101333,
    0x6084: 1398101333,
  };
  int allReads = 0;
  // This fake has no periodic STATUS poll. Test freshness explicitly instead
  // of letting parallel widget rendering consume the production two seconds.
  bool statusIsFresh = true;
  @override
  bool get statusFresh => connected && statusIsFresh;
  bool failRead = false;
  Object? writeError, parameterReadError;
  bool silentWrite = false;
  int? mismatchedReadback;
  Completer<void>? heldWrite;
  final reads = <int>[];
  final writes = <(int, int)>[];
  final modes = <bool>[];
  final motion = <String>[];

  void tick({int? state}) {
    if (state != null) status = _status(state);
    statusReceivedAt = DateTime.now();
    notifyListeners();
  }

  void seedValues() {
    for (final entry in raw.entries) {
      if (entry.key == 0x2004 && info?.supportsInertia != true) continue;
      parameters[entry.key] = _value(entry.key, entry.value);
    }
  }

  @override
  Future<void> readAllParameters() async {
    ++allReads;
    if (failRead) throw StateError('READ failed');
    for (final definition in ServoParameterDefinition.all) {
      if (definition.requiresInertia && info?.supportsInertia != true) continue;
      await readParameter(definition.index);
    }
  }

  @override
  Future<ServoParameterValue> readParameter(int index) async {
    reads.add(index);
    if (parameterReadError != null) throw parameterReadError!;
    final value = _value(index, raw[index]!);
    parameters[index] = value;
    notifyListeners();
    return value;
  }

  @override
  Future<void> writeParameter(int index, int value) async {
    writes.add((index, value));
    await heldWrite?.future;
    if (writeError != null) throw writeError!;
    if (silentWrite) return;
    raw[index] = mismatchedReadback ?? value;
    await readParameter(index);
  }

  @override
  Future<void> setAutomaticMode(bool automatic) async {
    modes.add(automatic);
    raw[0x2002] = (raw[0x2002]! & ~0xf) | (automatic ? 1 : 0);
    parameters[0x2002] = _value(0x2002, raw[0x2002]!);
    notifyListeners();
  }

  @override
  Future<void> initialize() async => motion.add('initialize');
  @override
  Future<void> startRpm(double rpm) async => motion.add('START');
  @override
  Future<void> stop() async => motion.add('STOP');
}

Finder _key(String name) => find.byKey(ValueKey(name));
Finder _field(int index) =>
    _key('servo-param-${index.toRadixString(16)}-value');
Finder _apply(int index) =>
    _key('servo-param-${index.toRadixString(16)}-apply');

Future<void> _mount(
  WidgetTester tester,
  _TuningController controller, {
  bool active = true,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: AcServoTuningSettings(controller: controller, active: active),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _finish(WidgetTester tester, _TuningController controller) async {
  await tester.pumpWidget(const SizedBox());
  controller.dispose();
}

void main() {
  testWidgets(
    'filter code apply confirms exact request and device readback in its own row',
    (tester) async {
      final c = _TuningController(mode: 0x10);
      await _mount(tester, c);
      await tester.ensureVisible(_field(0x2103));
      await tester.enterText(_field(0x2103), '15');
      await tester.pump();
      expect(find.text('입력 코드 15 → 800 Hz · 미적용'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('servo-param-2103-draft-status')),
        findsOneWidget,
      );
      await _tap(tester, _apply(0x2103));
      expect(c.writes, [(0x2103, 15)]);
      expect(
        tester.widget<Text>(_key('servo-param-2103-status')).data,
        '적용 확인: 요청 코드 15 → 장치 코드 15',
      );
      expect(
        tester.widget<Text>(_key('servo-param-2103-current')).data,
        contains('15'),
      );
      expect(find.text('현재 코드 15 → 800 Hz (매뉴얼 기준)'), findsOneWidget);
      expect(_key('servo-param-2103-draft-status'), findsNothing);
      await _finish(tester, c);
    },
  );

  for (final failure in ['reject', 'mismatch', 'silent']) {
    testWidgets(
      'filter $failure keeps its draft and reports no false row verification',
      (tester) async {
        final c = _TuningController(mode: 0x10);
        await _mount(tester, c);
        if (failure == 'reject') c.writeError = StateError('VERIFY failed');
        if (failure == 'mismatch') c.mismatchedReadback = 14;
        if (failure == 'silent') c.silentWrite = true;
        await tester.ensureVisible(_field(0x2103));
        await tester.enterText(_field(0x2103), '15');
        await _tap(tester, _apply(0x2103));
        expect(tester.widget<TextField>(_field(0x2103)).controller!.text, '15');
        expect(
          tester.widget<Text>(_key('servo-param-2103-error')).data,
          contains('적용 미확인'),
        );
        if (failure == 'mismatch') {
          expect(
            tester.widget<Text>(_key('servo-param-2103-error')).data,
            contains('요청 코드 15 → 장치 코드 14'),
          );
        }
        if (failure == 'reject') {
          expect(
            tester.widget<Text>(_key('servo-param-2103-error')).data,
            contains('VERIFY failed'),
          );
        }
        expect(find.textContaining('적용 확인: 요청 코드 15'), findsNothing);
        expect(_key('servo-param-2103-draft-status'), findsOneWidget);
        await _finish(tester, c);
      },
    );
  }

  testWidgets(
    'explicit row READ preserves an unapplied draft and distinguishes later device changes',
    (tester) async {
      final c = _TuningController(mode: 0x10);
      await _mount(tester, c);
      await tester.ensureVisible(_field(0x2103));
      await tester.enterText(_field(0x2103), '15');
      c.parameterReadError = StateError('READ unavailable');
      await _tap(tester, _key('servo-param-2103-read'));
      expect(
        tester.widget<Text>(_key('servo-param-2103-error')).data,
        contains('조회 미확인: Bad state: READ unavailable'),
      );
      expect(tester.widget<TextField>(_field(0x2103)).controller!.text, '15');
      c.parameterReadError = null;
      c.raw[0x2103] = 16;
      await _tap(tester, _key('servo-param-2103-read'));
      expect(tester.widget<TextField>(_field(0x2103)).controller!.text, '15');
      expect(
        tester.widget<Text>(_key('servo-param-2103-current')).data,
        contains('16'),
      );
      expect(
        tester.widget<Text>(_key('servo-param-2103-status')).data,
        '조회 확인: 장치 코드 16 · 입력값은 미적용',
      );
      expect(c.writes, isEmpty);
      await _tap(tester, _apply(0x2103));
      expect(
        tester.widget<Text>(_key('servo-param-2103-status')).data,
        contains('적용 확인: 요청 코드 15'),
      );
      c.raw[0x2103] = 17;
      await c.readParameter(0x2103);
      await tester.pump();
      expect(
        tester.widget<Text>(_key('servo-param-2103-status')).data,
        '장치값 변경: 적용 확인값 코드 15 → 조회 코드 17',
      );
      expect(find.textContaining('적용 확인: 요청 코드 15'), findsNothing);
      await _finish(tester, c);
    },
  );

  testWidgets(
    'pending filter apply blocks repeated callbacks and exposes row progress',
    (tester) async {
      final c = _TuningController(mode: 0x10);
      await _mount(tester, c);
      await tester.ensureVisible(_field(0x2103));
      await tester.enterText(_field(0x2103), '15');
      c.heldWrite = Completer<void>();
      final apply = tester.widget<ElevatedButton>(_apply(0x2103)).onPressed!;
      apply();
      apply();
      await tester.pump();
      expect(c.writes, [(0x2103, 15)]);
      expect(
        tester.widget<Text>(_key('servo-param-2103-status')).data,
        '적용 중 · 장치 재조회 대기',
      );
      expect(tester.widget<ElevatedButton>(_apply(0x2103)).onPressed, isNull);
      c.heldWrite!.complete();
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(_key('servo-param-2103-status')).data,
        contains('적용 확인:'),
      );
      await _finish(tester, c);
    },
  );

  testWidgets(
    'a state guard reports unsent input without claiming a hardware failure',
    (tester) async {
      final c = _TuningController(mode: 0x10);
      await _mount(tester, c);
      await tester.ensureVisible(_field(0x2103));
      await tester.enterText(_field(0x2103), '15');
      final apply = tester.widget<ElevatedButton>(_apply(0x2103)).onPressed!;
      c.tick(state: 7);
      apply();
      await tester.pumpAndSettle();
      expect(c.writes, isEmpty);
      expect(
        tester.widget<Text>(_key('servo-param-2103-error')).data,
        allOf(contains('미적용:'), contains('운전 중')),
      );
      expect(find.textContaining('적용 미확인:'), findsNothing);
      expect(tester.widget<TextField>(_field(0x2103)).controller!.text, '15');
      await _finish(tester, c);
    },
  );

  testWidgets(
    'automatic mode reads once and leaves drive-managed fields read-only',
    (tester) async {
      final c = _TuningController();
      await _mount(tester, c);
      expect(c.allReads, 1);
      expect(
        tester.widget<TextField>(_field(0x2101)).controller!.text,
        '115.0',
      );
      expect(tester.widget<TextField>(_field(0x2101)).enabled, isFalse);
      expect(tester.widget<ElevatedButton>(_apply(0x2101)).onPressed, isNull);
      expect(tester.widget<TextField>(_field(0x2004)).enabled, isTrue);
      for (var i = 0; i < 4; i++) {
        c.tick();
        await tester.pump();
      }
      expect(c.allReads, 1);
      expect(c.writes, isEmpty);
      expect(c.motion, isEmpty);
      await _finish(tester, c);
    },
  );

  testWidgets(
    'mode switching preserves load type and rereads without gain writes',
    (tester) async {
      final c = _TuningController(mode: 0x21);
      await _mount(tester, c);
      await _tap(tester, find.text('수동').first);
      expect(c.modes, [false]);
      expect(c.raw[0x2002], 0x20);
      expect(c.allReads, 2);
      expect(tester.widget<TextField>(_field(0x2101)).enabled, isTrue);
      await _tap(tester, find.text('자동').first);
      expect(c.modes, [false, true]);
      expect(c.raw[0x2002], 0x21);
      expect(c.allReads, 3);
      expect(c.writes, isEmpty);
      expect(c.motion, isEmpty);
      await _finish(tester, c);
    },
  );

  testWidgets(
    'inertia percent applies directly in automatic mode and unsupported devices stay blocked',
    (tester) async {
      final c = _TuningController();
      await _mount(tester, c);
      await tester.ensureVisible(_field(0x2004));
      await tester.enterText(_field(0x2004), '120');
      await _tap(tester, _apply(0x2004));
      expect(c.writes, [(0x2004, 120)]);
      await _finish(tester, c);
      final unsupported = _TuningController(inertia: false);
      await _mount(tester, unsupported);
      expect(find.text('장치 미지원'), findsOneWidget);
      expect(tester.widget<ElevatedButton>(_apply(0x2004)).onPressed, isNull);
      expect(unsupported.reads, isNot(contains(0x2004)));
      expect(unsupported.writes, isEmpty);
      await _finish(tester, unsupported);
    },
  );

  testWidgets(
    'manual gain input survives STATUS ticks and reset restores current readback',
    (tester) async {
      final c = _TuningController(mode: 0x10);
      await _mount(tester, c);
      await tester.ensureVisible(_field(0x2101));
      await tester.enterText(_field(0x2101), '117.0');
      c.parameters[0x2101] = _value(0x2101, 1200);
      c.tick();
      await tester.pump();
      expect(
        tester.widget<TextField>(_field(0x2101)).controller!.text,
        '117.0',
      );
      await _tap(tester, _key('servo-param-2101-reset'));
      expect(
        tester.widget<TextField>(_field(0x2101)).controller!.text,
        '120.0',
      );
      await tester.enterText(_field(0x2101), '115');
      await _tap(tester, _apply(0x2101));
      expect(c.writes, [(0x2101, 1150)]);
      expect(
        tester.widget<TextField>(_field(0x2101)).controller!.text,
        '115.0',
      );
      await _finish(tester, c);
    },
  );

  testWidgets(
    'integral physical time and disabled switch send distinct raw values',
    (tester) async {
      final c = _TuningController(mode: 0x10);
      await _mount(tester, c);
      await tester.ensureVisible(_field(0x2102));
      await tester.enterText(_field(0x2102), '7.0');
      await _tap(tester, _apply(0x2102));
      expect(c.writes, [(0x2102, 70)]);
      await _tap(tester, _key('servo-integral-disabled'));
      expect(tester.widget<TextField>(_field(0x2102)).enabled, isFalse);
      await _tap(tester, _apply(0x2102));
      expect(c.writes.last, (0x2102, 10000));
      expect(
        tester.widget<CheckboxListTile>(_key('servo-integral-disabled')).value,
        isTrue,
      );
      await _finish(tester, c);
    },
  );

  testWidgets(
    'running values are read-only and safe return and reconnect each refresh once',
    (tester) async {
      final c = _TuningController(mode: 0x10, state: 7)..seedValues();
      await _mount(tester, c);
      expect(c.allReads, 0);
      expect(tester.widget<ElevatedButton>(_apply(0x2101)).onPressed, isNull);
      expect(tester.widget<ElevatedButton>(_apply(0x2004)).onPressed, isNull);
      c.statusIsFresh = false;
      c.tick(state: 4);
      await tester.pumpAndSettle();
      expect(c.allReads, 0);
      expect(tester.widget<ElevatedButton>(_apply(0x2101)).onPressed, isNull);
      c.statusIsFresh = true;
      c.tick();
      await tester.pumpAndSettle();
      expect(c.allReads, 1);
      c.tick();
      await tester.pumpAndSettle();
      expect(c.allReads, 1);
      c.connected = false;
      c.parameters.clear();
      c.tick();
      await tester.pump();
      c.connected = true;
      c.tick(state: 4);
      await tester.pumpAndSettle();
      expect(c.allReads, 2);
      expect(c.writes, isEmpty);
      expect(c.motion, isEmpty);
      await _finish(tester, c);
    },
  );

  testWidgets(
    'failed automatic READ waits for retry and UNINIT does not initialize itself',
    (tester) async {
      final c = _TuningController()..failRead = true;
      await _mount(tester, c);
      expect(c.allReads, 1);
      c.tick();
      await tester.pumpAndSettle();
      expect(c.allReads, 1);
      c.failRead = false;
      await _tap(tester, _key('servo-tuning-read'));
      expect(c.allReads, 2);
      await _finish(tester, c);
      final initial = _TuningController(state: 0);
      await _mount(tester, initial);
      expect(initial.allReads, 0);
      expect(initial.motion, isEmpty);
      await _finish(tester, initial);
    },
  );

  testWidgets('inactive settings defer READ and cards fit a narrow phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = _TuningController(mode: 0x10);
    await _mount(tester, c, active: false);
    expect(c.allReads, 0);
    await _mount(tester, c);
    expect(c.allReads, 1);
    await tester.ensureVisible(_field(0x6084));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await _finish(tester, c);
  });
}
