import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:GMTTurnTableBLE/ac_servo_controller.dart';
import 'package:GMTTurnTableBLE/ac_servo_page.dart';
import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';
import 'package:GMTTurnTableBLE/ble_permissions.dart';

final _boot = BigInt.parse('18446744073709551615');
final _token = BigInt.parse('9007199254740993');
final _captured = DateTime.utc(2026, 12, 16, 9, 10, 11, 123);
const _nativeCause =
    'FlutterBluePlusException | writeCharacteristic | android-code: 14 | GATT_UNLIKELY';

ServoCommandWriteFailure _failure({
  int opcode = 0x23,
  bool finalReceived = false,
  int requestId = 7,
  DateTime? receivedAt,
}) => ServoCommandWriteFailure(
  opcode: opcode,
  requestId: requestId,
  boot: _boot,
  token: opcode == 1 ? BigInt.zero : _token,
  receivedAt: receivedAt ?? _captured,
  packetIndex: 1,
  packetCount: 1,
  packetLength: opcode == 5 ? 44 : 40,
  maxPacketLength: 232,
  fragmentOffset: 0,
  fragmentTotal: opcode == 5 ? 32 : 28,
  cause: _nativeCause,
  finalResultAlreadyReceived: finalReceived,
);

class _GrantedPermissions extends BlePermissions {
  @override
  Future<BlePermissionState> check({bool request = false}) async =>
      const BlePermissionState(BlePermissionStatus.granted);
}

class _Controller extends AcServoController {
  _Controller({int owner = 1, int state = 0}) {
    connected = true;
    deviceId = 'diagnostic-device';
    deviceName = 'ECAT_TURNTABL';
    info = ServoInfo(
      major: 2,
      minor: 3,
      maxMessage: 220,
      boot: _boot,
      features: 0x7fff,
      motorLimitMrpm: 450000,
    );
    status = ServoStatus(
      boot: _boot,
      token: owner == 1 ? _token : BigInt.zero,
      state: state,
      owner: owner,
      evidence: 0,
      session: BigInt.zero,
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
    token = owner == 1 ? _token : BigInt.zero;
    statusReceivedAt = DateTime.now();
  }

  ServoCommandWriteFailure? writeFailure;
  ServoCommandWriteFailure? queryFailure;
  ServoUnmatchedCommandError? unmatched;
  bool stopFailsDuringClaim = false;
  bool queryFails = false;
  final commands = <String>[];

  @override
  bool get statusFresh => connected;
  @override
  ServoCommandWriteFailure? get lastCommandWriteFailure => writeFailure;
  @override
  ServoCommandWriteFailure? get lastQueryWriteFailure => queryFailure;
  @override
  ServoUnmatchedCommandError? get lastUnmatchedCommandError => unmatched;

  void seedFailure({int opcode = 0x23, bool finalReceived = false}) {
    writeFailure = _failure(opcode: opcode, finalReceived: finalReceived);
    if (!finalReceived) {
      unresolvedRequest = ServoUnresolvedRequest(
        requestId: 7,
        opcode: opcode,
        boot: _boot,
        token: opcode == 1 ? BigInt.zero : _token,
      );
    }
  }

  @override
  Future<void> stop() async {
    commands.add('stop-button');
    if (stopFailsDuringClaim) {
      seedFailure(opcode: 1);
      notifyListeners();
      throw StateError(_nativeCause);
    }
  }

  @override
  Future<void> queryUnresolved() async {
    commands.add('query');
    if (queryFails) {
      queryFailure = _failure(
        opcode: 5,
        requestId: 99,
        receivedAt: _captured.add(const Duration(seconds: 1)),
      );
      notifyListeners();
      throw StateError(_nativeCause);
    }
    unresolvedRequest = null;
    lastResult = ServoMessage(
      kind: 2,
      opcode: 5,
      requestId: 99,
      boot: _boot,
      token: _token,
      payload: const [0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    );
    notifyListeners();
  }

  @override
  Future<void> readAllParameters() async => commands.add('read-settings');
  @override
  Future<void> initialize() async => commands.add('initialize');
  @override
  Future<void> claim() async => commands.add('claim');
  @override
  Future<void> refreshStatus() async => commands.add('read-status');
}

Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _mount(WidgetTester tester, _Controller controller) async {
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

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.pumpAndSettle();
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

void main() {
  String? copied;
  setUp(() {
    copied = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets(
    'UNINIT shows original STOP write context and copies exact diagnostics without commands',
    (tester) async {
      final c = _Controller()..seedFailure();
      await _mount(tester, c);
      expect(_key('servo-fault-panel'), findsNothing);
      expect(find.text('장치 보고 상태: 미초기화 (0) · 제어권: BLE'), findsOneWidget);
      expect(find.text('패킷 쓰기 실패: STOP (0x23) · request 7'), findsOneWidget);
      expect(find.text('미확정 요청: 0x23 · request 7'), findsOneWidget);
      expect(find.text('기록 시각: 2026-12-16T09:10:11.123Z'), findsOneWidget);
      expect(find.textContaining('쓰기 시도 패킷 1/1 · 40바이트'), findsOneWidget);
      expect(
        find.textContaining(
          'GATT_UNLIKELY(14)를 STOP_UNKNOWN(14) 응답으로 취급하지 않습니다.',
        ),
        findsOneWidget,
      );
      expect(c.commands, isEmpty);
      await _tap(tester, 'servo-unresolved-copy');
      expect(copied, contains('state: 미초기화 (0)'));
      expect(copied, contains('write_failure_opcode: 0x23'));
      expect(copied, contains('write_failure_request_id: 7'));
      expect(copied, contains('write_failure_boot: 18446744073709551615'));
      expect(copied, contains('write_failure_token: 9007199254740993'));
      expect(
        copied,
        contains('write_failure_received_at: 2026-12-16T09:10:11.123Z'),
      );
      expect(copied, contains('write_failure_packet_length: 40'));
      expect(copied, contains('write_failure_fragment_total: 28'));
      expect(copied, contains('write_failure_cause: $_nativeCause'));
      expect(
        copied,
        contains('ATT/GATT write failure; not a device command result code'),
      );
      expect(copied, isNot(contains('last_result:')));
      expect(c.commands, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );

  testWidgets(
    'STOP tap whose CLAIM write fails identifies CLAIM rather than inventing a STOP packet failure',
    (tester) async {
      final c = _Controller(owner: 0, state: 7)..stopFailsDuringClaim = true;
      await _mount(tester, c);
      expect(_key('servo-command-write-failure'), findsNothing);
      await _tap(tester, 'servo-stop');
      expect(find.text('패킷 쓰기 실패: CLAIM (0x01) · request 7'), findsOneWidget);
      expect(find.text('미확정 요청: 0x01 · request 7'), findsOneWidget);
      expect(find.textContaining('패킷 쓰기 실패: STOP'), findsNothing);
      expect(c.commands, ['stop-button']);
      await _tap(tester, 'servo-unresolved-copy');
      expect(copied, contains('write_failure_command: CLAIM (0x01)'));
      expect(copied, contains('write_failure_opcode: 0x01'));
      expect(copied, contains('write_failure_token: 0'));
      expect(c.commands, ['stop-button']);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );

  testWidgets(
    'later query cannot replace the captured write failure with QUERY_RESULT context',
    (tester) async {
      final c = _Controller()..seedFailure();
      final original = c.writeFailure;
      await _mount(tester, c);
      await _tap(tester, 'servo-unresolved-query');
      expect(c.unresolvedRequest, isNull);
      expect(c.writeFailure, same(original));
      expect(find.text('통신 오류 기록'), findsOneWidget);
      expect(_key('servo-unresolved-query'), findsNothing);
      expect(find.text('패킷 쓰기 실패: STOP (0x23) · request 7'), findsOneWidget);
      await _tap(tester, 'servo-unresolved-copy');
      expect(copied, contains('write_failure_opcode: 0x23'));
      expect(copied, contains('write_failure_request_id: 7'));
      expect(copied, contains('last_result: 명령 0x05 · request 99'));
      expect(c.commands, ['query']);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );

  testWidgets(
    'failed result query preserves the primary STOP context and copies its own error separately',
    (tester) async {
      final c = _Controller()
        ..seedFailure()
        ..queryFails = true;
      final original = c.writeFailure;
      final unresolved = c.unresolvedRequest;
      await _mount(tester, c);
      await _tap(tester, 'servo-unresolved-query');
      expect(c.writeFailure, same(original));
      expect(c.unresolvedRequest, same(unresolved));
      expect(find.text('패킷 쓰기 실패: STOP (0x23) · request 7'), findsOneWidget);
      expect(
        find.text('결과 조회 패킷 쓰기 실패: QUERY_RESULT (0x05) · request 99'),
        findsOneWidget,
      );
      await _tap(tester, 'servo-unresolved-copy');
      expect(copied, contains('write_failure_opcode: 0x23'));
      expect(copied, contains('write_failure_request_id: 7'));
      expect(
        copied,
        contains('write_failure_received_at: 2026-12-16T09:10:11.123Z'),
      );
      expect(copied, contains('query_write_failure_opcode: 0x05'));
      expect(copied, contains('query_write_failure_request_id: 99'));
      expect(copied, contains('query_write_failure_packet_length: 44'));
      expect(copied, contains('unresolved: 0x23 / request 7'));
      expect(c.commands, ['query']);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );

  testWidgets(
    'unmatched ERROR remains separate evidence and never resolves the original request',
    (tester) async {
      final c = _Controller()..seedFailure();
      final raw = ServoMessage(
        kind: 3,
        opcode: 0,
        requestId: 0,
        boot: _boot,
        token: _token,
        status: 2,
        payload: const [0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
      ).encode().map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      c.unmatched = ServoUnmatchedCommandError(
        opcode: 0,
        requestId: 0,
        boot: _boot,
        token: _token,
        status: 2,
        payloadLength: 12,
        receivedAt: _captured.add(const Duration(milliseconds: 1)),
        rawHex: raw,
      );
      final original = c.unresolvedRequest;
      await _mount(tester, c);
      expect(
        find.text('요청과 연결되지 않은 ERROR: 0x00 · request 0 · 장치 응답 코드 2'),
        findsOneWidget,
      );
      expect(find.text('이 ERROR를 현재 요청의 완료나 성공으로 처리하지 않습니다.'), findsOneWidget);
      expect(c.unresolvedRequest, same(original));
      expect(c.lastResult, isNull);
      await _tap(tester, 'servo-unresolved-copy');
      expect(copied, contains('unmatched_error_opcode: 0x00'));
      expect(copied, contains('unmatched_error_status: 2'));
      expect(copied, contains('unmatched_error_raw: $raw'));
      expect(copied, contains('unresolved: 0x23 / request 7'));
      expect(copied, contains('not a completion or success'));
      expect(c.commands, isEmpty);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );

  testWidgets(
    'a write acknowledgement failure after a final result is labelled as history',
    (tester) async {
      final c = _Controller()..seedFailure(finalReceived: true);
      await _mount(tester, c);
      expect(find.text('통신 오류 기록'), findsOneWidget);
      expect(find.textContaining('장치 최종 응답 수신 뒤 쓰기 확인 오류'), findsOneWidget);
      expect(_key('servo-unresolved-query'), findsNothing);
      await _tap(tester, 'servo-unresolved-copy');
      expect(
        copied,
        contains('write_failure_final_result_already_received: true'),
      );
      expect(c.commands, isEmpty);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );
}
