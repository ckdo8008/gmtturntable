import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

abstract interface class ServoSameBootRecoveryStore {
  Future<bool> reserveStep({
    required String deviceId,
    required BigInt boot,
    required int action,
  });
}

/// Separate from legacy 0x50. A lost result cannot grant a new execution after
/// reconnect or process restart. Firmware independently enforces its RAM budget.
class SharedPreferencesServoSameBootRecoveryStore
    implements ServoSameBootRecoveryStore {
  SharedPreferencesServoSameBootRecoveryStore({
    Future<SharedPreferences> Function()? loadPreferences,
  }) : _loadPreferences = loadPreferences ?? SharedPreferences.getInstance;

  static const preferenceKey = 'acServoSameBootRecoveryStepsV1';
  static Future<void> _tail = Future<void>.value();
  final Future<SharedPreferences> Function() _loadPreferences;

  @override
  Future<bool> reserveStep({
    required String deviceId,
    required BigInt boot,
    required int action,
  }) {
    final done = Completer<bool>();
    _tail = _tail.then((_) async {
      try {
        final device = deviceId.trim().toLowerCase();
        if (device.isEmpty ||
            boot < BigInt.zero ||
            boot >= (BigInt.one << 64) ||
            action < 0 ||
            action > 1) {
          throw ArgumentError('동일 boot 복구 기록의 장치·boot·action 오류');
        }
        final key = '${Uri.encodeComponent(device)}|$boot|$action';
        final preferences = await _loadPreferences();
        final steps = preferences.getStringList(preferenceKey) ?? <String>[];
        if (steps.contains(key)) {
          done.complete(false);
          return;
        }
        final saved = await preferences.setStringList(preferenceKey, [
          ...steps,
          key,
        ]);
        if (!saved) throw StateError('동일 boot 복구 시도 기록 저장 실패');
        done.complete(true);
      } catch (error, stack) {
        done.completeError(error, stack);
      }
    });
    return done.future;
  }
}
