import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

abstract interface class ServoInitializationStore {
  Future<bool> reserveAttempt({required String deviceId, required BigInt boot});
  Future<void> completeAttempt({
    required String deviceId,
    required BigInt boot,
  });
}

/// Reserve before INITIALIZE. An error, timeout or process exit retains the
/// reservation. Only an independently verified successful initialization clears
/// it, so reconnect cannot replay an uncertain or failed request in that boot.
class SharedPreferencesServoInitializationStore
    implements ServoInitializationStore {
  SharedPreferencesServoInitializationStore({
    Future<SharedPreferences> Function()? loadPreferences,
  }) : _loadPreferences = loadPreferences ?? SharedPreferences.getInstance;

  static const preferenceKey = 'acServoInitializationReservationsV1';
  static Future<void> _tail = Future<void>.value();
  final Future<SharedPreferences> Function() _loadPreferences;

  String _key(String deviceId, BigInt boot) {
    final device = deviceId.trim().toLowerCase();
    if (device.isEmpty || boot < BigInt.zero || boot >= BigInt.one << 64) {
      throw ArgumentError('초기화 기록의 장치 ID 또는 boot 오류');
    }
    return '${Uri.encodeComponent(device)}|$boot';
  }

  Future<T> _serialized<T>(Future<T> Function() action) {
    final done = Completer<T>();
    _tail = _tail.then((_) async {
      try {
        done.complete(await action());
      } catch (error, stack) {
        done.completeError(error, stack);
      }
    });
    return done.future;
  }

  @override
  Future<bool> reserveAttempt({
    required String deviceId,
    required BigInt boot,
  }) => _serialized(() async {
    final key = _key(deviceId, boot);
    final preferences = await _loadPreferences();
    final attempts = preferences.getStringList(preferenceKey) ?? <String>[];
    if (attempts.contains(key)) return false;
    if (!await preferences.setStringList(preferenceKey, [...attempts, key])) {
      throw StateError('초기화 시도 기록 저장 실패');
    }
    return true;
  });

  @override
  Future<void> completeAttempt({
    required String deviceId,
    required BigInt boot,
  }) => _serialized(() async {
    final key = _key(deviceId, boot);
    final preferences = await _loadPreferences();
    final attempts = preferences.getStringList(preferenceKey) ?? <String>[];
    if (!attempts.contains(key)) return;
    if (!await preferences.setStringList(
      preferenceKey,
      attempts.where((entry) => entry != key).toList(),
    )) {
      throw StateError('초기화 완료 기록 저장 실패');
    }
  });
}
