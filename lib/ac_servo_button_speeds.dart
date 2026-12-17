import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'ac_servo_speed_profiles.dart';

const int servoButtonSpeedMaxMicroRpm = 0x7fffffff;

void _validateMicroRpm(int microRpm) {
  if (microRpm < 1 || microRpm > servoButtonSpeedMaxMicroRpm) {
    throw const FormatException('목표 RPM은 0보다 크고 2147.483647 이하여야 합니다.');
  }
}

/// Product speed is positive; the controller applies the fixed CW wire sign.
/// Convert decimal text exactly, without floating point or rounding.
int parseServoButtonRpm(String input) {
  final text = input.trim();
  if (text.length > 64 ||
      !RegExp(r'^\+?(?:\d+(?:\.\d{0,6})?|\.\d{1,6})$').hasMatch(text)) {
    throw const FormatException('목표 RPM을 소수점 6자리 이내의 양수로 입력하세요.');
  }
  final parts = text.replaceFirst('+', '').split('.');
  final whole = parts.first.isEmpty ? '0' : parts.first;
  final fraction = parts.length == 1 ? '' : parts[1];
  final raw =
      BigInt.parse(whole) * BigInt.from(1000000) +
      BigInt.parse(fraction.padRight(6, '0'));
  if (raw < BigInt.one || raw > BigInt.from(servoButtonSpeedMaxMicroRpm)) {
    throw const FormatException('목표 RPM은 0보다 크고 2147.483647 이하여야 합니다.');
  }
  return raw.toInt();
}

String formatServoButtonRpm(int microRpm) {
  _validateMicroRpm(microRpm);
  final whole = microRpm ~/ 1000000;
  final remainder = microRpm % 1000000;
  if (remainder == 0) return '$whole';
  final fraction = '$remainder'
      .padLeft(6, '0')
      .replaceFirst(RegExp(r'0+$'), '');
  return '$whole.$fraction';
}

/// Absence is intentional: use the native 33⅓/45 RPM preset, not a rounded
/// micro-RPM substitute. Overrides are independent of the four tuning gains.
abstract interface class ServoButtonSpeedsStore {
  Future<Map<ServoSpeedPreset, int>> load(String deviceId);
  Future<void> save(String deviceId, ServoSpeedPreset preset, int microRpm);
  Future<void> remove(String deviceId, ServoSpeedPreset preset);
}

class SharedPreferencesServoButtonSpeedsStore
    implements ServoButtonSpeedsStore {
  SharedPreferencesServoButtonSpeedsStore({
    Future<SharedPreferences> Function()? loadPreferences,
  }) : _loadPreferences = loadPreferences ?? SharedPreferences.getInstance;

  static const preferencePrefix = 'acServoButtonSpeedsV1.';
  static Future<void> _tail = Future<void>.value();
  final Future<SharedPreferences> Function() _loadPreferences;

  static String _device(String deviceId) {
    final value = deviceId.trim().toLowerCase();
    if (value.isEmpty) throw ArgumentError.value(deviceId, 'deviceId');
    return value;
  }

  static String preferenceKeyForDevice(String deviceId) =>
      '$preferencePrefix${Uri.encodeComponent(_device(deviceId))}';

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

  Map<ServoSpeedPreset, int> _decode(
    SharedPreferences preferences,
    String device,
  ) {
    final raw = preferences.get(preferenceKeyForDevice(device));
    if (raw == null) return const {};
    if (raw is! String || raw.length > 16384) {
      throw const FormatException('저장된 버튼 목표 RPM 형식이 올바르지 않습니다.');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      throw const FormatException('저장된 버튼 목표 RPM을 읽을 수 없습니다.');
    }
    if (decoded is! Map ||
        decoded['schema'] is! int ||
        decoded['schema'] != 1 ||
        decoded['device'] != device ||
        decoded['speeds'] is! Map) {
      throw const FormatException('저장된 버튼 목표 RPM의 장치·버전을 확인하세요.');
    }
    final speeds = decoded['speeds'] as Map;
    if (speeds.keys.any(
      (key) => !ServoSpeedPreset.values.any((preset) => preset.name == key),
    )) {
      throw const FormatException('저장된 버튼 종류를 확인하세요.');
    }
    final result = <ServoSpeedPreset, int>{};
    for (final preset in ServoSpeedPreset.values) {
      if (!speeds.containsKey(preset.name)) continue;
      final value = speeds[preset.name];
      if (value is! int) {
        throw const FormatException('저장된 목표 RPM은 정수 micro-RPM이어야 합니다.');
      }
      _validateMicroRpm(value);
      result[preset] = value;
    }
    return Map.unmodifiable(result);
  }

  String _encode(String device, Map<ServoSpeedPreset, int> values) =>
      jsonEncode({
        'schema': 1,
        'device': device,
        'speeds': {
          for (final preset in ServoSpeedPreset.values)
            if (values.containsKey(preset)) preset.name: values[preset],
        },
      });

  @override
  Future<Map<ServoSpeedPreset, int>> load(String deviceId) =>
      _serialized(() async {
        final device = _device(deviceId);
        return _decode(await _loadPreferences(), device);
      });

  @override
  Future<void> save(String deviceId, ServoSpeedPreset preset, int microRpm) =>
      _serialized(() async {
        final device = _device(deviceId);
        _validateMicroRpm(microRpm);
        final preferences = await _loadPreferences();
        final values = {..._decode(preferences, device), preset: microRpm};
        if (!await preferences.setString(
          preferenceKeyForDevice(device),
          _encode(device, values),
        )) {
          throw StateError('버튼 목표 RPM 저장에 실패했습니다.');
        }
      });

  @override
  Future<void> remove(String deviceId, ServoSpeedPreset preset) =>
      _serialized(() async {
        final device = _device(deviceId);
        final preferences = await _loadPreferences();
        final values = {..._decode(preferences, device)};
        if (values.remove(preset) == null) return;
        if (!await preferences.setString(
          preferenceKeyForDevice(device),
          _encode(device, values),
        )) {
          throw StateError('버튼 목표 RPM 초기화에 실패했습니다.');
        }
      });
}
