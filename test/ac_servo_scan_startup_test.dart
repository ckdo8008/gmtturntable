import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
// Test the boundary used by the pinned FlutterBluePlus implementation.
// ignore: depend_on_referenced_packages
import 'package:flutter_blue_plus_platform_interface/flutter_blue_plus_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:GMTTurnTableBLE/ac_servo_controller.dart';
import 'package:GMTTurnTableBLE/ac_servo_page.dart';
import 'package:GMTTurnTableBLE/ble_adapter.dart';
import 'package:GMTTurnTableBLE/ble_permissions.dart';

/// Bluetooth is already on, but no native state-change event is emitted.
/// This reproduces the cold 2.1.0 adapter cache without using a real radio.
final class _AlreadyOnNative extends FlutterBluePlusPlatform {
  final adapterEvents = StreamController<BmBluetoothAdapterState>.broadcast();
  final turnOnEvents = StreamController<BmTurnOnResponse>.broadcast();
  final scanEvents = StreamController<BmScanResponse>.broadcast();
  int supportQueries = 0, stateQueries = 0, turnOnCalls = 0;
  int scanStarts = 0, scanStops = 0;

  @override
  Stream<BmBluetoothAdapterState> get onAdapterStateChanged =>
      adapterEvents.stream;

  @override
  Stream<BmTurnOnResponse> get onTurnOnResponse => turnOnEvents.stream;

  @override
  Stream<BmScanResponse> get onScanResponse => scanEvents.stream;

  @override
  Future<bool> isSupported(BmIsSupportedRequest request) async {
    supportQueries++;
    return true;
  }

  @override
  Future<BmBluetoothAdapterState> getAdapterState(
    BmBluetoothAdapterStateRequest request,
  ) async {
    stateQueries++;
    return BmBluetoothAdapterState(adapterState: BmAdapterStateEnum.on);
  }

  @override
  Future<bool> turnOn(BmTurnOnRequest request) async {
    turnOnCalls++;
    return false;
  }

  @override
  Future<bool> startScan(BmScanSettings request) async {
    scanStarts++;
    return true;
  }

  @override
  Future<bool> stopScan(BmStopScanRequest request) async {
    scanStops++;
    return true;
  }

  Future<void> dispose() async {
    await adapterEvents.close();
    await turnOnEvents.close();
    await scanEvents.close();
  }
}

class _GrantedPermissions extends BlePermissions {
  @override
  Future<BlePermissionState> check({bool request = false}) async =>
      const BlePermissionState(BlePermissionStatus.granted);
}

void main() {
  // FBP caches adapter state statically, so keep the cold scenario in one test.
  testWidgets(
    'already-on cold adapter is queried before the first automatic servo scan',
    (tester) async {
      final native = _AlreadyOnNative();
      FlutterBluePlusPlatform.instance = native;
      addTearDown(() async {
        await FlutterBluePlus.stopScan();
        await native.dispose();
      });

      expect(FlutterBluePlus.adapterStateNow, BluetoothAdapterState.unknown);
      expect(await FlutterBluePlus.isSupported, isTrue);
      expect(native.stateQueries, 0);
      expect(FlutterBluePlus.adapterStateNow, BluetoothAdapterState.unknown);

      // isSupported and a no-op turnOn do not seed FBP's cached state.
      await FlutterBluePlus.turnOn();
      // Settle FBP's response waiter without emitting an adapter state event.
      native.turnOnEvents.add(BmTurnOnResponse(userAccepted: true));
      await tester.pump();
      expect(native.turnOnCalls, 1);
      expect(native.stateQueries, 0);
      expect(FlutterBluePlus.adapterStateNow, BluetoothAdapterState.unknown);

      final controller = AcServoController();
      await tester.pumpWidget(
        MaterialApp(
          home: AcServoPage(
            controller: controller,
            permissions: _GrantedPermissions(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();

      // The real page must resolve the native state before checking the cache.
      expect(native.stateQueries, 1);
      expect(FlutterBluePlus.adapterStateNow, BluetoothAdapterState.on);
      expect(native.scanStarts, 1);
      expect(native.turnOnCalls, 1);
      expect(await readBleAdapterState(), BluetoothAdapterState.on);
      expect(native.stateQueries, 1);
      expect(find.textContaining('검색 실패:'), findsNothing);
      expect(find.textContaining('Bluetooth 준비 실패:'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await FlutterBluePlus.stopScan();
      await tester.pump();
      expect(native.scanStops, 1);
      controller.dispose();
    },
  );
}
