import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:GMTTurnTableBLE/ble_permissions.dart';

class _PermissionPlatform implements BlePermissionPlatform {
  bool android = true;
  int sdk = 31;
  final statuses = <Permission, PermissionStatus>{};
  Map<Permission, PermissionStatus> requestResult = {};
  final checked = <Permission>[];
  final requests = <List<Permission>>[];
  int sdkReads = 0;
  int locationReads = 0;
  int appSettingsOpens = 0;
  int locationSettingsOpens = 0;
  ServiceStatus locationStatus = ServiceStatus.enabled;
  bool settingsResult = true;
  Exception? sdkError;
  Exception? permissionError;

  @override
  bool get isAndroid => android;

  @override
  Future<int> get androidSdkInt async {
    sdkReads++;
    if (sdkError != null) throw sdkError!;
    return sdk;
  }

  @override
  Future<PermissionStatus> status(Permission permission) async {
    checked.add(permission);
    if (permissionError != null) throw permissionError!;
    return statuses[permission] ?? PermissionStatus.granted;
  }

  @override
  Future<Map<Permission, PermissionStatus>> request(
    List<Permission> permissions,
  ) async {
    requests.add(List.of(permissions));
    return requestResult;
  }

  @override
  Future<ServiceStatus> get locationServiceStatus async {
    locationReads++;
    return locationStatus;
  }

  @override
  Future<bool> openAppSettings() async {
    appSettingsOpens++;
    return settingsResult;
  }

  @override
  Future<bool> openLocationSettings() async {
    locationSettingsOpens++;
    return settingsResult;
  }
}

void main() {
  group('Android 12+ nearby devices permissions', () {
    test(
      'checks scan and connect without requiring location permission or service',
      () async {
        final platform = _PermissionPlatform()
          ..statuses[Permission.locationWhenInUse] = PermissionStatus.denied
          ..locationStatus = ServiceStatus.disabled;
        final result = await BlePermissions(platform: platform).check();

        expect(result.status, BlePermissionStatus.granted);
        expect(result.granted, isTrue);
        expect(result.requiresLocationService, isFalse);
        expect(
          platform.checked,
          unorderedEquals([
            Permission.bluetoothScan,
            Permission.bluetoothConnect,
          ]),
        );
        expect(platform.requests, isEmpty);
        expect(platform.locationReads, 0);
      },
    );

    for (final permission in [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
    ]) {
      test('blocks BLE when $permission alone is denied', () async {
        final platform = _PermissionPlatform()
          ..statuses[permission] = PermissionStatus.denied;
        final result = await BlePermissions(platform: platform).check();

        expect(result.status, BlePermissionStatus.denied);
        expect(result.granted, isFalse);
        expect(result.needsAppSettings, isFalse);
        expect(result.needsLocationSettings, isFalse);
        expect(result.message, isNotEmpty);
        expect(platform.requests, isEmpty);
      });
    }

    test(
      'requests only a denied permission and preserves an existing grant',
      () async {
        final platform = _PermissionPlatform()
          ..statuses[Permission.bluetoothConnect] = PermissionStatus.denied
          ..requestResult = {
            Permission.bluetoothConnect: PermissionStatus.granted,
          };
        final result = await BlePermissions(
          platform: platform,
        ).check(request: true);

        expect(result.granted, isTrue);
        expect(platform.requests, [
          [Permission.bluetoothConnect],
        ]);
        expect(platform.locationReads, 0);
      },
    );

    test(
      'requests both nearby permissions together when both are missing',
      () async {
        final platform = _PermissionPlatform()
          ..statuses[Permission.bluetoothScan] = PermissionStatus.denied
          ..statuses[Permission.bluetoothConnect] = PermissionStatus.denied
          ..requestResult = {
            Permission.bluetoothScan: PermissionStatus.granted,
            Permission.bluetoothConnect: PermissionStatus.granted,
          };
        final result = await BlePermissions(
          platform: platform,
        ).check(request: true);

        expect(result.granted, isTrue);
        expect(platform.requests, hasLength(1));
        expect(
          platform.requests.single,
          unorderedEquals([
            Permission.bluetoothScan,
            Permission.bluetoothConnect,
          ]),
        );
      },
    );

    test('a partial grant cannot authorize a BLE scan or connection', () async {
      final platform = _PermissionPlatform()
        ..statuses[Permission.bluetoothScan] = PermissionStatus.denied
        ..statuses[Permission.bluetoothConnect] = PermissionStatus.denied
        ..requestResult = {
          Permission.bluetoothScan: PermissionStatus.granted,
          Permission.bluetoothConnect: PermissionStatus.denied,
        };
      final result = await BlePermissions(
        platform: platform,
      ).check(request: true);

      expect(result.status, BlePermissionStatus.denied);
      expect(result.granted, isFalse);
    });

    test(
      'a missing request result remains denied rather than assuming a grant',
      () async {
        final platform = _PermissionPlatform()
          ..statuses[Permission.bluetoothScan] = PermissionStatus.denied;
        final result = await BlePermissions(
          platform: platform,
        ).check(request: true);

        expect(result.status, BlePermissionStatus.denied);
        expect(result.granted, isFalse);
        expect(platform.requests.single, [Permission.bluetoothScan]);
      },
    );

    test('permanent denial offers settings without requesting again', () async {
      final platform = _PermissionPlatform()
        ..statuses[Permission.bluetoothScan] =
            PermissionStatus.permanentlyDenied;
      final result = await BlePermissions(
        platform: platform,
      ).check(request: true);

      expect(result.status, BlePermissionStatus.permanentlyDenied);
      expect(result.needsAppSettings, isTrue);
      expect(result.needsLocationSettings, isFalse);
      expect(result.granted, isFalse);
      expect(platform.requests, isEmpty);
    });

    test(
      'restricted permission blocks access without requesting again',
      () async {
        final platform = _PermissionPlatform()
          ..statuses[Permission.bluetoothConnect] = PermissionStatus.restricted;
        final result = await BlePermissions(
          platform: platform,
        ).check(request: true);

        expect(result.status, BlePermissionStatus.restricted);
        expect(result.granted, isFalse);
        expect(result.message, isNotEmpty);
        expect(platform.requests, isEmpty);
      },
    );

    test(
      'permanent denial returned by the request is exposed immediately',
      () async {
        final platform = _PermissionPlatform()
          ..statuses[Permission.bluetoothConnect] = PermissionStatus.denied
          ..requestResult = {
            Permission.bluetoothConnect: PermissionStatus.permanentlyDenied,
          };
        final result = await BlePermissions(
          platform: platform,
        ).check(request: true);

        expect(result.status, BlePermissionStatus.permanentlyDenied);
        expect(result.needsAppSettings, isTrue);
        expect(result.granted, isFalse);
      },
    );

    test(
      'already granted permissions do not produce another system request',
      () async {
        final platform = _PermissionPlatform();
        final result = await BlePermissions(
          platform: platform,
        ).check(request: true);

        expect(result.granted, isTrue);
        expect(platform.requests, isEmpty);
      },
    );
  });

  group('Android 6 through 11 location requirements', () {
    for (final sdk in [23, 29, 30]) {
      test(
        'SDK $sdk checks location permission and location service only',
        () async {
          final platform = _PermissionPlatform()..sdk = sdk;
          final result = await BlePermissions(platform: platform).check();

          expect(result.granted, isTrue);
          expect(result.requiresLocationService, isTrue);
          expect(platform.checked, [Permission.locationWhenInUse]);
          expect(platform.locationReads, 1);
          expect(platform.requests, isEmpty);
        },
      );
    }

    test('requests legacy location before allowing BLE use', () async {
      final platform = _PermissionPlatform()
        ..sdk = 30
        ..statuses[Permission.locationWhenInUse] = PermissionStatus.denied
        ..requestResult = {
          Permission.locationWhenInUse: PermissionStatus.granted,
        };
      final result = await BlePermissions(
        platform: platform,
      ).check(request: true);

      expect(result.granted, isTrue);
      expect(platform.requests, [
        [Permission.locationWhenInUse],
      ]);
      expect(platform.locationReads, 1);
    });

    test(
      'disabled location service requires system location settings',
      () async {
        final platform = _PermissionPlatform()
          ..sdk = 30
          ..locationStatus = ServiceStatus.disabled;
        final result = await BlePermissions(platform: platform).check();

        expect(result.status, BlePermissionStatus.locationServiceDisabled);
        expect(result.granted, isFalse);
        expect(result.needsLocationSettings, isTrue);
        expect(result.needsAppSettings, isFalse);
        expect(result.message, isNotEmpty);
      },
    );

    test(
      'denied location is reported without treating nearby grants as sufficient',
      () async {
        final platform = _PermissionPlatform()
          ..sdk = 30
          ..statuses[Permission.locationWhenInUse] = PermissionStatus.denied;
        final result = await BlePermissions(platform: platform).check();

        expect(result.status, BlePermissionStatus.denied);
        expect(result.granted, isFalse);
        expect(platform.checked, [Permission.locationWhenInUse]);
        expect(platform.requests, isEmpty);
      },
    );
  });

  test('Android below API 23 requires no runtime permission request', () async {
    final platform = _PermissionPlatform()..sdk = 22;
    final result = await BlePermissions(
      platform: platform,
    ).check(request: true);

    expect(result.granted, isTrue);
    expect(platform.checked, isEmpty);
    expect(platform.requests, isEmpty);
    expect(platform.locationReads, 0);
  });

  test(
    'non-Android does not read Android SDK or invoke Android permission APIs',
    () async {
      final platform = _PermissionPlatform()..android = false;
      final result = await BlePermissions(
        platform: platform,
      ).check(request: true);

      expect(result.granted, isTrue);
      expect(platform.sdkReads, 0);
      expect(platform.checked, isEmpty);
      expect(platform.requests, isEmpty);
      expect(platform.locationReads, 0);
    },
  );

  test(
    'SDK lookup failure propagates instead of silently granting access',
    () async {
      final platform = _PermissionPlatform()
        ..sdkError = const FormatException('SDK unavailable');

      await expectLater(
        BlePermissions(platform: platform).check(),
        throwsA(isA<FormatException>()),
      );
      expect(platform.requests, isEmpty);
    },
  );

  test(
    'permission check failure propagates instead of silently granting access',
    () async {
      final platform = _PermissionPlatform()
        ..permissionError = const FormatException('permission check failed');

      await expectLater(
        BlePermissions(platform: platform).check(),
        throwsA(isA<FormatException>()),
      );
      expect(platform.requests, isEmpty);
    },
  );

  test(
    'settings actions forward their result to the platform gateway',
    () async {
      final platform = _PermissionPlatform();
      final permissions = BlePermissions(platform: platform);

      expect(await permissions.openAppSettings(), isTrue);
      platform.settingsResult = false;
      expect(await permissions.openLocationSettings(), isFalse);
      expect(platform.appSettingsOpens, 1);
      expect(platform.locationSettingsOpens, 1);
    },
  );
}
