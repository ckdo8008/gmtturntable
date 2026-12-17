import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';
import 'package:GMTTurnTableBLE/ac_servo_speed_profiles.dart';

Map<int, ServoParameterValue> _parameters({
  int gain = 350,
  int integral = 160,
  int filter = 15,
  int torque = 84,
}) => {
  for (final entry in [
    (0x2101, gain, 2, 1, 50000),
    (0x2102, integral, 3, 1, 10000),
    (0x2103, filter, 4, 0, 31),
    (0x2104, torque, 5, 0, 2500),
  ])
    entry.$1: ServoParameterValue(
      definition: ServoParameterDefinition.byIndex(entry.$1),
      value: entry.$2,
      unit: entry.$3,
      min: entry.$4,
      max: entry.$5,
      valid: true,
    ),
};

ServoSpeedProfile _profile(
  ServoSpeedPreset preset, {
  int gain = 350,
  int integral = 160,
}) => ServoSpeedProfile.fromParameters(
  preset: preset,
  parameters: _parameters(gain: gain, integral: integral),
);

Map<String, Object?> _encodedProfile({int gain = 350}) => {
  'values': {
    '2101': {'raw': gain, 'unit': 2},
    '2102': {'raw': 10000, 'unit': 3},
    '2103': {'raw': 15, 'unit': 4},
    '2104': {'raw': 84, 'unit': 5},
  },
};

String _encodedDevice({Object? schema = 1, String device = 'device-a'}) =>
    jsonEncode({
      'schema': schema,
      'device': device,
      'profiles': {
        'rpm33': _encodedProfile(),
        'rpm45': _encodedProfile(gain: 700),
      },
    });

class _FailingPreferences extends Fake implements SharedPreferences {
  @override
  Object? get(String key) => null;
  @override
  Future<bool> setString(String key, String value) async => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'new device has no invented profiles and loading never writes',
    () async {
      final store = SharedPreferencesServoSpeedProfilesStore();
      expect(await store.load('device-a'), isEmpty);
      expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
      expect(ServoSpeedPreset.rpm33.wirePreset, 0);
      expect(ServoSpeedPreset.rpm45.wirePreset, 1);
      expect(ServoSpeedPreset.rpm33.label, '33.3 RPM');
      expect(ServoSpeedPreset.rpm45.label, '45 RPM');
    },
  );

  test(
    'two presets persist independently with exact raw units and sentinel',
    () async {
      final store = SharedPreferencesServoSpeedProfilesStore();
      await store.save(' DEVICE-A ', _profile(ServoSpeedPreset.rpm33));
      await store.save(
        'device-a',
        _profile(ServoSpeedPreset.rpm45, gain: 875, integral: 10000),
      );
      final profiles = await SharedPreferencesServoSpeedProfilesStore().load(
        'Device-A',
      );
      expect(profiles.keys, containsAll(ServoSpeedPreset.values));
      expect(profiles[ServoSpeedPreset.rpm33]!.values[0x2101]!.raw, 350);
      expect(profiles[ServoSpeedPreset.rpm45]!.values[0x2101]!.raw, 875);
      expect(profiles[ServoSpeedPreset.rpm45]!.values[0x2102]!.raw, 10000);
      expect(profiles[ServoSpeedPreset.rpm45]!.values[0x2104]!.raw, 84);
      expect(profiles[ServoSpeedPreset.rpm45]!.values[0x2104]!.unit, 5);
      expect(await store.load('device-b'), isEmpty);
    },
  );

  test(
    'FOC preferences and other servo devices cannot seed or be changed',
    () async {
      SharedPreferences.setMockInitialValues({
        'velP': '1.23',
        'rpm33_velP': '2.34',
        'rpm45_velP': '3.45',
        'acServoUnrelated': 91,
      });
      final store = SharedPreferencesServoSpeedProfilesStore();
      expect(await store.load('device-a'), isEmpty);
      await store.save('device-a', _profile(ServoSpeedPreset.rpm33));
      await store.save('device-b', _profile(ServoSpeedPreset.rpm33, gain: 999));
      expect(
        (await store.load(
          'device-a',
        ))[ServoSpeedPreset.rpm33]!.values[0x2101]!.raw,
        350,
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('velP'), '1.23');
      expect(prefs.getString('rpm33_velP'), '2.34');
      expect(prefs.getString('rpm45_velP'), '3.45');
      expect(prefs.getInt('acServoUnrelated'), 91);
    },
  );

  test(
    'concurrent saves do not lose the other preset across store instances',
    () async {
      await Future.wait([
        SharedPreferencesServoSpeedProfilesStore().save(
          'device-a',
          _profile(ServoSpeedPreset.rpm33),
        ),
        SharedPreferencesServoSpeedProfilesStore().save(
          'device-a',
          _profile(ServoSpeedPreset.rpm45, gain: 700),
        ),
      ]);
      final profiles = await SharedPreferencesServoSpeedProfilesStore().load(
        'device-a',
      );
      expect(profiles[ServoSpeedPreset.rpm33]!.values[0x2101]!.raw, 350);
      expect(profiles[ServoSpeedPreset.rpm45]!.values[0x2101]!.raw, 700);
    },
  );

  test('explicit removal leaves other preset and device intact', () async {
    final store = SharedPreferencesServoSpeedProfilesStore();
    await store.save('device-a', _profile(ServoSpeedPreset.rpm33));
    await store.save('device-a', _profile(ServoSpeedPreset.rpm45));
    await store.save('device-b', _profile(ServoSpeedPreset.rpm33));
    await store.remove('device-a', ServoSpeedPreset.rpm33);
    expect((await store.load('device-a')).keys, [ServoSpeedPreset.rpm45]);
    expect((await store.load('device-b')).keys, [ServoSpeedPreset.rpm33]);
  });

  for (final bad in <Object?>[
    123,
    'not json',
    '[]',
    _encodedDevice(schema: 2),
    _encodedDevice(schema: 1.0),
    _encodedDevice(device: 'different-device'),
  ]) {
    test('corrupt or foreign stored payload is ignored: $bad', () async {
      SharedPreferences.setMockInitialValues({
        SharedPreferencesServoSpeedProfilesStore.preferenceKeyForDevice(
          'device-a',
        ): bad!,
      });
      expect(
        await SharedPreferencesServoSpeedProfilesStore().load('device-a'),
        isEmpty,
      );
    });
  }

  for (final bad in <Object?>[-1, 0x80000000, 350.0, '350', true, null]) {
    test('invalid raw value discards that entire preset: $bad', () async {
      final decoded = jsonDecode(_encodedDevice()) as Map;
      ((decoded['profiles']['rpm33']['values']) as Map)['2101']['raw'] = bad;
      SharedPreferences.setMockInitialValues({
        SharedPreferencesServoSpeedProfilesStore.preferenceKeyForDevice(
          'device-a',
        ): jsonEncode(
          decoded,
        ),
      });
      final profiles = await SharedPreferencesServoSpeedProfilesStore().load(
        'device-a',
      );
      expect(profiles.keys, [ServoSpeedPreset.rpm45]);
    });
  }

  for (final mutate in [
    (Map values) => values.remove('2104'),
    (Map values) => values['6083'] = {'raw': 1, 'unit': 1},
    (Map values) => values['2104']['unit'] = 256,
    (Map values) => values['2104']['unit'] = -1,
    (Map values) => values['2104']['unit'] = 5.0,
  ]) {
    test('partial or malformed unit data cannot become a profile', () async {
      final decoded = jsonDecode(_encodedDevice()) as Map;
      mutate(decoded['profiles']['rpm33']['values'] as Map);
      SharedPreferences.setMockInitialValues({
        SharedPreferencesServoSpeedProfilesStore.preferenceKeyForDevice(
          'device-a',
        ): jsonEncode(
          decoded,
        ),
      });
      final profiles = await SharedPreferencesServoSpeedProfilesStore().load(
        'device-a',
      );
      expect(profiles.keys, [ServoSpeedPreset.rpm45]);
    });
  }

  test(
    'profiles are complete immutable snapshots and updates preserve unit',
    () {
      final source = {
        for (final entry in _parameters().entries)
          entry.key: ServoSpeedProfileValue(
            raw: entry.value.value,
            unit: entry.value.unit,
          ),
      };
      final profile = ServoSpeedProfile(
        preset: ServoSpeedPreset.rpm33,
        values: source,
      );
      source.clear();
      expect(profile.values, hasLength(4));
      expect(() => profile.values.clear(), throwsUnsupportedError);
      final changed = profile.copyWithValue(0x2102, 10000);
      expect(changed.values[0x2102]!.raw, 10000);
      expect(changed.values[0x2102]!.unit, 3);
      expect(profile.values[0x2102]!.raw, 160);
      expect(() => profile.copyWithValue(0x2004, 100), throwsArgumentError);
      expect(() => profile.copyWithValue(0x2101, -1), throwsFormatException);
    },
  );

  test('capture rejects missing invalid or out-of-range current READs', () {
    final missing = _parameters()..remove(0x2104);
    expect(
      () => ServoSpeedProfile.fromParameters(
        preset: ServoSpeedPreset.rpm33,
        parameters: missing,
      ),
      throwsFormatException,
    );
    final invalid = _parameters();
    final value = invalid[0x2101]!;
    invalid[0x2101] = ServoParameterValue(
      definition: value.definition,
      value: value.value,
      min: value.min,
      max: value.max,
      unit: value.unit,
      valid: false,
    );
    expect(
      () => ServoSpeedProfile.fromParameters(
        preset: ServoSpeedPreset.rpm33,
        parameters: invalid,
      ),
      throwsFormatException,
    );
    expect(
      () => _profile(ServoSpeedPreset.rpm33, integral: 10001),
      throwsFormatException,
    );
  });

  test(
    'fresh READ validation rejects changed units ranges and definitions',
    () {
      final profile = _profile(ServoSpeedPreset.rpm33);
      profile.validateAgainst(_parameters());
      final current = _parameters();
      final previous = current[0x2104]!;
      current[0x2104] = ServoParameterValue(
        definition: previous.definition,
        value: 20,
        min: 0,
        max: 50,
        unit: previous.unit,
        valid: true,
      );
      expect(() => profile.validateAgainst(current), throwsFormatException);
      current[0x2104] = ServoParameterValue(
        definition: previous.definition,
        value: previous.value,
        min: previous.min,
        max: previous.max,
        unit: 3,
        valid: true,
      );
      expect(() => profile.validateAgainst(current), throwsFormatException);
      current[0x2104] = current[0x2103]!;
      expect(() => profile.validateAgainst(current), throwsFormatException);
    },
  );

  test(
    'invalid identity and failed preference writes surface without fallback',
    () async {
      final store = SharedPreferencesServoSpeedProfilesStore();
      await expectLater(store.load(' '), throwsArgumentError);
      await expectLater(
        store.save('', _profile(ServoSpeedPreset.rpm33)),
        throwsArgumentError,
      );
      final failed = SharedPreferencesServoSpeedProfilesStore(
        loadPreferences: () async => _FailingPreferences(),
      );
      await expectLater(
        failed.save('device-a', _profile(ServoSpeedPreset.rpm33)),
        throwsStateError,
      );
    },
  );
}
