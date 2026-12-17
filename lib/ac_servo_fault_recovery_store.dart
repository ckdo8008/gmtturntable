import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

/// Reserves the one automatic recovery workflow for this physical device/boot.
/// A successful reservation must survive app restart before RECOVER is sent.
abstract interface class ServoFaultRecoveryStore {
  Future<bool> reserveAttempt({required String deviceId, required BigInt boot});
}

class SharedPreferencesServoFaultRecoveryStore
    implements ServoFaultRecoveryStore {
  SharedPreferencesServoFaultRecoveryStore({
    Future<SharedPreferences> Function()? loadPreferences,
  }) : _loadPreferences = loadPreferences ?? SharedPreferences.getInstance;

  static const preferenceKey = 'acServoFaultRecoveryAttemptsV1';
  static Future<void> _tail = Future<void>.value();
  final Future<SharedPreferences> Function() _loadPreferences;

  @override
  Future<bool> reserveAttempt({
    required String deviceId,
    required BigInt boot,
  }) {
    final done = Completer<bool>();
    // Controllers may be replaced while a storage operation is pending. Keep
    // check-and-save serialized across instances in this application process.
    _tail = _tail.then((_) async {
      try {
        final device = deviceId.trim().toLowerCase();
        if (device.isEmpty ||
            boot < BigInt.zero ||
            boot >= (BigInt.one << 64)) {
          throw ArgumentError('자동 복구 기록의 장치 ID 또는 boot가 올바르지 않습니다.');
        }
        final key = '${Uri.encodeComponent(device)}|$boot';
        final preferences = await _loadPreferences();
        final attempts = preferences.getStringList(preferenceKey) ?? <String>[];
        if (attempts.contains(key)) {
          done.complete(false);
          return;
        }
        final saved = await preferences.setStringList(preferenceKey, [
          ...attempts,
          key,
        ]);
        if (!saved) throw StateError('자동 복구 시도 기록을 저장하지 못했습니다.');
        done.complete(true);
      } catch (error, stack) {
        done.completeError(error, stack);
      }
    });
    return done.future;
  }
}
