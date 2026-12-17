import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:GMTTurnTableBLE/ac_servo_controller.dart';
import 'package:GMTTurnTableBLE/ac_servo_page.dart';
import 'package:GMTTurnTableBLE/ble_permissions.dart';

class _Permissions extends BlePermissions {
  _Permissions(this.state);

  BlePermissionState state;
  Completer<BlePermissionState>? requestResult;
  int requests = 0, appSettings = 0, locationSettings = 0;

  @override
  Future<BlePermissionState> check({bool request = false}) async {
    if (request) {
      requests++;
      final pending = requestResult;
      if (pending != null) state = await pending.future;
    }
    return state;
  }

  @override
  Future<bool> openAppSettings() async {
    appSettings++;
    return true;
  }

  @override
  Future<bool> openLocationSettings() async {
    locationSettings++;
    return true;
  }
}

Future<AcServoController> _open(
  WidgetTester tester,
  _Permissions permissions,
) async {
  final c = AcServoController();
  await tester.pumpWidget(
    MaterialApp(
      home: AcServoPage(controller: c, permissions: permissions),
    ),
  );
  await tester.pump();
  return c;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await Scrollable.ensureVisible(tester.element(finder), alignment: 0.3);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
}

void main() {
  testWidgets(
    'denied nearby permission requests access and prevents BLE scan',
    (tester) async {
      final permissions = _Permissions(
        const BlePermissionState(BlePermissionStatus.denied),
      );
      final c = await _open(tester, permissions);
      expect(find.textContaining('근처 기기 권한을 허용'), findsOneWidget);
      expect(permissions.requests, 1);
      await _tap(tester, find.byKey(const ValueKey('servo-scan')));
      expect(permissions.requests, 2);
      expect(find.byTooltip('스캔'), findsOneWidget);
      expect(find.byTooltip('스캔 중지'), findsNothing);
      expect(find.textContaining('검색 실패:'), findsNothing);
      expect(
        find.byKey(const ValueKey('ble-request-permission')),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 6));
      expect(permissions.requests, 2);
      expect(find.textContaining('검색 실패:'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );

  testWidgets(
    'permanent denial opens app settings and refreshes permission on resume',
    (tester) async {
      final permissions = _Permissions(
        const BlePermissionState(BlePermissionStatus.permanentlyDenied),
      );
      final c = await _open(tester, permissions);
      expect(
        find.byKey(const ValueKey('ble-request-permission')),
        findsNothing,
      );
      await _tap(tester, find.byKey(const ValueKey('ble-app-settings')));
      expect(permissions.appSettings, 1);
      expect(permissions.requests, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      permissions.state = const BlePermissionState(BlePermissionStatus.granted);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.byKey(const ValueKey('ble-app-settings')), findsNothing);
      expect(
        find.byKey(const ValueKey('ble-request-permission')),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );

  testWidgets('legacy location service denial offers location settings', (
    tester,
  ) async {
    final permissions = _Permissions(
      const BlePermissionState(
        BlePermissionStatus.locationServiceDisabled,
        requiresLocationService: true,
      ),
    );
    final c = await _open(tester, permissions);
    expect(find.byKey(const ValueKey('ble-app-settings')), findsNothing);
    await _tap(tester, find.byKey(const ValueKey('ble-location-settings')));
    expect(permissions.locationSettings, 1);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });

  testWidgets(
    'granting permission while obscured keeps the scan action until resume',
    (tester) async {
      final permissions = _Permissions(
        const BlePermissionState(BlePermissionStatus.denied),
      );
      final c = await _open(tester, permissions);
      permissions.requestResult = Completer<BlePermissionState>();
      await _tap(tester, find.byKey(const ValueKey('servo-scan')));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      permissions.requestResult!.complete(
        const BlePermissionState(BlePermissionStatus.granted),
      );
      await tester.pump();
      expect(find.byTooltip('스캔 중지'), findsOneWidget);
      expect(find.textContaining('검색 실패:'), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      // Widget tests have no registered BLE platform. Reaching this error proves
      // that the preserved user action continued after resume, without hardware.
      expect(find.textContaining('검색 실패:'), findsOneWidget);
      expect(permissions.requests, 2);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );
}
