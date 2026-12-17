import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:GMTTurnTableBLE/ac_servo_discovery.dart';

class _NamedDevice extends BluetoothDevice {
  _NamedDevice(super.remoteId, this.platformName) : super.fromId();

  @override
  final String platformName;
}

ScanResult _scanResult({
  String id = 'AA:BB:CC:DD:EE:01',
  String advertisedName = AcServoDiscovery.deviceName,
  String platformName = '',
  int rssi = -65,
}) => ScanResult(
  device: _NamedDevice(id, platformName),
  advertisementData: AdvertisementData(
    advName: advertisedName,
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

void main() {
  test(
    'exact advertised name selects a device without requiring advertised service UUIDs',
    () {
      final discovery = AcServoDiscovery();
      final target = _scanResult();

      expect(discovery.found, isFalse);
      expect(discovery.reachableNow, isFalse);
      expect(discovery.accept([target]), isTrue);
      expect(discovery.found, isTrue);
      expect(discovery.result, same(target));
      expect(discovery.device, same(target.device));
      expect(discovery.rssi, -65);
      discovery.dispose();
    },
  );

  test(
    'other names, prefixes, suffixes and case variations are not targets',
    () {
      final discovery = AcServoDiscovery();

      for (final name in [
        '',
        'FOC_TURNTABLE',
        'ECAT_TURNTABLE',
        'ECAT_TURNTABL_2',
        'ecat_turntabl',
      ]) {
        expect(discovery.accept([_scanResult(advertisedName: name)]), isFalse);
      }
      expect(discovery.found, isFalse);
      expect(discovery.device, isNull);
      discovery.dispose();
    },
  );

  test('cached platform name is used only when advertised name is empty', () {
    final discovery = AcServoDiscovery();

    expect(
      discovery.accept([
        _scanResult(
          advertisedName: 'OTHER',
          platformName: AcServoDiscovery.deviceName,
        ),
      ]),
      isFalse,
    );
    expect(
      discovery.accept([
        _scanResult(
          advertisedName: '',
          platformName: AcServoDiscovery.deviceName,
        ),
      ]),
      isTrue,
    );
    discovery.dispose();
  });

  test('first target stays selected until manual rescan resets discovery', () {
    final discovery = AcServoDiscovery();
    final first = _scanResult(id: 'AA:BB:CC:DD:EE:01');
    final second = _scanResult(id: 'AA:BB:CC:DD:EE:02', rssi: -30);

    expect(
      discovery.accept([_scanResult(advertisedName: 'OTHER'), first, second]),
      isTrue,
    );
    expect(discovery.device, same(first.device));
    expect(discovery.accept([second]), isFalse);
    expect(discovery.device, same(first.device));
    discovery.reset();
    expect(discovery.found, isFalse);
    expect(discovery.device, isNull);
    expect(discovery.rssi, isNull);
    expect(discovery.lastSeen, isNull);
    expect(discovery.accept([second]), isTrue);
    expect(discovery.device, same(second.device));
    discovery.dispose();
  });

  test(
    'reachability expires after ten seconds while discovery remains available for Connect',
    () {
      var now = DateTime(2026, 12, 15, 10);
      final discovery = AcServoDiscovery(now: () => now);
      final firstSeen = now;

      discovery.accept([_scanResult()]);
      expect(discovery.lastSeen, firstSeen);
      now = now.add(const Duration(seconds: 10));
      expect(discovery.reachableNow, isTrue);
      now = now.add(const Duration(microseconds: 1));
      expect(discovery.reachableNow, isFalse);
      expect(discovery.found, isTrue);
      expect(discovery.device, isNotNull);
      discovery.dispose();
    },
  );

  test(
    'new advertisement from selected target refreshes RSSI and last seen',
    () {
      var now = DateTime(2026, 12, 15, 10);
      final discovery = AcServoDiscovery(now: () => now);
      var notifications = 0;
      discovery.addListener(() => notifications++);

      discovery.accept([_scanResult()]);
      now = now.add(const Duration(seconds: 12));
      expect(discovery.reachableNow, isFalse);
      expect(discovery.accept([_scanResult(rssi: -42)]), isTrue);
      expect(discovery.reachableNow, isTrue);
      expect(discovery.rssi, -42);
      expect(discovery.lastSeen, now);
      discovery.reset();
      expect(notifications, 3);
      discovery.dispose();
    },
  );
}
