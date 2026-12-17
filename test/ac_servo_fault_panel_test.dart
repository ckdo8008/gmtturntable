import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:GMTTurnTableBLE/ac_servo_controller.dart';
import 'package:GMTTurnTableBLE/ac_servo_drive_alarm.dart';
import 'package:GMTTurnTableBLE/ac_servo_fault_panel.dart';
import 'package:GMTTurnTableBLE/ac_servo_preparation.dart';
import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';
import 'package:GMTTurnTableBLE/ac_servo_sameboot.dart';

final _boot = BigInt.parse('18446744073709551615');
const _actualPreparationPayload =
    '0a010000e41f22d4a08ce91c01000000011c00001f86000000000000000000000000010101010100000001010100040000010000000000000000000000000000000000000000000000000000';

ServoInfo _preparationInfo() => ServoInfo(
  major: 2,
  minor: 3,
  maxMessage: 220,
  boot: _boot,
  features: 0x7ff,
  motorLimitMrpm: 450000,
);

ServoInfo _sameBootInfo({int maxMessage = 220}) => ServoInfo(
  major: 2,
  minor: 3,
  maxMessage: maxMessage,
  boot: _boot,
  features: 0xfff,
  motorLimitMrpm: 450000,
);

ServoSameBootResult _sameBootSnapshot({
  String packet = 'status-completed',
  void Function(ByteData data)? change,
}) {
  final packets =
      jsonDecode(File('test/fixtures/sameboot_packets.json').readAsStringSync())
          as Map;
  final hex = packets[packet] as String;
  final original = ServoMessage.decode([
    for (var offset = 0; offset < hex.length; offset += 2)
      int.parse(hex.substring(offset, offset + 2), radix: 16),
  ]);
  final payload = Uint8List.fromList(original.payload);
  change?.call(ByteData.sublistView(payload, 12));
  return ServoSameBootResult.parse(
    ServoMessage(
      kind: original.kind,
      opcode: original.opcode,
      requestId: original.requestId,
      boot: _boot,
      token: BigInt.two,
      status: original.status,
      payload: payload,
    ),
    info: _sameBootInfo(),
  );
}

ServoPreparationResult _actualPreparation(ServoInfo info) =>
    ServoPreparationResult.parse(
      ServoMessage(
        kind: 2,
        opcode: 0x51,
        requestId: 2,
        boot: info.boot,
        token: BigInt.two,
        payload: [
          for (var i = 0; i < _actualPreparationPayload.length; i += 2)
            int.parse(_actualPreparationPayload.substring(i, i + 2), radix: 16),
        ],
      ),
      info: info,
    );

ServoStatus _snapshot({
  int state = 10,
  int owner = 0,
  int evidence = 0,
  int statusword = 0,
  int driveError = 0,
  int wkc = 0,
  int ageUs = 0xffffffff,
  BigInt? feedbackUs,
  BigInt? session,
}) => ServoStatus(
  boot: _boot,
  token: owner == 0 ? BigInt.zero : BigInt.two,
  state: state,
  owner: owner,
  evidence: evidence,
  session: session ?? BigInt.zero,
  snapshotSeq: 0,
  feedbackUs: feedbackUs ?? BigInt.zero,
  ageUs: ageUs,
  targetRaw: 0,
  velocityRaw: 0,
  positionRaw: 0,
  unwrappedCounts: 0,
  ratioN: 10,
  ratioD: 1,
  controlword: 0,
  statusword: statusword,
  driveError: driveError,
  wkcWire: wkc,
);

class _FaultController extends AcServoController {
  _FaultController({int state = 10}) {
    connected = true;
    deviceId = 'fault-device';
    deviceName = 'ECAT_TURNTABL';
    info = ServoInfo(
      major: 2,
      minor: 3,
      maxMessage: 220,
      boot: _boot,
      features: 0xff,
      motorLimitMrpm: 450000,
    );
    status = _snapshot(state: state);
    statusReceivedAt = DateTime.now();
  }

  final commands = <String>[];
  bool fresh = true, failRefresh = false;
  bool? feedbackFreshOverride;
  int? refreshedState;
  ServoFaultRecoveryState recoveryState = ServoFaultRecoveryState.idle;
  bool recoveryAttempted = false;
  String? recoveryNote;
  ServoMessage? recoveryResult;
  ServoPreparationResult? preparation;
  bool preparationLoading = false;
  String? preparationError;
  DateTime? preparationReceivedAt;
  ServoSameBootResult? sameBoot;
  bool sameBootLoading = false, failSameBootRefresh = false;
  String? sameBootError;
  DateTime? sameBootReceivedAt;

  @override
  ServoSameBootResult? get sameBootStatus => sameBoot;

  @override
  bool get sameBootBusy => sameBootLoading;

  @override
  String? get sameBootStatusError => sameBootError;

  @override
  DateTime? get sameBootStatusReceivedAt => sameBootReceivedAt;

  @override
  ServoPreparationResult? get preparationStatus => preparation;

  @override
  bool get preparationBusy => preparationLoading;

  @override
  String? get preparationStatusError => preparationError;

  @override
  DateTime? get preparationStatusReceivedAt => preparationReceivedAt;

  @override
  ServoFaultRecoveryState get faultRecoveryState => recoveryState;

  @override
  bool get faultRecoveryInProgress =>
      recoveryState == ServoFaultRecoveryState.recovering;

  @override
  bool get faultRecoveryAttempted => recoveryAttempted;

  @override
  bool get faultRecoverySucceeded =>
      recoveryState == ServoFaultRecoveryState.succeeded;

  @override
  String? get faultRecoveryNote => recoveryNote;

  @override
  ServoMessage? get faultRecoveryResult => recoveryResult;

  @override
  bool get busy =>
      super.busy || faultRecoveryInProgress || preparationBusy || sameBootBusy;

  @override
  bool get statusFresh => connected && fresh;

  @override
  bool get feedbackFresh => feedbackFreshOverride ?? super.feedbackFresh;

  @override
  Future<void> refreshStatus() async {
    commands.add('refresh');
    if (failRefresh) throw StateError('상태 조회 테스트 실패');
    if (refreshedState case final state?) status = _snapshot(state: state);
    statusReceivedAt = DateTime.now();
    notifyListeners();
  }

  @override
  Future<void> refreshPreparationStatus() async {
    commands.add('refreshPreparation');
    preparation = _actualPreparation(info!);
    preparationReceivedAt = DateTime.now();
    notifyListeners();
  }

  @override
  Future<void> refreshSameBootStatus() async {
    commands.add('refreshSameBoot');
    if (failSameBootRefresh) {
      sameBootError = 'sameboot diagnostic failure';
      notifyListeners();
      throw StateError(sameBootError!);
    }
    sameBoot = _sameBootSnapshot();
    sameBootReceivedAt = DateTime.now();
    notifyListeners();
  }

  @override
  Future<void> claim() async => commands.add('claim');

  @override
  Future<void> release() async => commands.add('release');

  @override
  Future<void> initialize() async => commands.add('initialize');

  @override
  Future<void> startPreset(int preset, {int direction = 1}) async =>
      commands.add('startPreset');

  @override
  Future<void> startRpm(double rpm) async => commands.add('startRpm');

  @override
  Future<void> setSpeed(double rpm) async => commands.add('setSpeed');

  @override
  Future<void> stop() async => commands.add('stop');

  @override
  Future<void> readAllParameters() async => commands.add('readParameters');

  @override
  Future<void> queryUnresolved() async => commands.add('queryUnresolved');
}

Finder _key(String value) => find.byKey(ValueKey(value));

Future<void> _mount(WidgetTester tester, AcServoController controller) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: AcServoFaultPanel(controller: controller),
        ),
      ),
    ),
  );
  // Recovery can display an indeterminate progress indicator.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.pumpAndSettle();
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'observed FAULT is visible without the panel sending duplicate control commands',
    (tester) async {
      final controller = _FaultController();
      expect(controller.error, isNull);
      await _mount(tester, controller);
      expect(_key('servo-fault-panel'), findsOneWidget);
      expect(find.text('장치 FAULT · 원인 확인 필요'), findsOneWidget);
      expect(find.textContaining('명령권 확보와 FAULT 해제는 별개'), findsOneWidget);
      expect(
        find.textContaining('유효한 최신 피드백이 없어 드라이브 정상 여부를 확인할 수 없습니다.'),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          'Controlword 0x0000 · Statusword 0x0000 · 드라이브 오류 0x0000 · WKC 0',
        ),
        findsOneWidget,
      );
      expect(find.text('종료 증거 0x0000 · 피드백 미확인'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(controller.commands, isEmpty);
      expect(controller.stopConfirmed, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  test(
    'diagnostic keeps exact u64 identifiers and does not infer a fault cause',
    () {
      final controller = _FaultController()
        ..status = _snapshot(session: BigInt.parse('18446744073709551614'));
      final report = servoFaultDiagnosticReport(controller);
      expect(report, contains('boot: 18446744073709551615'));
      expect(report, contains('session: 18446744073709551614'));
      expect(report, contains('state: FAULT (10)'));
      expect(report, contains('owner: 없음 (0)'));
      expect(report, contains('drive_error: 0x0000'));
      expect(report, contains('feedback_valid: false'));
      expect(report, contains('OFF/INIT/DONE: false/false/false'));
      expect(report, contains('FAULT 원인은 현재 BLE STATUS만으로 확정할 수 없습니다.'));
      expect(controller.commands, isEmpty);
      controller.dispose();
    },
  );

  testWidgets(
    'copy captures the observed fault and original NOT_READY response',
    (tester) async {
      String? copied;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final controller = _FaultController()
        ..token = BigInt.two
        ..status = _snapshot(owner: 1)
        ..lastResult = ServoMessage(
          kind: 3,
          opcode: 0x23,
          requestId: 2,
          boot: _boot,
          token: BigInt.two,
          status: 11,
          payload: const [10, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
        );
      await _mount(tester, controller);
      expect(
        find.textContaining('마지막 응답: 명령 0x23 · request 2 · kind 3'),
        findsOneWidget,
      );
      await _tap(tester, 'servo-fault-copy');
      expect(copied, contains('boot: 18446744073709551615'));
      expect(copied, contains('session: 0'));
      expect(copied, contains('owner: BLE (1)'));
      expect(
        copied,
        contains(
          'last_result: 명령 0x23 · request 2 · kind 3 · NOT_READY: 준비 조건 미충족 (11)',
        ),
      );
      expect(copied, contains('feedback_valid: false'));
      expect(find.text('장치 진단 정보를 복사했습니다.'), findsOneWidget);
      expect(controller.commands, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  testWidgets(
    'refresh reads state only after an explicit tap and hides a cleared fault',
    (tester) async {
      final controller = _FaultController()..refreshedState = 2;
      await _mount(tester, controller);
      expect(controller.commands, isEmpty);
      await _tap(tester, 'servo-fault-refresh');
      expect(controller.commands, ['refresh']);
      expect(_key('servo-fault-panel'), findsNothing);
      expect(controller.status!.state, 2);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  testWidgets('disconnected and non-FAULT states do not show the fault panel', (
    tester,
  ) async {
    final controller = _FaultController(state: 2);
    await _mount(tester, controller);
    expect(_key('servo-fault-panel'), findsNothing);
    controller.status = _snapshot();
    controller.notifyListeners();
    await tester.pump();
    expect(_key('servo-fault-panel'), findsOneWidget);
    controller.connected = false;
    controller.notifyListeners();
    await tester.pump();
    expect(_key('servo-fault-panel'), findsNothing);
    expect(controller.commands, isEmpty);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets(
    'failed refresh displays the error while keeping the fault visible',
    (tester) async {
      final controller = _FaultController()..failRefresh = true;
      await _mount(tester, controller);
      await _tap(tester, 'servo-fault-refresh');
      expect(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.textContaining('상태 조회 테스트 실패'),
        ),
        findsOneWidget,
      );
      expect(_key('servo-fault-panel'), findsOneWidget);
      expect(controller.commands, ['refresh']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  testWidgets(
    'automatic recovery progress disables refresh but keeps diagnostics available',
    (tester) async {
      final controller = _FaultController()
        ..recoveryState = ServoFaultRecoveryState.recovering
        ..recoveryAttempted = true
        ..recoveryNote = 'BLE 제어권 확보 후 기존 미완료 작업을 복구하고 있습니다.';
      await _mount(tester, controller);
      expect(find.text('FAULT 자동 복구 중'), findsOneWidget);
      expect(find.text(controller.recoveryNote!), findsOneWidget);
      expect(
        tester.widget<OutlinedButton>(_key('servo-fault-refresh')).onPressed,
        isNull,
      );
      expect(
        tester.widget<OutlinedButton>(_key('servo-fault-copy')).onPressed,
        isNotNull,
      );
      controller.notifyListeners();
      await tester.pump();
      expect(controller.commands, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  testWidgets(
    'automatic recovery success stays visible after IDLE without starting playback',
    (tester) async {
      final controller = _FaultController()
        ..recoveryState = ServoFaultRecoveryState.recovering
        ..recoveryAttempted = true
        ..recoveryNote = '자동 복구를 진행하고 있습니다.';
      await _mount(tester, controller);
      controller.status = _snapshot(state: 2, owner: 1, evidence: 7);
      controller.recoveryState = ServoFaultRecoveryState.succeeded;
      controller.recoveryNote = '자동 복구가 완료되었습니다. 재생 버튼으로 운전을 시작하세요.';
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(_key('servo-fault-panel'), findsOneWidget);
      expect(find.text('FAULT 자동 복구 완료 · 재생 대기'), findsOneWidget);
      expect(find.text(controller.recoveryNote!), findsOneWidget);
      expect(find.text('FAULT 자동 복구 중'), findsNothing);
      expect(
        tester.widget<OutlinedButton>(_key('servo-fault-refresh')).onPressed,
        isNotNull,
      );
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('FAULT 자동 복구 완료 · 재생 대기'), findsOneWidget);
      expect(controller.commands, isEmpty);
      controller.connected = false;
      controller.notifyListeners();
      await tester.pump();
      expect(_key('servo-fault-panel'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  for (final example in [
    (
      ServoFaultRecoveryState.failed,
      'FAULT 자동 복구 실패',
      'RECOVERY(15)로 자동 복구가 거부되었습니다.',
    ),
    (
      ServoFaultRecoveryState.unresolved,
      'FAULT 복구 결과 미확정',
      '응답이 없어 복구 결과를 확인할 수 없습니다.',
    ),
    (
      ServoFaultRecoveryState.alreadyAttempted,
      '현재 부팅의 복구 시도 확인 필요',
      '현재 부팅에서 복구 시도가 기록되어 있습니다. 결과를 확인하세요.',
    ),
    (
      ServoFaultRecoveryState.blocked,
      'FAULT 자동 복구 보류',
      '다른 연결이 제어권을 사용하고 있어 자동 복구를 진행할 수 없습니다.',
    ),
  ]) {
    testWidgets(
      '${example.$1.name} recovery outcome is distinct and has no retry action',
      (tester) async {
        final controller = _FaultController()
          ..recoveryState = example.$1
          ..recoveryAttempted = example.$1 != ServoFaultRecoveryState.blocked
          ..recoveryNote = example.$3;
        await _mount(tester, controller);
        expect(find.text(example.$2), findsOneWidget);
        expect(find.text(example.$3), findsOneWidget);
        expect(find.text('FAULT 자동 복구 완료 · 재생 대기'), findsNothing);
        expect(
          find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
          findsNWidgets(2),
        );
        expect(_key('servo-fault-refresh'), findsOneWidget);
        expect(_key('servo-fault-copy'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        await _mount(tester, controller);
        expect(find.text(example.$2), findsOneWidget);
        expect(controller.commands, isEmpty);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );
  }

  testWidgets(
    'copied diagnostics include automatic attempt, outcome and RECOVER result',
    (tester) async {
      String? copied;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final controller = _FaultController()
        ..recoveryState = ServoFaultRecoveryState.failed
        ..recoveryAttempted = true
        ..recoveryNote = '동일 장치·부팅의 자동 복구 1회 시도가 실패했습니다.'
        ..recoveryResult = ServoMessage(
          kind: 3,
          opcode: 0x50,
          requestId: 3,
          boot: _boot,
          token: BigInt.two,
          status: 15,
          payload: const [10, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
        );
      await _mount(tester, controller);
      await _tap(tester, 'servo-fault-copy');
      expect(copied, contains('fault_recovery_state: failed'));
      expect(copied, contains('fault_recovery_attempted: true'));
      expect(copied, contains(controller.recoveryNote!));
      expect(
        copied,
        contains('명령 0x50 · request 3 · kind 3 · ${servoErrorLabel(15)} (15)'),
      );
      expect(copied, contains('boot: 18446744073709551615'));
      expect(controller.commands, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  testWidgets(
    'cached 5441 requests P4 recovery state without current input or alarm-clear advice',
    (tester) async {
      final controller = _FaultController()
        ..status = _snapshot(statusword: 0x06b8, driveError: 0x5441, wkc: 3)
        ..recoveryState = ServoFaultRecoveryState.blocked
        ..recoveryNote = '드라이브 알람이 보고되어 미완료 거래 복구를 자동 실행하지 않습니다.';
      await _mount(tester, controller);
      expect(find.text('P4 복구 상태 확인 필요'), findsOneWidget);
      expect(find.text('외부 정지 입력 확인 필요'), findsNothing);
      expect(servoDriveAlarmLabel(0x5441), 'Er570 · 강제 알람 입력');
      expect(
        find.text('마지막 보고: ${servoDriveAlarmLabel(0x5441)}'),
        findsOneWidget,
      );
      final advice = servoDriveAlarmAction(0x5441)!;
      expect(find.text(advice), findsNothing);
      expect(
        find.text(
          '현재 드라이브 알람 여부는 미확인입니다. P4의 미완료 세션·보호 상태와 새로운 AL·603F·6041 조회가 필요합니다.',
        ),
        findsOneWidget,
      );
      expect(
        servoFaultDiagnosticReport(controller),
        contains('drive_alarm_current: unknown'),
      );
      expect(
        find.textContaining('Statusword 0x06B8 · 드라이브 오류 0x5441 · WKC 3'),
        findsOneWidget,
      );
      expect(find.text('FAULT 자동 복구 대기'), findsNothing);
      expect(find.text('FAULT 자동 복구 중'), findsNothing);
      await tester.pump(const Duration(seconds: 1));
      expect(controller.commands, isEmpty);
      controller.status = _snapshot(
        state: 2,
        owner: 1,
        evidence: 7,
        statusword: 0x0640,
        wkc: 3,
      );
      controller.recoveryState = ServoFaultRecoveryState.idle;
      controller.recoveryNote = null;
      controller.notifyListeners();
      await tester.pump();
      expect(_key('servo-fault-panel'), findsNothing);
      expect(controller.commands, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  testWidgets(
    'fresh valid 5441 feedback retains external input diagnosis and official clear advice',
    (tester) async {
      final controller = _FaultController()
        ..status = _snapshot(
          evidence: 0x10,
          statusword: 0x06b8,
          driveError: 0x5441,
          wkc: 3,
          ageUs: 1000,
          feedbackUs: BigInt.from(1000000),
        )
        ..feedbackFreshOverride = true
        ..info = _preparationInfo()
        ..recoveryState = ServoFaultRecoveryState.blocked
        ..recoveryNote = '유효한 최신 피드백에서 드라이브 알람을 확인했습니다.';
      controller.preparation = _actualPreparation(controller.info!);
      await _mount(tester, controller);
      expect(find.text('외부 정지 입력 확인 필요'), findsOneWidget);
      expect(find.text('P4 재동기화 기능 미지원'), findsNothing);
      expect(find.text(servoDriveAlarmLabel(0x5441)!), findsOneWidget);
      final advice = servoDriveAlarmAction(0x5441)!;
      expect(advice, contains('외부 정지 입력'));
      expect(advice, contains('배선'));
      expect(find.text(advice), findsOneWidget);
      expect(
        find.text('마지막 보고: ${servoDriveAlarmLabel(0x5441)}'),
        findsNothing,
      );
      expect(find.text('P4 복구 상태 확인 필요'), findsNothing);
      expect(
        servoFaultDiagnosticReport(controller),
        contains('drive_alarm_current: present'),
      );
      expect(controller.commands, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  test(
    'diagnostic reports current alarm absence only with fresh valid WKC3 feedback',
    () {
      final controller = _FaultController()
        ..status = _snapshot(
          evidence: 0x10,
          statusword: 0x0640,
          wkc: 3,
          ageUs: 1000,
        )
        ..feedbackFreshOverride = true;
      expect(
        servoFaultDiagnosticReport(controller),
        contains('drive_alarm_current: absent'),
      );
      controller.feedbackFreshOverride = false;
      expect(
        servoFaultDiagnosticReport(controller),
        contains('drive_alarm_current: unknown'),
      );
      controller.feedbackFreshOverride = true;
      controller.status = _snapshot(
        evidence: 0x10,
        statusword: 0x0640,
        wkc: 1,
        ageUs: 1000,
      );
      expect(
        servoFaultDiagnosticReport(controller),
        contains('drive_alarm_current: unknown'),
      );
      expect(controller.commands, isEmpty);
      controller.dispose();
    },
  );

  testWidgets(
    'an unknown positive drive alarm keeps its raw code and a distinct alarm title',
    (tester) async {
      final controller = _FaultController()
        ..status = _snapshot(
          evidence: 0x10,
          statusword: 8,
          driveError: 0x1111,
          wkc: 3,
          ageUs: 1000,
        )
        ..feedbackFreshOverride = true
        ..recoveryState = ServoFaultRecoveryState.blocked
        ..recoveryNote = '드라이브 알람 확인이 필요합니다.';
      await _mount(tester, controller);
      expect(find.text('드라이브 알람 확인 필요'), findsOneWidget);
      expect(find.textContaining('드라이브 오류 0x1111 · WKC 3'), findsOneWidget);
      expect(find.text('외부 정지 입력 확인 필요'), findsNothing);
      expect(controller.commands, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  testWidgets(
    'actual P4 ACTIVE diagnostics distinguish slots, unknown history and local attempt state',
    (tester) async {
      String? copied;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final controller = _FaultController()
        ..info = _preparationInfo()
        ..status = _snapshot(statusword: 0x06b8, driveError: 0x5441, wkc: 3)
        ..recoveryState = ServoFaultRecoveryState.blocked
        ..recoveryAttempted = true;
      controller.preparation = _actualPreparation(controller.info!);
      controller.preparationReceivedAt = DateTime.now();
      await _mount(tester, controller);
      expect(find.text('P4 재동기화 기능 미지원'), findsOneWidget);
      expect(
        tester.widget<Text>(_key('servo-p4-capability')).data,
        'BLE 2.3 · features 0x000007FF · 동일 boot 재동기화 미지원 · 최대 메시지 220바이트',
      );
      expect(
        find.textContaining('현재 INFO에 동일 boot 재동기화 기능(bit11)이 광고되지 않아'),
        findsOneWidget,
      );
      expect(_key('servo-sameboot-refresh'), findsNothing);
      expect(find.text('P4 미완료 세션 종료 필요'), findsNothing);
      expect(
        find.textContaining(RegExp(r'ACTIVE\s*34335\s*·\s*phase\s*28')),
        findsOneWidget,
      );
      expect(find.text('사용 슬롯 1개 · 슬롯 번호 10'), findsOneWidget);
      expect(find.text('최초 오류: 미관찰/unknown'), findsOneWidget);
      expect(find.text('마지막 복구 실패: 미관찰/unknown'), findsOneWidget);
      expect(find.text('P4 일회성 복구 사용 여부: unknown'), findsOneWidget);
      await _tap(tester, 'servo-fault-copy');
      expect(copied, contains('p4_journal: ACTIVE'));
      expect(copied, contains('p4_generation: 34335'));
      expect(copied, contains('p4_transport_slots: 1'));
      expect(copied, contains('p4_transport_slot_bitmap: 0x00000400'));
      expect(copied, contains('p4_active_recovery_attempted: unknown'));
      expect(copied, contains('fault_recovery_attempted: true'));
      expect(copied, contains('drive_alarm_current: unknown'));
      expect(controller.commands, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  testWidgets(
    'P4 refresh obtains preparation diagnostics without triggering recovery',
    (tester) async {
      final controller = _FaultController()
        ..info = _preparationInfo()
        ..status = _snapshot(statusword: 0x06b8, driveError: 0x5441, wkc: 3)
        ..recoveryState = ServoFaultRecoveryState.blocked;
      await _mount(tester, controller);
      expect(controller.commands, isEmpty);
      expect(find.text('P4 복구 상태 조회'), findsOneWidget);
      await _tap(tester, 'servo-preparation-refresh');
      expect(controller.commands, ['refreshPreparation']);
      expect(find.text('P4 재동기화 기능 미지원'), findsOneWidget);
      expect(find.text('사용 슬롯 1개 · 슬롯 번호 10'), findsOneWidget);
      expect(controller.recoveryState, ServoFaultRecoveryState.blocked);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  testWidgets(
    'P4 query is disabled while busy or a command result remains unresolved',
    (tester) async {
      final controller = _FaultController()
        ..info = _preparationInfo()
        ..recoveryState = ServoFaultRecoveryState.blocked
        ..preparationLoading = true;
      await _mount(tester, controller);
      expect(
        tester
            .widget<OutlinedButton>(_key('servo-preparation-refresh'))
            .onPressed,
        isNull,
      );
      expect(
        tester.widget<OutlinedButton>(_key('servo-fault-copy')).onPressed,
        isNotNull,
      );
      controller.preparationLoading = false;
      controller.unresolvedRequest = ServoUnresolvedRequest(
        requestId: 3,
        opcode: 0x50,
        boot: _boot,
        token: BigInt.two,
      );
      controller.notifyListeners();
      await tester.pump();
      expect(
        tester
            .widget<OutlinedButton>(_key('servo-preparation-refresh'))
            .onPressed,
        isNull,
      );
      controller.unresolvedRequest = null;
      controller.notifyListeners();
      await tester.pump();
      expect(
        tester
            .widget<OutlinedButton>(_key('servo-preparation-refresh'))
            .onPressed,
        isNotNull,
      );
      expect(controller.commands, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  testWidgets(
    'old unobserved termination keeps ACTIVE34335 protected without a success claim',
    (tester) async {
      final controller = _FaultController()
        ..info = _sameBootInfo()
        ..recoveryState = ServoFaultRecoveryState.blocked
        ..recoveryNote = 'UNOBSERVED · 기존 종료 기록을 새 후보에서 관찰하지 못했습니다.';
      controller.preparation = _actualPreparation(controller.info!);
      controller.sameBoot = _sameBootSnapshot(
        change: (data) {
          data.setUint32(4, 0, Endian.little);
          data.setUint32(8, 0, Endian.little);
          data.setUint32(12, 0, Endian.little);
          data.setUint8(28, 0);
          data.setUint8(29, 0);
        },
      );
      await _mount(tester, controller);
      expect(find.text('동일 boot 종료 근거 없음'), findsOneWidget);
      expect(
        tester.widget<Text>(_key('servo-p4-capability')).data,
        'BLE 2.3 · features 0x00000FFF · 동일 boot 재동기화 광고됨 · 최대 메시지 220바이트',
      );
      expect(
        find.textContaining(RegExp(r'ACTIVE\s*34335\s*·\s*phase\s*28')),
        findsOneWidget,
      );
      expect(
        find.text('동일 boot 종료·제어권 반환 근거가 없어 인수할 수 없습니다. 보호 상태를 유지합니다.'),
        findsOneWidget,
      );
      expect(
        find.text('동일 boot: ${controller.sameBoot!.stageLabel}'),
        findsOneWidget,
      );
      expect(
        find.text(
          '603F: unknown · valid 0 · source 0 · P4 unknown us · error 0',
        ),
        findsOneWidget,
      );
      expect(find.text('FAULT 자동 복구 완료 · 재생 대기'), findsNothing);
      expect(controller.faultRecoverySucceeded, isFalse);
      expect(controller.sameBoot!.terminationValid, isFalse);
      expect(controller.commands, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  testWidgets(
    'advertised same-boot feature with a short response limit stays unsupported',
    (tester) async {
      final controller = _FaultController()
        ..info = _sameBootInfo(maxMessage: 200)
        ..recoveryState = ServoFaultRecoveryState.blocked
        ..recoveryNote = '동일 boot 응답에 필요한 최대 메시지 길이 208바이트를 지원하지 않습니다.';
      controller.preparation = _actualPreparation(controller.info!);
      await _mount(tester, controller);
      expect(find.text('P4 복구 응답 길이 미지원'), findsOneWidget);
      expect(
        tester.widget<Text>(_key('servo-p4-capability')).data,
        'BLE 2.3 · features 0x00000FFF · 동일 boot 재동기화 광고됨 · 최대 메시지 200바이트',
      );
      expect(
        find.textContaining('현재 INFO의 최대 메시지 길이는 200바이트로'),
        findsOneWidget,
      );
      expect(
        tester.widget<OutlinedButton>(_key('servo-sameboot-refresh')).onPressed,
        isNull,
      );
      expect(find.text('P4 미완료 세션 종료 필요'), findsNothing);
      expect(controller.commands, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  for (final example in [
    (1, '동일 boot 종료 근거 없음'),
    (2, 'P4 복구 결속 불일치'),
    (0, 'P4 자동 복구 보류'),
  ]) {
    testWidgets(
      'ACTIVE context preserves typed same-boot blocker ${example.$1} and its detailed note',
      (tester) async {
        const note =
            '동일 boot 복구의 session / ACTIVE generation / transport epoch 결속을 확인해야 합니다.';
        final controller = _FaultController()
          ..info = _sameBootInfo()
          ..recoveryState = ServoFaultRecoveryState.blocked
          ..recoveryNote = note;
        controller.preparation = _actualPreparation(controller.info!);
        controller.sameBoot = _sameBootSnapshot(
          packet: example.$1 == 0
              ? 'status-completed'
              : 'restore-error-example',
          change: (data) {
            data.setUint8(2, example.$1);
            data.setUint8(3, 0);
            data.setUint8(28, 1);
            data.setUint8(29, 1);
          },
        );
        await _mount(tester, controller);
        expect(find.text(example.$2), findsOneWidget);
        expect(find.text(note), findsOneWidget);
        expect(
          find.textContaining(RegExp(r'ACTIVE\s*34335\s*·\s*phase\s*28')),
          findsOneWidget,
        );
        if (example.$1 != 0) {
          expect(
            find.text('요청 결과: ${controller.sameBoot!.reasonLabel}'),
            findsOneWidget,
          );
        }
        expect(find.text('P4 미완료 세션 종료 필요'), findsNothing);
        expect(find.text('FAULT 자동 복구 완료 · 재생 대기'), findsNothing);
        expect(controller.commands, isEmpty);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      },
    );
  }

  testWidgets(
    'stored OBSERVED rows keep independent SDO timestamps without becoming current healthy feedback',
    (tester) async {
      final firstObservation = BigInt.parse('18446744073709551000');
      final observed = _sameBootSnapshot(
        packet: 'observe-completed',
        change: (data) {
          for (var index = 0; index < 7; index++) {
            final offset = 56 + index * 16;
            final raw = switch (index) {
              0 => 2,
              2 => 0x0640,
              6 => 0xffffffff,
              _ => 0,
            };
            data.setUint32(offset, raw, Endian.little);
            data.setUint16(offset + 4, index == 5 ? 9 : 0, Endian.little);
            data.setUint8(offset + 6, index == 5 ? 0 : 1);
            data.setUint8(offset + 7, index == 0 ? 1 : 2);
            final time = firstObservation + BigInt.from(index * 7);
            data.setUint32(
              offset + 8,
              (time & BigInt.from(0xffffffff)).toInt(),
              Endian.little,
            );
            data.setUint32(offset + 12, (time >> 32).toInt(), Endian.little);
          }
        },
      );
      String? copied;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final controller = _FaultController()
        ..info = _sameBootInfo()
        ..status = _snapshot(statusword: 0x06b8, driveError: 0x5441, wkc: 3)
        ..recoveryState = ServoFaultRecoveryState.blocked
        ..sameBoot = observed
        ..sameBootReceivedAt = DateTime.now();
      await _mount(tester, controller);
      expect(find.text('동일 boot: OBSERVED · 관찰 완료, 복원 미완료'), findsOneWidget);
      expect(find.text('저장된 순차 관찰이며 현재 드라이브 상태를 보장하지 않습니다.'), findsOneWidget);
      expect(observed.proof, 0);
      expect(find.text('FAULT 자동 복구 완료 · 재생 대기'), findsNothing);
      final rows = find.descendant(
        of: _key('servo-sameboot-observations'),
        matching: find.byType(Text),
      );
      final contents = tester
          .widgetList<Text>(rows)
          .map((widget) => widget.data!)
          .toList();
      expect(contents, hasLength(7));
      for (var index = 0; index < 7; index++) {
        final value = observed.observations[index];
        final expectedTime = firstObservation + BigInt.from(index * 7);
        expect(
          contents[index],
          '${value.name}: ${value.value ?? 'unknown'} · valid ${index == 5 ? 0 : 1} · source ${index == 0 ? 1 : 2} · P4 $expectedTime us · error ${index == 5 ? 9 : 0}',
        );
        expect(expectedTime, isNot(observed.actionStartedUs));
      }
      final failedRead = observed.observations[5];
      expect(failedRead.valid, isFalse);
      expect(failedRead.raw, isNull);
      expect(failedRead.value, isNull);
      expect(failedRead.observedUs, firstObservation + BigInt.from(35));
      expect(contents.last, startsWith('6064: -1'));
      expect(find.text(servoDriveAlarmAction(0x5441)!), findsNothing);
      await _tap(tester, 'servo-fault-copy');
      expect(copied, contains('sameboot_stage: 3 / OBSERVED'));
      expect(copied, contains('sameboot_proof: 0'));
      expect(
        copied,
        contains(
          'sameboot_observations: stored sequential; device timestamp unavailable; current freshness unknown',
        ),
      );
      for (var index = 0; index < 7; index++) {
        final value = observed.observations[index];
        expect(
          copied,
          contains(
            'sameboot_${value.name}: valid=${value.valid} raw=${value.raw ?? 'unknown'} value=${value.value ?? 'unknown'} error=${value.error} source=${value.source} p4_us=${value.observedUs}',
          ),
        );
      }
      expect(copied, contains('drive_alarm_current: unknown'));
      expect(controller.commands, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  testWidgets(
    'same-boot record query is capability-gated and diagnostic only',
    (tester) async {
      final controller = _FaultController()
        ..info = _preparationInfo()
        ..recoveryState = ServoFaultRecoveryState.blocked;
      await _mount(tester, controller);
      expect(_key('servo-sameboot-refresh'), findsNothing);
      controller.info = _sameBootInfo();
      controller.notifyListeners();
      await tester.pump();
      expect(find.text('동일 boot 기록 조회'), findsOneWidget);
      expect(controller.commands, isEmpty);
      await _tap(tester, 'servo-sameboot-refresh');
      expect(controller.commands, ['refreshSameBoot']);
      expect(_key('servo-sameboot-stage'), findsOneWidget);
      expect(controller.recoveryState, ServoFaultRecoveryState.blocked);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  testWidgets(
    'explicit same-boot query on healthy IDLE displays history without a FAULT or recovery claim',
    (tester) async {
      final controller = _FaultController(state: 2)
        ..info = _sameBootInfo()
        ..status = _snapshot(state: 2, evidence: 7)
        ..recoveryState = ServoFaultRecoveryState.blocked
        ..recoveryNote = '저장된 복구 기록을 확인할 수 있습니다.';
      await _mount(tester, controller);
      expect(controller.commands, isEmpty);
      expect(find.text('P4 복구 기록 · 대기'), findsOneWidget);

      await _tap(tester, 'servo-sameboot-refresh');

      expect(controller.commands, ['refreshSameBoot']);
      expect(controller.status!.state, 2);
      expect(controller.sameBoot!.stage, 0);
      expect(find.text('P4 복구 기록 · 대기'), findsOneWidget);
      expect(
        find.text('현재 장치 상태는 대기입니다. 아래 내용은 저장된 복구 기록입니다.'),
        findsOneWidget,
      );
      expect(
        find.text('동일 boot: ${controller.sameBoot!.stageLabel}'),
        findsOneWidget,
      );
      expect(find.text('장치가 FAULT를 보고해 재생과 일반 초기화를 진행할 수 없습니다.'), findsNothing);
      expect(find.text('FAULT 자동 복구 보류'), findsNothing);
      expect(find.text('FAULT 자동 복구 완료 · 재생 대기'), findsNothing);
      expect(controller.faultRecoverySucceeded, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  testWidgets('same-boot query cannot overlap a stage or unresolved command', (
    tester,
  ) async {
    final controller = _FaultController()
      ..info = _sameBootInfo()
      ..recoveryState = ServoFaultRecoveryState.blocked
      ..sameBootLoading = true;
    await _mount(tester, controller);
    expect(
      tester.widget<OutlinedButton>(_key('servo-sameboot-refresh')).onPressed,
      isNull,
    );
    expect(
      tester.widget<OutlinedButton>(_key('servo-fault-copy')).onPressed,
      isNotNull,
    );
    controller.sameBootLoading = false;
    controller.unresolvedRequest = ServoUnresolvedRequest(
      requestId: 12,
      opcode: 0x57,
      boot: _boot,
      token: BigInt.two,
    );
    controller.notifyListeners();
    await tester.pump();
    expect(
      tester.widget<OutlinedButton>(_key('servo-sameboot-refresh')).onPressed,
      isNull,
    );
    controller.unresolvedRequest = null;
    controller.notifyListeners();
    await tester.pump();
    expect(
      tester.widget<OutlinedButton>(_key('servo-sameboot-refresh')).onPressed,
      isNotNull,
    );
    expect(controller.commands, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets(
    'same-boot diagnostic failure stays explicit instead of reporting recovery success',
    (tester) async {
      final controller = _FaultController()
        ..info = _sameBootInfo()
        ..recoveryState = ServoFaultRecoveryState.blocked
        ..failSameBootRefresh = true;
      await _mount(tester, controller);
      await _tap(tester, 'servo-sameboot-refresh');
      expect(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.textContaining('sameboot diagnostic failure'),
        ),
        findsOneWidget,
      );
      expect(find.text('FAULT 자동 복구 완료 · 재생 대기'), findsNothing);
      expect(controller.commands, ['refreshSameBoot']);
      expect(controller.faultRecoverySucceeded, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );
}
