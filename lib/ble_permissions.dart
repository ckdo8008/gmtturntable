import 'dart:io';

import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

enum BlePermissionStatus {
  granted,
  denied,
  permanentlyDenied,
  restricted,
  locationServiceDisabled,
}

class BlePermissionState {
  const BlePermissionState(this.status, {this.requiresLocationService = false});

  final BlePermissionStatus status;
  final bool requiresLocationService;
  bool get granted => status == BlePermissionStatus.granted;
  bool get needsAppSettings =>
      status == BlePermissionStatus.permanentlyDenied ||
      status == BlePermissionStatus.restricted;
  bool get needsLocationSettings =>
      status == BlePermissionStatus.locationServiceDisabled;

  String get message => switch (status) {
    BlePermissionStatus.granted => 'BLE 사용에 필요한 권한이 허용되었습니다.',
    BlePermissionStatus.denied =>
      requiresLocationService
          ? 'BLE 검색을 위해 위치 권한을 허용하세요.'
          : 'BLE 검색과 연결을 위해 근처 기기 권한을 허용하세요.',
    BlePermissionStatus.permanentlyDenied =>
      '권한 요청이 차단되어 있습니다. 앱 설정의 권한에서 '
          '${requiresLocationService ? '위치' : '근처 기기'} 권한을 허용하세요.',
    BlePermissionStatus.restricted => '기기 정책으로 BLE 권한이 제한되어 있습니다. 앱 설정을 확인하세요.',
    BlePermissionStatus.locationServiceDisabled =>
      '이 Android 버전에서는 BLE 검색에 위치 서비스가 필요합니다. 기기의 위치 기능을 켜세요.',
  };
}

abstract interface class BlePermissionPlatform {
  bool get isAndroid;
  Future<int> get androidSdkInt;
  Future<PermissionStatus> status(Permission permission);
  Future<Map<Permission, PermissionStatus>> request(
    List<Permission> permissions,
  );
  Future<ServiceStatus> get locationServiceStatus;
  Future<bool> openAppSettings();
  Future<bool> openLocationSettings();
}

class AndroidBlePermissionPlatform implements BlePermissionPlatform {
  static const _channel = MethodChannel(
    'com.rinuc.gmtturntable/ble_permissions',
  );

  @override
  bool get isAndroid => Platform.isAndroid;

  @override
  Future<int> get androidSdkInt async {
    final sdk = await _channel.invokeMethod<int>('androidSdkInt');
    if (sdk == null || sdk < 1) {
      throw StateError('Android 버전을 확인할 수 없습니다.');
    }
    return sdk;
  }

  @override
  Future<PermissionStatus> status(Permission permission) => permission.status;

  @override
  Future<Map<Permission, PermissionStatus>> request(
    List<Permission> permissions,
  ) => permissions.request();

  @override
  Future<ServiceStatus> get locationServiceStatus =>
      Permission.locationWhenInUse.serviceStatus;

  @override
  Future<bool> openAppSettings() => _openBleAppSettings();

  @override
  Future<bool> openLocationSettings() async =>
      await _channel.invokeMethod<bool>('openLocationSettings') ?? false;
}

// Avoid resolving the platform method recursively instead of the plugin helper.
Future<bool> _openBleAppSettings() => openAppSettings();

/// Checks exactly the runtime permissions required by the Android version.
/// A permission dialog returning successfully does not imply permission granted.
class BlePermissions {
  BlePermissions({BlePermissionPlatform? platform})
    : _platform = platform ?? AndroidBlePermissionPlatform();

  final BlePermissionPlatform _platform;

  Future<BlePermissionState> check({bool request = false}) async {
    if (!_platform.isAndroid) {
      return const BlePermissionState(BlePermissionStatus.granted);
    }
    final sdk = await _platform.androidSdkInt;
    if (sdk < 23) {
      return const BlePermissionState(BlePermissionStatus.granted);
    }
    final legacy = sdk < 31;
    final required = legacy
        ? [Permission.locationWhenInUse]
        : [Permission.bluetoothScan, Permission.bluetoothConnect];
    final statuses = <Permission, PermissionStatus>{};
    for (final permission in required) {
      statuses[permission] = await _platform.status(permission);
    }
    final blocked = statuses.values.any(
      (status) => status.isPermanentlyDenied || status.isRestricted,
    );
    if (request && !blocked) {
      final missing = required
          .where((permission) => !statuses[permission]!.isGranted)
          .toList();
      if (missing.isNotEmpty) {
        final result = await _platform.request(missing);
        for (final permission in missing) {
          statuses[permission] = result[permission] ?? PermissionStatus.denied;
        }
      }
    }
    BlePermissionState state(BlePermissionStatus status) =>
        BlePermissionState(status, requiresLocationService: legacy);
    if (statuses.values.any((status) => status.isRestricted)) {
      return state(BlePermissionStatus.restricted);
    }
    if (statuses.values.any((status) => status.isPermanentlyDenied)) {
      return state(BlePermissionStatus.permanentlyDenied);
    }
    if (statuses.values.any((status) => !status.isGranted)) {
      return state(BlePermissionStatus.denied);
    }
    if (legacy &&
        await _platform.locationServiceStatus != ServiceStatus.enabled) {
      return state(BlePermissionStatus.locationServiceDisabled);
    }
    return state(BlePermissionStatus.granted);
  }

  Future<bool> openAppSettings() => _platform.openAppSettings();
  Future<bool> openLocationSettings() => _platform.openLocationSettings();
}
