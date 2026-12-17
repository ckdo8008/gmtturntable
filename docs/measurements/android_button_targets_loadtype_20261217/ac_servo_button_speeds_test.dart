import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:GMTTurnTableBLE/ac_servo_button_speeds.dart';
import 'package:GMTTurnTableBLE/ac_servo_speed_profiles.dart';

String _document({
  Object? schema = 1,
  String device = 'device-a',
  Object? speeds,
}) => jsonEncode({
  'schema': schema,
  'device': device,
  'speeds': speeds ?? {'rpm33': 33345000, 'rpm45': 45123456},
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

  test('exact decimal parsing and formatting retain every micro RPM', () {
    for (final sample in <String, int>{
      '33.345': 33345000,
      '45.123456': 45123456,
      '  +00033.3000  ': 33300000,
      '.5': 500000,
      '1.': 1000000,
      '0.000001': 1,
      '2147.483647': 0x7fffffff,
    }.entries) {
      expect(parseServoButtonRpm(sample.key), sample.value);
      expect(
        parseServoButtonRpm(formatServoButtonRpm(sample.value)),
        sample.value,
      );
    }
    expect(formatServoButtonRpm(33300000), '33.3');
    expect(formatServoButtonRpm(45000000), '45');
    expect(formatServoButtonRpm(1), '0.000001');
    expect(formatServoButtonRpm(0x7fffffff), '2147.483647');
  });

  for (final text in [
    '',
    '0',
    '0.000000',
    '-1',
    '33,3',
    '1e2',
    'NaN',
    'Infinity',
    '33.3333333',
    '1.0000000',
    '2147.483648',
    '2148',
    '+',
    '.',
    '1 2',
    '999999999999999999999999999999999999999999999999999999999999999999999',
  ]) {
    test('invalid speed text is rejected without rounding: $text', () {
      expect(() => parseServoButtonRpm(text), throwsFormatException);
    });
  }

  test(
    'unset targets preserve native presets and loading never writes defaults',
    () async {
      final store = SharedPreferencesServoButtonSpeedsStore();
      expect(await store.load('device-a'), isEmpty);
      expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
    },
  );

  test(
    'two button targets persist independently per device without gain profiles',
    () async {
      final store = SharedPreferencesServoButtonSpeedsStore();
      await store.save(' DEVICE-A ', ServoSpeedPreset.rpm33, 33345000);
      await store.save('device-a', ServoSpeedPreset.rpm45, 45123456);
      await store.save('device-b', ServoSpeedPreset.rpm33, 32000000);
      final values = await SharedPreferencesServoButtonSpeedsStore().load(
        'Device-A',
      );
      expect(values, {
        ServoSpeedPreset.rpm33: 33345000,
        ServoSpeedPreset.rpm45: 45123456,
      });
      expect(await store.load('device-b'), {ServoSpeedPreset.rpm33: 32000000});
      expect(await store.load('device-c'), isEmpty);
      expect(() => values.clear(), throwsUnsupportedError);
    },
  );

  test('target writes cannot change FOC or servo gain settings', () async {
    final gainKey =
        SharedPreferencesServoSpeedProfilesStore.preferenceKeyForDevice(
          'device-a',
        );
    SharedPreferences.setMockInitialValues({
      'preset1': '33.33',
      'rpm33_velP': '1.2',
      gainKey: 'unchanged gain profile',
      'unrelated': 24,
    });
    final store = SharedPreferencesServoButtonSpeedsStore();
    await store.save('device-a', ServoSpeedPreset.rpm33, 33320000);
    final p = await SharedPreferences.getInstance();
    expect(p.getString('preset1'), '33.33');
    expect(p.getString('rpm33_velP'), '1.2');
    expect(p.getString(gainKey), 'unchanged gain profile');
    expect(p.getInt('unrelated'), 24);
  });

  test(
    'concurrent stores preserve the other button and save exact wire limits',
    () async {
      await Future.wait([
        SharedPreferencesServoButtonSpeedsStore().save(
          'device-a',
          ServoSpeedPreset.rpm33,
          1,
        ),
        SharedPreferencesServoButtonSpeedsStore().save(
          'device-a',
          ServoSpeedPreset.rpm45,
          0x7fffffff,
        ),
      ]);
      expect(await SharedPreferencesServoButtonSpeedsStore().load('device-a'), {
        ServoSpeedPreset.rpm33: 1,
        ServoSpeedPreset.rpm45: 0x7fffffff,
      });
    },
  );

  test(
    'explicit native-default reset removes only the selected override',
    () async {
      final store = SharedPreferencesServoButtonSpeedsStore();
      await store.save('device-a', ServoSpeedPreset.rpm33, 33333000);
      await store.save('device-a', ServoSpeedPreset.rpm45, 45100000);
      await store.remove('device-a', ServoSpeedPreset.rpm33);
      expect(await store.load('device-a'), {ServoSpeedPreset.rpm45: 45100000});
      await store.remove('device-a', ServoSpeedPreset.rpm45);
      expect(await store.load('device-a'), isEmpty);
    },
  );

  test('removing an unset override performs no preference write', () async {
    final store = SharedPreferencesServoButtonSpeedsStore();
    await store.remove('device-a', ServoSpeedPreset.rpm33);
    expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
  });

  for (final value in <Object?>[
    123,
    'not json',
    '[]',
    _document(schema: 2),
    _document(schema: 1.0),
    _document(device: 'device-b'),
    _document(speeds: {'rpm33': 0}),
    _document(speeds: {'rpm33': -1}),
    _document(speeds: {'rpm33': 0x80000000}),
    _document(speeds: {'rpm33': 33.3}),
    _document(speeds: {'rpm33': '33300000'}),
    _document(speeds: {'rpm33': true}),
    _document(speeds: {'rpm33': null}),
    _document(speeds: {'rpm33': 33300000, 'other': 1}),
    _document(speeds: []),
  ]) {
    test(
      'corrupt targets fail closed instead of silently selecting native speed: $value',
      () async {
        final key =
            SharedPreferencesServoButtonSpeedsStore.preferenceKeyForDevice(
              'device-a',
            );
        SharedPreferences.setMockInitialValues({key: value!});
        final store = SharedPreferencesServoButtonSpeedsStore();
        await expectLater(store.load('device-a'), throwsFormatException);
        await expectLater(
          store.save('device-a', ServoSpeedPreset.rpm45, 45000000),
          throwsFormatException,
        );
        await expectLater(
          store.remove('device-a', ServoSpeedPreset.rpm33),
          throwsFormatException,
        );
        expect((await SharedPreferences.getInstance()).get(key), value);
      },
    );
  }

  test(
    'wire bounds and blank device are rejected before preference access',
    () async {
      var loads = 0;
      final store = SharedPreferencesServoButtonSpeedsStore(
        loadPreferences: () async {
          loads++;
          return SharedPreferences.getInstance();
        },
      );
      for (final raw in [0, -1, 0x80000000]) {
        await expectLater(
          store.save('device-a', ServoSpeedPreset.rpm33, raw),
          throwsFormatException,
        );
        expect(() => formatServoButtonRpm(raw), throwsFormatException);
      }
      await expectLater(store.load('  '), throwsArgumentError);
      expect(loads, 0);
    },
  );

  test(
    'storage failure is surfaced and does not block later queued operations',
    () async {
      final store = SharedPreferencesServoButtonSpeedsStore(
        loadPreferences: () async => _FailingPreferences(),
      );
      await expectLater(
        store.save('device-a', ServoSpeedPreset.rpm33, 33330000),
        throwsStateError,
      );
      expect(await store.load('device-b'), isEmpty);
    },
  );
}
