import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:GMTTurnTableBLE/ac_servo_controller.dart';
import 'package:GMTTurnTableBLE/ac_servo_button_speeds.dart';
import 'package:GMTTurnTableBLE/ac_servo_initialization_store.dart';
import 'package:GMTTurnTableBLE/ac_servo_page.dart';
import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';
import 'package:GMTTurnTableBLE/ac_servo_speed_profiles.dart';
import 'package:GMTTurnTableBLE/ble_permissions.dart';

class _GrantedPermissions extends BlePermissions {
  @override
  Future<BlePermissionState> check({bool request = false}) async =>
      const BlePermissionState(BlePermissionStatus.granted);
}

class _MemoryInitializationStore implements ServoInitializationStore {
  final attempts = <String>{};
  @override
  Future<bool> reserveAttempt({
    required String deviceId,
    required BigInt boot,
  }) async => attempts.add('$deviceId|$boot');
  @override
  Future<void> completeAttempt({
    required String deviceId,
    required BigInt boot,
  }) async {
    attempts.remove('$deviceId|$boot');
  }
}

class _EmptySpeedProfilesStore implements ServoSpeedProfilesStore {
  @override
  Future<Map<ServoSpeedPreset, ServoSpeedProfile>> load(
    String deviceId,
  ) async => const {};
  @override
  Future<void> save(String deviceId, ServoSpeedProfile profile) async {}
  @override
  Future<void> remove(String deviceId, ServoSpeedPreset preset) async {}
}

class _EmptyButtonSpeedsStore implements ServoButtonSpeedsStore {
  @override
  Future<Map<ServoSpeedPreset, int>> load(String deviceId) async => const {};
  @override
  Future<void> save(
    String deviceId,
    ServoSpeedPreset preset,
    int microRpm,
  ) async {}
  @override
  Future<void> remove(String deviceId, ServoSpeedPreset preset) async {}
}

AcServoController _controller() => AcServoController(
  pollStatus: false,
  initializationStore: _MemoryInitializationStore(),
);

/// Real controller/product APIs run over this packet-level device boundary.
class _ColdTransport implements ServoTransport {
  final _results = StreamController<List<int>>.broadcast(sync: true);
  final _disconnections = StreamController<void>.broadcast(sync: true);
  final _assembly = ServoReassembler();
  final requests = <ServoMessage>[];
  int state = 0, evidence = 0, owner = 0, mode = 8;
  int generation = 100, target = 0, feedback = 1000000;
  bool legacy = true, initialized = false, closed = false;
  int? holdOpcode, failOpcode;
  ServoMessage? held;

  @override
  String get deviceId => 'cold-play-test';
  @override
  String get deviceName => 'ECAT_TURNTABL';
  @override
  Stream<List<int>> get results => _results.stream;
  @override
  Stream<void> get disconnections => _disconnections.stream;
  @override
  Future<void> open() async {}
  @override
  Future<void> close() async => closed = true;
  @override
  Future<void> subscribeResults() async {}
  @override
  Future<void> prepareStatusReads() async {}

  @override
  Future<List<int>> readInfo() async =>
      (ByteData(20)
            ..setUint8(0, 2)
            ..setUint8(1, 3)
            ..setUint16(2, 220, Endian.little)
            ..setUint64(4, 1, Endian.little)
            ..setUint32(12, 0x7fff, Endian.little)
            ..setUint32(16, 450000, Endian.little))
          .buffer
          .asUint8List();

  Uint8List _prefix() =>
      (ByteData(12)
            ..setUint8(0, state)
            ..setUint8(1, owner)
            ..setUint16(2, evidence, Endian.little)
            ..setUint64(4, state >= 4 && state <= 7 ? 9 : 0, Endian.little))
          .buffer
          .asUint8List();

  @override
  Future<List<int>> readStatus() async {
    feedback += 20000;
    final payload = ByteData(64)
      ..setUint8(0, state)
      ..setUint8(1, owner)
      ..setUint16(2, evidence, Endian.little)
      ..setUint64(4, state >= 4 && state <= 7 ? 9 : 0, Endian.little)
      ..setUint32(12, feedback ~/ 20000, Endian.little)
      ..setUint64(16, state >= 5 && state <= 7 ? feedback : 0, Endian.little)
      ..setUint32(
        24,
        state >= 5 && state <= 7 ? 1000 : 0xffffffff,
        Endian.little,
      )
      ..setInt32(28, target, Endian.little)
      ..setInt32(32, target, Endian.little)
      ..setUint32(48, 10, Endian.little)
      ..setUint32(52, 1, Endian.little)
      ..setUint16(56, state == 6 || state == 7 ? 15 : 0, Endian.little)
      ..setUint16(58, state == 6 || state == 7 ? 0x637 : 0x640, Endian.little)
      ..setUint16(62, state >= 5 && state <= 7 ? 3 : 0, Endian.little);
    return ServoMessage(
      kind: 4,
      opcode: 4,
      requestId: 0,
      boot: BigInt.one,
      token: owner == 1 ? BigInt.one : BigInt.zero,
      payload: payload.buffer.asUint8List(),
    ).encode();
  }

  Uint8List _data(int opcode, {bool converted = false}) {
    final d = ByteData(opcode == 0x51 ? 64 : 24)
      ..setUint8(0, 1)
      ..setUint8(1, switch (opcode) {
        0x51 => 0,
        0x54 => 3,
        0x55 => 4,
        _ => 2,
      })
      ..setUint8(3, switch (opcode) {
        0x51 => 0,
        0x54 =>
          converted
              ? 0x1a
              : legacy
              ? 0x12
              : 0x0a,
        0x55 => 0x2a,
        _ => 2,
      })
      ..setUint8(4, 2)
      ..setUint8(5, 13)
      ..setUint32(8, generation, Endian.little);
    if (opcode == 0x51) {
      d
        ..setUint8(23, initialized ? 0 : 1)
        ..setUint8(24, 1)
        ..setUint8(25, 1)
        ..setUint8(26, 1)
        ..setUint8(30, initialized ? 1 : 0)
        ..setUint8(37, initialized ? 0 : 1);
    } else {
      d
        ..setInt8(12, opcode == 0x53 ? 8 : mode)
        ..setInt8(13, mode)
        ..setInt8(14, mode)
        ..setUint8(15, opcode == 0x53 ? 15 : 7)
        ..setUint8(
          16,
          opcode == 0x54
              ? (converted
                    ? 6
                    : legacy
                    ? 1
                    : 0)
              : 0,
        )
        ..setUint8(17, converted ? 20 : 0);
    }
    return d.buffer.asUint8List();
  }

  void _reply(
    ServoMessage request, {
    int status = 0,
    List<int> extra = const [],
  }) {
    final message = ServoMessage(
      kind: status == 0 ? 2 : 3,
      opcode: request.opcode,
      requestId: request.requestId,
      boot: BigInt.one,
      token: owner == 1 ? BigInt.one : BigInt.zero,
      status: status,
      payload: [..._prefix(), ...extra],
    );
    for (final packet in ServoFragmenter.fragment(
      message.encode(),
      messageId: request.requestId,
    )) {
      _results.add(packet);
    }
  }

  @override
  Future<void> writeCommand(List<int> packet) async {
    final raw = _assembly.add(packet);
    if (raw == null) return;
    final request = ServoMessage.decode(raw);
    requests.add(request);
    if (request.opcode == holdOpcode) {
      held = request;
      return;
    }
    if (request.opcode == failOpcode) {
      state = 10;
      evidence = 0;
      _reply(request, status: 13);
      return;
    }
    var extra = <int>[];
    switch (request.opcode) {
      case 1:
        owner = 1;
        extra = Uint8List(4);
      case 2:
        owner = 0;
      case 0x10:
        initialized = true;
        state = 2;
        evidence = 7;
        generation++;
      case 0x51:
        extra = _data(0x51);
      case 0x52:
        extra = _data(0x52);
      case 0x53:
        mode = 3;
        generation++;
        extra = _data(0x53);
      case 0x54:
        final converted = request.payload.single == 1;
        if (converted) legacy = false;
        generation++;
        extra = _data(0x54, converted: converted);
      case 0x55:
        state = 4;
        evidence = 7;
        generation++;
        extra = _data(0x55);
      case 0x12:
        state = 5;
        evidence = 0x11;
        target = 0;
      case 0x31:
        extra =
            (ByteData(8)
                  ..setUint32(0, 10, Endian.little)
                  ..setUint32(4, 1, Endian.little))
                .buffer
                .asUint8List();
      case 0x40:
        final index = request.payload[0] | request.payload[1] << 8;
        final (value, min, max, unit) = switch (index) {
          0x6083 || 0x6084 => (1398101333, 1, 2147483647, 1),
          0x2002 => (0, 0, 34, 6),
          0x2004 => (65, 0, 20000, 7),
          0x2101 => (350, 1, 32767, 2),
          0x2102 => (160, 1, 10000, 3),
          0x2103 => (15, 0, 10000, 4),
          _ => (84, 0, 2500, 5),
        };
        extra =
            (ByteData(14)
                  ..setInt32(0, value, Endian.little)
                  ..setInt32(4, min, Endian.little)
                  ..setInt32(8, max, Endian.little)
                  ..setUint8(12, unit)
                  ..setUint8(13, 1))
                .buffer
                .asUint8List();
      case 0x22:
        state = 7;
        evidence = 0x10;
        target = -6990507;
        extra = Uint8List(8);
      case 0x20:
        state = 6;
        evidence = 0x10;
      case 0x21:
        target = request.payload.every((byte) => byte == 0) ? 0 : -62914560;
        extra = Uint8List(12);
      case 0x23:
        if (held case final cancelled?) {
          held = null;
          _reply(cancelled, status: 22);
        }
        state = 4;
        evidence = 15;
        target = 0;
        generation++;
      default:
        throw StateError(
          'Unexpected UI transport command 0x${request.opcode.toRadixString(16)}',
        );
    }
    _reply(request, extra: extra);
  }
}

Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _until(
  WidgetTester tester,
  bool Function() condition, {
  String Function()? detail,
}) async {
  for (var i = 0; i < 100 && !condition(); i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  expect(
    condition(),
    isTrue,
    reason: 'bounded UI operation did not settle: ${detail?.call() ?? ""}',
  );
}

Future<void> _mount(WidgetTester tester, AcServoController c) async {
  await tester.pumpWidget(
    MaterialApp(
      home: AcServoPage(
        controller: c,
        permissions: _GrantedPermissions(),
        speedProfilesStore: _EmptySpeedProfilesStore(),
        buttonSpeedsStore: _EmptyButtonSpeedsStore(),
      ),
    ),
  );
  await tester.pump();
  // The fake disables the production 250ms poll. Supply its next STATUS after
  // the first layout, whose wall-clock cost varies in the full parallel suite.
  await c.refreshStatus();
}

bool _enabled(WidgetTester tester, String key) =>
    tester.widget<ElevatedButton>(_key(key)).onPressed != null;

void main() {
  testWidgets(
    'cold STOP tap enables servo and commands zero before STOP then allows normal playback',
    (tester) async {
      final t = _ColdTransport();
      final c = _controller();
      await c.connectTransport(t);
      await _mount(tester, c);
      await tester.tap(_key('servo-stop'));
      await _until(tester, () => !c.busy);
      expect(c.error, isNull);
      expect(c.stopConfirmed, isTrue);
      final stopped = t.requests.map((r) => r.opcode).toList();
      expect(stopped.where((o) => o == 0x10), hasLength(1));
      expect(stopped.where((o) => o == 0x55), hasLength(1));
      expect(stopped.where((o) => o == 0x12), hasLength(1));
      expect(stopped.where((o) => o == 0x20), hasLength(1));
      expect(stopped.where((o) => o == 0x21), hasLength(1));
      expect(stopped.where((o) => o == 0x23), hasLength(1));
      expect(stopped.indexOf(0x20), lessThan(stopped.indexOf(0x21)));
      expect(stopped.indexOf(0x21), lessThan(stopped.indexOf(0x23)));
      expect(t.requests.singleWhere((r) => r.opcode == 0x21).payload, [
        0,
        0,
        0,
        0,
      ]);
      expect(stopped.where((o) => [0x22, 0x41, 0x60].contains(o)), isEmpty);
      expect(_enabled(tester, 'servo-preset-33'), isTrue);
      await tester.tap(_key('servo-preset-33'));
      await _until(tester, () => !c.busy);
      expect(c.error, isNull);
      expect(c.status!.state, 7);
      expect(t.requests.where((r) => r.opcode == 0x55), hasLength(1));
      expect(t.requests.singleWhere((r) => r.opcode == 0x22).payload, [0, 255]);
      await tester.pumpWidget(const SizedBox.shrink());
      c.dispose();
    },
  );

  testWidgets(
    'one cold 33.3 tap prepares modern drive then sends negative START exactly once',
    (tester) async {
      final t = _ColdTransport();
      final c = _controller();
      await c.connectTransport(t);
      await _mount(tester, c);
      expect(t.requests, isEmpty);
      expect(_enabled(tester, 'servo-preset-33'), isTrue);
      await tester.tap(_key('servo-preset-33'));
      await _until(
        tester,
        () => !c.busy && t.requests.any((r) => r.opcode == 0x22),
        detail: () =>
            'phase=${c.phase} error=${c.error} requests=${t.requests.map((r) => r.opcode).toList()}',
      );
      final opcodes = t.requests.map((r) => r.opcode).toList();
      expect(opcodes.where((v) => v == 0x10), hasLength(1));
      expect(opcodes.where((v) => v == 0x53), hasLength(1));
      expect(t.requests.singleWhere((r) => r.opcode == 0x53).payload, [8]);
      expect(
        t.requests.where((r) => r.opcode == 0x54 && r.payload.single == 1),
        hasLength(1),
      );
      expect(opcodes.where((v) => v == 0x55), hasLength(1));
      expect(opcodes.indexOf(0x10), lessThan(opcodes.indexOf(0x52)));
      expect(opcodes.indexOf(0x52), lessThan(opcodes.indexOf(0x53)));
      expect(opcodes.lastIndexOf(0x54), lessThan(opcodes.indexOf(0x55)));
      expect(opcodes.indexOf(0x55), lessThan(opcodes.indexOf(0x22)));
      expect(t.requests.singleWhere((r) => r.opcode == 0x22).payload, [0, 255]);
      expect(opcodes, isNot(contains(0x41)));
      expect(c.status!.state, 7);
      final preparedCommands = t.requests.length;
      await tester.tap(_key('servo-preset-45'));
      await _until(
        tester,
        () => !c.busy && t.requests.length > preparedCommands,
      );
      expect(t.requests.skip(preparedCommands).map((r) => r.opcode), [0x21]);
      expect(t.requests.last.payload, [0xc0, 0x5a, 0x51, 0xfd]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );

  for (final heldOpcode in [0x10, 0x55]) {
    testWidgets(
      'STOP cancels cold playback held at ${heldOpcode.toRadixString(16)} without a later START',
      (tester) async {
        final t = _ColdTransport()..holdOpcode = heldOpcode;
        final c = _controller();
        await c.connectTransport(t);
        await _mount(tester, c);
        await tester.tap(_key('servo-preset-33'));
        await _until(
          tester,
          () => t.held != null,
          detail: () =>
              'phase=${c.phase} error=${c.error} requests=${t.requests.map((r) => r.opcode).toList()}',
        );
        expect(c.busy, isTrue);
        expect(_enabled(tester, 'servo-preset-33'), isFalse);
        expect(_enabled(tester, 'servo-preset-45'), isFalse);
        expect(_enabled(tester, 'servo-stop'), isTrue);
        expect(
          find.textContaining(heldOpcode == 0x10 ? '초기화 중' : '비구동 운전 준비 중'),
          findsWidgets,
        );
        await tester.tap(_key('servo-stop'));
        await _until(tester, () => !c.busy);
        expect(t.requests.where((r) => r.opcode == 0x23), hasLength(1));
        expect(t.requests.where((r) => r.opcode == 0x22), isEmpty);
        c.notifyListeners();
        await tester.pump(const Duration(milliseconds: 100));
        expect(t.requests.where((r) => r.opcode == 0x22), isEmpty);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        c.dispose();
      },
    );
  }

  testWidgets(
    'one positive custom speed tap shares cold preparation and sends negative RPM once',
    (tester) async {
      final t = _ColdTransport();
      final c = _controller();
      await c.connectTransport(t);
      await _mount(tester, c);
      await tester.tap(find.text('설정화면'));
      await tester.pump();
      await tester.scrollUntilVisible(
        _key('servo-start'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(t.requests, isEmpty);
      await tester.enterText(_key('servo-speed-request'), '5');
      await tester.ensureVisible(_key('servo-start'));
      await tester.pumpAndSettle();
      await tester.tap(_key('servo-start'));
      await _until(
        tester,
        () => !c.busy && t.requests.any((r) => r.opcode == 0x22),
      );
      expect(t.requests.where((r) => r.opcode == 0x10), hasLength(1));
      expect(t.requests.where((r) => r.opcode == 0x55), hasLength(1));
      expect(t.requests.singleWhere((r) => r.opcode == 0x22).payload, [
        0xc0,
        0xb4,
        0xb3,
        0xff,
      ]);
      expect(t.requests.where((r) => r.opcode == 0x41), isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );

  testWidgets(
    'preparation error remains the original error and never sends or retries START',
    (tester) async {
      final t = _ColdTransport()..failOpcode = 0x52;
      final c = _controller();
      await c.connectTransport(t);
      await _mount(tester, c);
      await tester.tap(_key('servo-preset-33'));
      await _until(
        tester,
        () => !c.busy && c.error != null,
        detail: () =>
            'phase=${c.phase} error=${c.error} requests=${t.requests.map((r) => r.opcode).toList()}',
      );
      expect(c.error, contains('명령 0x52'));
      expect(c.error, contains('(13)'));
      expect(c.lastResult?.opcode, isNot(0x22));
      expect(find.textContaining('명령 0x52'), findsWidgets);
      expect(t.requests.where((r) => r.opcode == 0x22), isEmpty);
      expect(t.requests.where((r) => r.opcode == 0x55), isEmpty);
      c.notifyListeners();
      await tester.pump(const Duration(milliseconds: 200));
      expect(t.requests.where((r) => r.opcode == 0x52), hasLength(1));
      expect(t.requests.where((r) => r.opcode == 0x22), isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );

  testWidgets(
    'cold mount and fresh reconnect never prepare or start without a user tap',
    (tester) async {
      final t = _ColdTransport();
      final c = _controller();
      await c.connectTransport(t);
      await _mount(tester, c);
      await tester.pump(const Duration(milliseconds: 100));
      expect(t.requests, isEmpty);
      await c.disconnect();
      final reconnected = _ColdTransport();
      await c.connectTransport(reconnected);
      await tester.pump(const Duration(milliseconds: 100));
      expect(reconnected.requests, isEmpty);
      expect(_enabled(tester, 'servo-preset-33'), isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );
}
