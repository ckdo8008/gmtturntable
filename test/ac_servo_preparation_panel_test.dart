import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:GMTTurnTableBLE/ac_servo_controller.dart';
import 'package:GMTTurnTableBLE/ac_servo_page.dart';
import 'package:GMTTurnTableBLE/ac_servo_preparation.dart';
import 'package:GMTTurnTableBLE/ac_servo_preparation_panel.dart';
import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';
import 'package:GMTTurnTableBLE/ble_permissions.dart';

ServoInfo _info({int features = 0x7fff}) => ServoInfo(
  major: 2,
  minor: 3,
  maxMessage: 220,
  boot: BigInt.one,
  features: features,
  motorLimitMrpm: 450000,
);

ServoStatus _status(int state) => ServoStatus(
  boot: BigInt.one,
  token: BigInt.one,
  state: state,
  owner: 1,
  evidence: state == 0 || state == 10 ? 0 : 7,
  session: BigInt.one,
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

ServoPreparationResult _result({
  int opcode = 0x52,
  int mode = 8,
  int? display,
  int modeValid = 7,
  int mappingCode = 0,
  int flags = 2,
  int journal = 2,
  int status = 0,
}) {
  final payload = Uint8List(36);
  final prefix = ByteData.sublistView(payload);
  prefix.setUint8(0, opcode == 0x55 ? 4 : 2);
  prefix.setUint8(1, 1);
  prefix.setUint16(2, 7, Endian.little);
  final data = ByteData.sublistView(payload, 12);
  data.setUint8(0, 1);
  data.setUint8(1, switch (opcode) {
    0x50 => 1,
    0x54 => 3,
    0x55 => 4,
    _ => 2,
  });
  data.setUint8(3, flags);
  data.setUint8(4, journal);
  data.setUint8(5, journal == 1 ? 28 : 13);
  data.setUint16(6, status, Endian.little);
  data.setUint32(8, 100, Endian.little);
  data.setInt8(12, mode);
  data.setInt8(13, mode);
  data.setInt8(14, display ?? mode);
  data.setUint8(15, modeValid);
  data.setUint8(16, mappingCode);
  return ServoPreparationResult.parse(
    ServoMessage(
      kind: status == 0 ? 2 : 3,
      opcode: opcode,
      requestId: 1,
      boot: BigInt.one,
      token: BigInt.one,
      status: status,
      payload: payload,
    ),
    info: _info(),
  );
}

class _Controller extends AcServoController {
  _Controller({int state = 2, int features = 0x7fff}) {
    connected = true;
    deviceId = 'preparation-test';
    info = _info(features: features);
    status = _status(state);
    statusReceivedAt = DateTime.now();
  }

  final commands = <String>[];
  bool protectedContext = false;
  bool preparationVerified = true;
  ServoPreparationResult? journal;
  Completer<void>? pendingInitialization;
  Object? initializationError;
  int inspectedMappingCode = 1;

  @override
  bool get statusFresh => connected;

  @override
  bool get preparedContextProtected => connected && protectedContext;

  @override
  bool get preparedContextVerified =>
      preparedContextProtected && preparationVerified;

  @override
  bool get canReadSettings =>
      canConfigure && !protectedContext && unresolvedRequest == null;

  @override
  ServoPreparationResult? get preparationStatus => journal;

  @override
  Future<void> initialize() async {
    commands.add('initialize');
    await pendingInitialization?.future;
    if (initializationError != null) throw initializationError!;
    status = _status(2);
    notifyListeners();
  }

  @override
  Future<void> recover() async {
    commands.add('recover');
    status = _status(2);
    notifyListeners();
  }

  @override
  Future<void> refreshPreparationStatus() async {
    commands.add('journal');
    journal = _result(opcode: 0x50, journal: 1);
    notifyListeners();
  }

  @override
  Future<ServoPreparationResult> readOperatingMode() async {
    commands.add('mode-read');
    modeStatus = _result();
    notifyListeners();
    return modeStatus!;
  }

  @override
  Future<ServoPreparationResult> setVelocityOperatingMode(int expected) async {
    commands.add('mode-pv3:$expected');
    modeStatus = _result(mode: 3);
    notifyListeners();
    return modeStatus!;
  }

  @override
  Future<ServoPreparationResult> inspectPdoMapping() async {
    commands.add('pdo-read');
    pdoStatus = _result(
      opcode: 0x54,
      mappingCode: inspectedMappingCode,
      flags: inspectedMappingCode == 1 ? 0x12 : 2,
    );
    notifyListeners();
    return pdoStatus!;
  }

  @override
  Future<ServoPreparationResult> applyLegacyPdoMapping() async {
    commands.add('pdo-apply');
    pdoStatus = _result(opcode: 0x54, flags: 0x0a);
    notifyListeners();
    return pdoStatus!;
  }

  @override
  Future<ServoPreparationResult> prepareForOperation() async {
    commands.add('prepare');
    preparationResult = _result(opcode: 0x55, mode: 3, flags: 0x2a);
    protectedContext = true;
    status = _status(4);
    notifyListeners();
    return preparationResult!;
  }

  @override
  Future<void> readAllParameters() async => commands.add('settings-read');

  @override
  Future<void> startProductRpm(double rpm) async =>
      commands.add('product-start:$rpm');
}

class _GrantedPermissions extends BlePermissions {
  @override
  Future<BlePermissionState> check({bool request = false}) async =>
      const BlePermissionState(BlePermissionStatus.granted);
}

Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _mount(WidgetTester tester, _Controller controller) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: AcServoPreparationPanel(controller: controller),
        ),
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

bool _enabled(WidgetTester tester, String key) =>
    tester.widget<OutlinedButton>(_key(key)).onPressed != null;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'opening non-driving steps sends nothing and explicit init does not read or start',
    (tester) async {
      final c = _Controller(state: 0);
      await _mount(tester, c);
      expect(c.commands, isEmpty);
      expect(c.automaticFaultRecovery, isFalse);
      expect(c.automaticStopInitialization, isFalse);
      expect(_enabled(tester, 'servo-initialize'), isTrue);
      await _tap(tester, 'servo-initialize');
      expect(c.commands, ['initialize']);
      expect(c.status!.state, 2);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );

  testWidgets('FAULT initialization requires advertised bit14', (tester) async {
    final c = _Controller(state: 10, features: 0x3fff);
    await _mount(tester, c);
    expect(_enabled(tester, 'servo-initialize'), isFalse);
    expect(find.text('이 펌웨어는 FAULT에서 명시적 초기화를 지원하지 않습니다.'), findsOneWidget);
    c.info = _info();
    c.notifyListeners();
    await tester.pump();
    expect(_enabled(tester, 'servo-initialize'), isTrue);
    await _tap(tester, 'servo-initialize');
    expect(c.commands, ['initialize']);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });

  testWidgets(
    'explicit mode PDO settings and prepare actions preserve order and protect the prepared context',
    (tester) async {
      final c = _Controller();
      await _mount(tester, c);
      expect(_enabled(tester, 'servo-mode-pv3'), isFalse);
      expect(_enabled(tester, 'servo-pdo-apply'), isFalse);
      expect(_enabled(tester, 'servo-prepare-off'), isFalse);
      await _tap(tester, 'servo-mode-read');
      expect(find.text('운전 모드: 6060 8 / 6061 8'), findsOneWidget);
      await _tap(tester, 'servo-mode-pv3');
      expect(_enabled(tester, 'servo-mode-pv3'), isFalse);
      await _tap(tester, 'servo-pdo-read');
      await _tap(tester, 'servo-pdo-apply');
      await _tap(tester, 'servo-preparation-read-settings');
      await _tap(tester, 'servo-prepare-off');
      expect(c.commands, [
        'mode-read',
        'mode-pv3:8',
        'pdo-read',
        'pdo-apply',
        'settings-read',
        'prepare',
      ]);
      expect(_key('servo-prepared-context'), findsOneWidget);
      for (final key in [
        'servo-mode-read',
        'servo-mode-pv3',
        'servo-pdo-read',
        'servo-pdo-apply',
        'servo-preparation-read-settings',
        'servo-prepare-off',
      ]) {
        expect(_enabled(tester, key), isFalse);
      }
      c.notifyListeners();
      await tester.pump();
      expect(c.commands.last, 'prepare');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );

  testWidgets(
    'unsupported mapping and invalid mode values never enable a write or prepare',
    (tester) async {
      final c = _Controller()
        ..modeStatus = _result(mode: 3, display: 8)
        ..inspectedMappingCode = 2;
      await _mount(tester, c);
      expect(_enabled(tester, 'servo-mode-pv3'), isFalse);
      await _tap(tester, 'servo-pdo-read');
      expect(find.text('PDO: 지원하지 않는 구성 · 중단'), findsOneWidget);
      expect(_enabled(tester, 'servo-pdo-apply'), isFalse);
      expect(_enabled(tester, 'servo-prepare-off'), isFalse);
      c.modeStatus = _result(modeValid: 0);
      c.notifyListeners();
      await tester.pump();
      expect(find.text('운전 모드: 6060 미확인 / 6061 미확인'), findsOneWidget);
      expect(_enabled(tester, 'servo-mode-pv3'), isFalse);
      expect(c.commands, ['pdo-read']);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );

  testWidgets(
    'failure metadata with apparently ready values never enables the next preparation step',
    (tester) async {
      final c = _Controller()
        ..modeStatus = _result(mode: 3, status: 16)
        ..pdoStatus = _result(opcode: 0x54, flags: 0x0a);
      await _mount(tester, c);
      expect(_enabled(tester, 'servo-prepare-off'), isFalse);
      expect(find.textContaining('최근 요청 실패 · 오류 16 · 6060'), findsOneWidget);
      c.modeStatus = _result(mode: 3);
      c.pdoStatus = _result(opcode: 0x54, flags: 0x0a, status: 16);
      c.notifyListeners();
      await tester.pump();
      expect(_enabled(tester, 'servo-prepare-off'), isFalse);
      expect(find.text('PDO: 최근 요청 실패 · 오류 16 · 코드 0'), findsOneWidget);
      expect(c.commands, isEmpty);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );

  testWidgets(
    'recover requires an observed ACTIVE and does not chain initialization or motion',
    (tester) async {
      final c = _Controller(state: 10);
      await _mount(tester, c);
      expect(_enabled(tester, 'servo-recover'), isFalse);
      await _tap(tester, 'servo-preparation-status');
      expect(_enabled(tester, 'servo-recover'), isTrue);
      await _tap(tester, 'servo-recover');
      expect(c.commands, ['journal', 'recover']);
      expect(c.status!.state, 2);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );

  testWidgets(
    'pending action prevents overlap and failure remains visible without automatic retry',
    (tester) async {
      final pending = Completer<void>();
      final c = _Controller(state: 0)
        ..pendingInitialization = pending
        ..initializationError = StateError('초기화 실패 · 복구 완료 여부 별도 확인');
      await _mount(tester, c);
      await tester.tap(_key('servo-initialize'));
      await tester.pump();
      expect(_key('servo-preparation-progress'), findsOneWidget);
      expect(_enabled(tester, 'servo-initialize'), isFalse);
      expect(_enabled(tester, 'servo-preparation-status'), isFalse);
      pending.complete();
      await tester.pumpAndSettle();
      expect(find.textContaining('초기화 실패 · 복구 완료 여부 별도 확인'), findsOneWidget);
      c.notifyListeners();
      await tester.pump();
      expect(c.commands, ['initialize']);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );

  testWidgets(
    'settings page opens without SDO and keeps prepared settings locked until explicit play request',
    (tester) async {
      final c = _Controller(state: 4)..protectedContext = true;
      await tester.pumpWidget(
        MaterialApp(
          home: AcServoPage(controller: c, permissions: _GrantedPermissions()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('설정화면'));
      await tester.pumpAndSettle();
      expect(c.commands, isEmpty);
      expect(_key('servo-preparation-read-settings'), findsNothing);
      await tester.scrollUntilVisible(
        _key('servo-tuning-read'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        tester.widget<OutlinedButton>(_key('servo-tuning-read')).onPressed,
        isNull,
      );
      await tester.scrollUntilVisible(
        _key('servo-start'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await _tap(tester, 'servo-start');
      expect(c.commands, ['product-start:5.0']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );

  testWidgets(
    'failed preparation keeps settings locked without claiming ready or enabling START',
    (tester) async {
      final c = _Controller(state: 4)
        ..protectedContext = true
        ..preparationVerified = false
        ..preparationResult = _result(opcode: 0x55, flags: 2, status: 13);
      await tester.pumpWidget(
        MaterialApp(
          home: AcServoPage(controller: c, permissions: _GrantedPermissions()),
        ),
      );
      await tester.pumpAndSettle();
      expect(_key('servo-initialize'), findsNothing);
      expect(find.textContaining('운전 준비 완료 · 재생 대기.'), findsNothing);
      expect(
        tester.widget<ElevatedButton>(_key('servo-preset-33')).onPressed,
        isNull,
      );
      expect(
        tester.widget<ElevatedButton>(_key('servo-preset-45')).onPressed,
        isNull,
      );
      expect(_key('servo-preparation-read-settings'), findsNothing);
      expect(_key('servo-prepare-off'), findsNothing);
      expect(c.commands, isEmpty);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );

  testWidgets(
    'legacy firmware keeps explicit initialization without exposing unsupported preparation writes',
    (tester) async {
      final c = _Controller(state: 0, features: 0x7f);
      await _mount(tester, c);
      expect(_enabled(tester, 'servo-initialize'), isTrue);
      expect(_key('servo-mode-read'), findsNothing);
      expect(_key('servo-pdo-apply'), findsNothing);
      expect(_key('servo-prepare-off'), findsNothing);
      expect(c.commands, isEmpty);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );
}
