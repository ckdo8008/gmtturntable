import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:GMTTurnTableBLE/ac_servo_controller.dart';
import 'package:GMTTurnTableBLE/ac_servo_discovery.dart';
import 'package:GMTTurnTableBLE/ac_servo_page.dart';
import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';
import 'package:GMTTurnTableBLE/controller_selection_page.dart';
import 'package:GMTTurnTableBLE/ble_permissions.dart';

class _GrantedPermissions extends BlePermissions {
  int requests = 0;

  @override
  Future<BlePermissionState> check({bool request = false}) async {
    if (request) requests++;
    return const BlePermissionState(BlePermissionStatus.granted);
  }
}

class _NamedDevice extends BluetoothDevice {
  _NamedDevice(super.remoteId) : super.fromId();

  @override
  String get platformName => AcServoDiscovery.deviceName;
}

ScanResult _target(String id, {int rssi = -62}) => ScanResult(
  device: _NamedDevice(id),
  advertisementData: AdvertisementData(
    advName: AcServoDiscovery.deviceName,
    txPowerLevel: null,
    appearance: null,
    connectable: true,
    manufacturerData: {},
    serviceData: {},
    serviceUuids: [],
  ),
  rssi: rssi,
  timeStamp: DateTime(2026),
);

class _ConnectionController extends AcServoController {
  final connections = <BluetoothDevice>[];
  int disconnections = 0;

  @override
  Future<void> connect(BluetoothDevice device) async {
    connections.add(device);
    connected = true;
    deviceName = device.platformName;
    deviceId = device.remoteId.str;
    phase = '준비 완료';
    notifyListeners();
  }

  @override
  Future<void> disconnect() async {
    disconnections++;
    connected = false;
    phase = '연결 대기';
    notifyListeners();
  }
}

ServoStatus snapshot({int state = 4}) => ServoStatus(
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
  controlword: 0,
  statusword: 0x40,
  driveError: 0,
  wkcWire: 3,
);

AcServoController controller({
  bool stale = false,
  int features = 0x7f,
  int minor = 2,
}) {
  return AcServoController()
    ..connected = true
    ..info = ServoInfo(
      major: 2,
      minor: minor,
      maxMessage: 220,
      boot: BigInt.one,
      features: features,
      motorLimitMrpm: 450000,
    )
    ..status = snapshot()
    ..statusReceivedAt = DateTime.now().subtract(
      stale ? const Duration(seconds: 10) : Duration.zero,
    )
    ..deviceName = 'Test Servo'
    ..deviceId = 'test-device'
    ..phase = '준비 완료';
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('selection opens only the chosen controller and remembers it', (
    tester,
  ) async {
    final opened = <MotorControllerType>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ControllerSelectionPage(
          pageBuilder: (type) {
            opened.add(type);
            return Scaffold(appBar: AppBar(title: Text(type.name)));
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    expect(find.text('기존 FOC 제어기'), findsOneWidget);
    expect(find.text('AC서보 제어기'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('controller-acServo')));
    await tester.pumpAndSettle();
    expect(opened, [MotorControllerType.acServo]);
    expect(
      (await SharedPreferences.getInstance()).getString('motorControllerType'),
      'acServo',
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('controller-foc')));
    await tester.pumpAndSettle();
    expect(opened.last, MotorControllerType.foc);
  });

  testWidgets(
    'disconnected servo page inherits FOC navigation, theme and footer',
    (tester) async {
      final c = AcServoController();
      final theme = ThemeData(useMaterial3: true, colorSchemeSeed: Colors.blue);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: AcServoPage(controller: c),
        ),
      );
      await tester.pump();
      expect(find.text('연결 대기'), findsOneWidget);
      expect(find.text('기본화면'), findsOneWidget);
      expect(find.text('설정화면'), findsOneWidget);
      expect(find.text('운전'), findsNothing);
      expect(find.text('장비 발견: NO'), findsOneWidget);
      expect(find.text('연결 가능(최근 10초): NO'), findsOneWidget);
      expect(find.byTooltip('스캔'), findsOneWidget);
      expect(
        Theme.of(
          tester.element(find.byKey(const ValueKey('servo-connect'))),
        ).colorScheme,
        theme.colorScheme,
      );
      expect(
        tester
            .widget<ElevatedButton>(find.byKey(const ValueKey('servo-stop')))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<ElevatedButton>(find.byKey(const ValueKey('servo-connect')))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<ElevatedButton>(
              find.byKey(const ValueKey('servo-preset-33')),
            )
            .onPressed,
        isNull,
      );
      expect(find.text('33.3 RPM'), findsOneWidget);
      expect(find.text('45 RPM'), findsOneWidget);
      expect(find.text('정지'), findsOneWidget);
      await tester.tap(find.text('설정화면'));
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('servo-preset-33')),
          matching: find.text('33.3 RPM'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('servo-preset-45')),
          matching: find.text('45 RPM'),
        ),
        findsOneWidget,
      );
      expect(find.text('정지'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );

  testWidgets(
    'stale RUNNING status hides current RPM and blocks start while STOP remains available',
    (tester) async {
      final c = controller(stale: true)..status = snapshot(state: 7);
      await tester.pumpWidget(MaterialApp(home: AcServoPage(controller: c)));
      await tester.pump();
      await tester.scrollUntilVisible(
        find.text('출력축 속도'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('RPM: —'), findsOneWidget);
      expect(find.textContaining('RPM: 5.0000'), findsNothing);
      await tester.tap(find.text('설정화면'));
      await tester.pump();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('servo-start')),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('servo-start')))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<ElevatedButton>(find.byKey(const ValueKey('servo-stop')))
            .onPressed,
        isNotNull,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );

  testWidgets(
    'unsupported custom START is disabled and inertia is marked unsupported',
    (tester) async {
      final c = controller(features: 0x3f, minor: 1);
      await tester.pumpWidget(MaterialApp(home: AcServoPage(controller: c)));
      await tester.tap(find.text('설정화면'));
      await tester.pump();
      await tester.scrollUntilVisible(
        find.text('부하 관성비'),
        350,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('장치 미지원'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('servo-start')),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('servo-start')))
            .onPressed,
        isNull,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );

  for (final size in [const Size(360, 800), const Size(800, 480)]) {
    testWidgets('servo tabs fit ${size.width} x ${size.height}', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = AcServoController();
      await tester.pumpWidget(MaterialApp(home: AcServoPage(controller: c)));
      for (final tab in ['설정화면', '기본화면']) {
        await tester.tap(find.text(tab));
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    });
  }

  testWidgets(
    'first discovered target is connected only when the FOC-style connect button is pressed',
    (tester) async {
      final discovery = AcServoDiscovery();
      final c = _ConnectionController();
      final permissions = _GrantedPermissions();
      await tester.pumpWidget(
        MaterialApp(
          home: AcServoPage(
            controller: c,
            permissions: permissions,
            discovery: discovery,
          ),
        ),
      );
      await tester.pump();
      final first = _target('AA:BB:CC:DD:EE:01');
      final second = _target('AA:BB:CC:DD:EE:02', rssi: -30);
      discovery.accept([first, second]);
      await tester.pump();
      expect(find.textContaining('장비 발견: YES'), findsOneWidget);
      expect(find.textContaining('RSSI -62 dBm'), findsOneWidget);
      expect(find.text('연결 가능(최근 10초): YES'), findsOneWidget);
      expect(find.textContaining('AA:BB:CC:DD:EE:01'), findsOneWidget);
      expect(find.textContaining('AA:BB:CC:DD:EE:02'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      expect(c.connections, isEmpty);
      expect(find.textContaining('검색 실패:'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('servo-connect')));
      await tester.pump();
      expect(c.connections, [first.device]);
      expect(find.text('연결 상태: CONNECTED'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('servo-disconnect')));
      await tester.pump();
      expect(c.disconnections, 1);
      expect(find.text('연결 상태: DISCONNECTED'), findsOneWidget);
      expect(discovery.found, isTrue);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
      discovery.dispose();
    },
  );

  testWidgets(
    'automatic discovery starts after two seconds without repeating permission requests',
    (tester) async {
      final permissions = _GrantedPermissions();
      final c = AcServoController();
      await tester.pumpWidget(
        MaterialApp(
          home: AcServoPage(controller: c, permissions: permissions),
        ),
      );
      await tester.pump();
      expect(permissions.requests, 1);
      await tester.pump(const Duration(milliseconds: 1900));
      expect(find.textContaining('검색 실패:'), findsNothing);
      await tester.pump(const Duration(milliseconds: 200));
      // Widget tests have no registered BLE platform. This failure confirms that
      // automatic discovery reached the native boundary without a search click.
      expect(find.textContaining('검색 실패:'), findsOneWidget);
      expect(permissions.requests, 1);
      await tester.pump(const Duration(seconds: 4));
      expect(permissions.requests, 1);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );

  testWidgets('manual FOC-style rescan clears the previous target', (
    tester,
  ) async {
    final discovery = AcServoDiscovery()
      ..accept([_target('AA:BB:CC:DD:EE:01')]);
    final c = AcServoController();
    await tester.pumpWidget(
      MaterialApp(
        home: AcServoPage(
          controller: c,
          permissions: _GrantedPermissions(),
          discovery: discovery,
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('장비 발견: YES'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('servo-scan')));
    await tester.pump();
    expect(discovery.found, isFalse);
    expect(find.text('장비 발견: NO'), findsOneWidget);
    expect(
      tester
          .widget<ElevatedButton>(find.byKey(const ValueKey('servo-connect')))
          .onPressed,
      isNull,
    );
    await tester.pumpWidget(const SizedBox());
    c.dispose();
    discovery.dispose();
  });
}
