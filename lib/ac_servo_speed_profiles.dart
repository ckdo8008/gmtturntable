import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'ac_servo_protocol.dart';

enum ServoSpeedPreset {
  rpm33,
  rpm45;

  int get wirePreset => index;
  String get label => this == rpm33 ? '33.3 RPM' : '45 RPM';
}

/// Exact READ units are retained so a later firmware's unit change cannot
/// silently reinterpret a saved raw value.
final class ServoSpeedProfileValue {
  const ServoSpeedProfileValue({required this.raw, required this.unit});

  final int raw, unit;
}

/// Only manual tuning belongs to a speed profile. Inertia, acceleration,
/// deceleration, ratio and automatic/manual mode remain device-wide settings.
final class ServoSpeedProfile {
  factory ServoSpeedProfile({
    required ServoSpeedPreset preset,
    required Map<int, ServoSpeedProfileValue> values,
  }) {
    if (values.length != parameterIndices.length ||
        !parameterIndices.every(values.containsKey)) {
      throw const FormatException('속도별 튜닝값 네 항목을 모두 저장하세요.');
    }
    for (final value in values.values) {
      if (value.raw < 0 ||
          value.raw > 0x7fffffff ||
          value.unit < 0 ||
          value.unit > 0xff) {
        throw const FormatException('저장할 튜닝값의 raw 또는 단위 코드가 올바르지 않습니다.');
      }
    }
    return ServoSpeedProfile._(preset, Map.unmodifiable(values));
  }

  factory ServoSpeedProfile.fromParameters({
    required ServoSpeedPreset preset,
    required Map<int, ServoParameterValue> parameters,
  }) {
    final values = <int, ServoSpeedProfileValue>{};
    for (final index in parameterIndices) {
      final parameter = parameters[index];
      if (parameter == null ||
          parameter.definition.index != index ||
          !parameter.accepts(parameter.value)) {
        throw const FormatException('유효한 현재 튜닝값 네 항목을 먼저 조회하세요.');
      }
      values[index] = ServoSpeedProfileValue(
        raw: parameter.value,
        unit: parameter.unit,
      );
    }
    return ServoSpeedProfile(preset: preset, values: values);
  }

  const ServoSpeedProfile._(this.preset, this.values);

  static const parameterIndices = [0x2101, 0x2102, 0x2103, 0x2104];
  final ServoSpeedPreset preset;
  final Map<int, ServoSpeedProfileValue> values;

  /// Validate every item against fresh READ metadata before any profile write.
  /// Stored ranges are deliberately not trusted across firmware/device boots.
  void validateAgainst(Map<int, ServoParameterValue> current) {
    for (final index in parameterIndices) {
      final parameter = current[index];
      final saved = values[index]!;
      if (parameter == null ||
          parameter.definition.index != index ||
          !parameter.accepts(parameter.value) ||
          parameter.unit != saved.unit ||
          !parameter.accepts(saved.raw)) {
        throw FormatException(
          '${ServoParameterDefinition.byIndex(index).label}의 새 조회 단위·허용 범위를 확인하세요.',
        );
      }
    }
  }

  ServoSpeedProfile copyWithValue(int index, int raw) {
    final previous = values[index];
    if (previous == null) throw ArgumentError.value(index, 'index');
    return ServoSpeedProfile(
      preset: preset,
      values: {
        ...values,
        index: ServoSpeedProfileValue(raw: raw, unit: previous.unit),
      },
    );
  }
}

abstract interface class ServoSpeedProfilesStore {
  Future<Map<ServoSpeedPreset, ServoSpeedProfile>> load(String deviceId);
  Future<void> save(String deviceId, ServoSpeedProfile profile);
  Future<void> remove(String deviceId, ServoSpeedPreset preset);
}

/// App-local, per-device storage. It never reads or writes the BLE device and
/// never seeds unsaved profiles from FOC preferences or invented defaults.
class SharedPreferencesServoSpeedProfilesStore
    implements ServoSpeedProfilesStore {
  SharedPreferencesServoSpeedProfilesStore({
    Future<SharedPreferences> Function()? loadPreferences,
  }) : _loadPreferences = loadPreferences ?? SharedPreferences.getInstance;

  static const preferencePrefix = 'acServoSpeedProfilesV1.';
  static Future<void> _tail = Future<void>.value();
  final Future<SharedPreferences> Function() _loadPreferences;

  static String _device(String deviceId) {
    final device = deviceId.trim().toLowerCase();
    if (device.isEmpty) throw ArgumentError.value(deviceId, 'deviceId');
    return device;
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

  Map<ServoSpeedPreset, ServoSpeedProfile> _decode(
    SharedPreferences preferences,
    String device,
  ) {
    final raw = preferences.get(preferenceKeyForDevice(device));
    if (raw is! String || raw.length > 16384) return const {};
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return const {};
    }
    if (decoded is! Map ||
        decoded['schema'] is! int ||
        decoded['schema'] != 1 ||
        decoded['device'] != device ||
        decoded['profiles'] is! Map) {
      return const {};
    }
    final profiles = decoded['profiles'] as Map;
    final result = <ServoSpeedPreset, ServoSpeedProfile>{};
    for (final preset in ServoSpeedPreset.values) {
      final entry = profiles[preset.name];
      if (entry is! Map || entry['values'] is! Map) continue;
      final rawValues = entry['values'] as Map;
      if (rawValues.length != ServoSpeedProfile.parameterIndices.length) {
        continue;
      }
      final values = <int, ServoSpeedProfileValue>{};
      for (final index in ServoSpeedProfile.parameterIndices) {
        final value = rawValues[index.toRadixString(16)];
        if (value is! Map || value['raw'] is! int || value['unit'] is! int) {
          break;
        }
        values[index] = ServoSpeedProfileValue(
          raw: value['raw'] as int,
          unit: value['unit'] as int,
        );
      }
      try {
        result[preset] = ServoSpeedProfile(preset: preset, values: values);
      } on FormatException {
        // A corrupt profile must never become a partially applied profile.
      }
    }
    return Map.unmodifiable(result);
  }

  String _encode(
    String device,
    Map<ServoSpeedPreset, ServoSpeedProfile> profiles,
  ) => jsonEncode({
    'schema': 1,
    'device': device,
    'profiles': {
      for (final preset in ServoSpeedPreset.values)
        if (profiles[preset] case final profile?)
          preset.name: {
            'values': {
              for (final index in ServoSpeedProfile.parameterIndices)
                index.toRadixString(16): {
                  'raw': profile.values[index]!.raw,
                  'unit': profile.values[index]!.unit,
                },
            },
          },
    },
  });

  @override
  Future<Map<ServoSpeedPreset, ServoSpeedProfile>> load(String deviceId) =>
      _serialized(() async {
        final device = _device(deviceId);
        return _decode(await _loadPreferences(), device);
      });

  @override
  Future<void> save(String deviceId, ServoSpeedProfile profile) =>
      _serialized(() async {
        final device = _device(deviceId);
        final preferences = await _loadPreferences();
        final profiles = {
          ..._decode(preferences, device),
          profile.preset: profile,
        };
        if (!await preferences.setString(
          preferenceKeyForDevice(device),
          _encode(device, profiles),
        )) {
          throw StateError('속도별 튜닝값 저장에 실패했습니다.');
        }
      });

  @override
  Future<void> remove(String deviceId, ServoSpeedPreset preset) =>
      _serialized(() async {
        final device = _device(deviceId);
        final preferences = await _loadPreferences();
        final profiles = {..._decode(preferences, device)};
        if (profiles.remove(preset) == null) return;
        if (!await preferences.setString(
          preferenceKeyForDevice(device),
          _encode(device, profiles),
        )) {
          throw StateError('속도별 튜닝값 삭제에 실패했습니다.');
        }
      });
}
