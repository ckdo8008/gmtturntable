import 'package:flutter_test/flutter_test.dart';

import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';
import 'package:GMTTurnTableBLE/ac_servo_tuning.dart';

ServoParameterValue _value({
  int index = 0x2101,
  int raw = 1150,
  int min = 0,
  int max = 0x7fffffff,
  int unit = 2,
  bool valid = true,
}) => ServoParameterValue(
  definition: ServoParameterDefinition.byIndex(index),
  value: raw,
  min: min,
  max: max,
  unit: unit,
  valid: valid,
);

void main() {
  test(
    'load type decodes all supported mode combinations and rejects unknown values',
    () {
      expect(servoLoadType(null), isNull);
      for (final raw in ServoParameterDefinition.allowedModes) {
        expect(
          servoLoadType(_value(index: 0x2002, raw: raw, unit: 6)),
          ServoLoadType.values[raw >> 4],
        );
      }
      for (final raw in [-1, 3, 15, 19, 35, 48]) {
        expect(servoLoadType(_value(index: 0x2002, raw: raw, unit: 6)), isNull);
        expect(
          () => servoWithLoadType(raw, ServoLoadType.rigid),
          throwsArgumentError,
        );
      }
      expect(servoLoadType(_value(raw: 0)), isNull);
      expect(
        servoLoadType(_value(index: 0x2002, raw: 1, valid: false)),
        isNull,
      );
      expect(servoLoadType(_value(index: 0x2002, raw: 1, min: 2)), isNull);
    },
  );

  test(
    'load type changes preserve manual, standard auto and positioning auto modes',
    () {
      for (final current in ServoParameterDefinition.allowedModes) {
        for (final load in ServoLoadType.values) {
          final updated = servoWithLoadType(current, load);
          expect(updated & 0x0f, current & 0x0f);
          expect(updated >> 4, load.code);
          expect(ServoParameterDefinition.allowedModes, contains(updated));
        }
      }
      expect(servoWithLoadType(0x12, ServoLoadType.softBody), 0x22);
      expect(servoWithLoadType(0x20, ServoLoadType.rigid), 0x00);
    },
  );

  test('velocity filter frequency labels use only the manual code table', () {
    expect(servoVelocityFilterCutoffHz(0), 2500);
    expect(servoVelocityFilterCutoffHz(14), 850);
    expect(servoVelocityFilterCutoffHz(15), 800);
    expect(servoVelocityFilterCutoffHz(31), 100);
    for (final code in [-1, 32, 10000]) {
      expect(servoVelocityFilterCutoffHz(code), isNull);
    }
    // Missing a Hz label does not shrink the device's advertised raw range.
    final metadata = _value(index: 0x2103, raw: 14, unit: 4, max: 10000);
    expect(parseServoParameterInput(metadata, '100'), 100);
  });

  test(
    'mode decodes load bits and both automatic modes without inventing a value',
    () {
      expect(servoTuningMode(null), isNull);
      for (final raw in [0, 16, 32]) {
        expect(
          servoTuningMode(_value(index: 0x2002, unit: 6, raw: raw)),
          ServoTuningMode.manual,
        );
      }
      for (final raw in [1, 2, 17, 18, 33, 34]) {
        expect(
          servoTuningMode(_value(index: 0x2002, unit: 6, raw: raw)),
          ServoTuningMode.automatic,
        );
      }
      expect(servoTuningMode(_value(index: 0x2002, raw: 19)), isNull);
      expect(
        servoTuningMode(_value(index: 0x2002, raw: 1, valid: false)),
        isNull,
      );
      expect(servoTuningMode(_value(raw: 0)), isNull);
      expect(servoTuningMode(_value(index: 0x2002, raw: 1, min: 2)), isNull);
    },
  );

  for (final example in [
    (0x6083, 1398101333, 1, '1398101333', 'raw command units/s²'),
    (0x2101, 1150, 2, '115.0', 'Hz'),
    (0x2102, 70, 3, '7.0', 'ms'),
    (0x2103, 14, 4, '14', '코드'),
    (0x2104, 20, 5, '0.20', 'ms'),
    (0x2004, 73, 7, '73', '%'),
    (0x2101, 1234, 99, '1234', 'raw'),
  ]) {
    test(
      'READ unit ${example.$3} round trips physical input without changing raw',
      () {
        final value = _value(
          index: example.$1,
          raw: example.$2,
          unit: example.$3,
        );
        expect(servoParameterInputText(value), example.$4);
        expect(servoParameterInputUnit(value), example.$5);
        expect(parseServoParameterInput(value, example.$4), example.$2);
        expect(value.value, example.$2);
      },
    );
  }

  test(
    'READ unit controls scaling even when it differs from the known object unit',
    () {
      final value = _value(index: 0x2101, unit: 5, raw: 1234);
      expect(servoParameterInputText(value), '12.34');
      expect(parseServoParameterInput(value, '12.34'), 1234);
    },
  );

  test(
    'exact decimal parsing accepts zero, optional plus, trailing zeroes and the raw limit',
    () {
      expect(parseServoParameterInput(_value(), '0'), 0);
      expect(parseServoParameterInput(_value(), '  +.1000  '), 1);
      expect(parseServoParameterInput(_value(), '115.'), 1150);
      expect(parseServoParameterInput(_value(unit: 5), '0.290000'), 29);
      expect(
        parseServoParameterInput(_value(unit: 5), '21474836.47'),
        0x7fffffff,
      );
      expect(parseServoParameterInput(_value(unit: 4), '14.000'), 14);
    },
  );

  test(
    'fractional raw units and nonnumeric values are rejected rather than rounded',
    () {
      for (final text in [
        '115.01',
        '0.09',
        'NaN',
        'Infinity',
        '-1',
        '1e2',
        '1,5',
        '.',
        '+',
        '',
      ]) {
        expect(
          () => parseServoParameterInput(_value(), text),
          throwsFormatException,
          reason: text,
        );
      }
      expect(
        () => parseServoParameterInput(_value(unit: 5), '0.001'),
        throwsFormatException,
      );
      expect(
        () => parseServoParameterInput(_value(unit: 4), '14.5'),
        throwsFormatException,
      );
      expect(
        () => parseServoParameterInput(_value(unit: 7), '73.1'),
        throwsFormatException,
      );
    },
  );

  test('validation uses READ bounds, valid flag and integer wire range', () {
    final value = _value(min: 10, max: 50);
    expect(parseServoParameterInput(value, '1.0'), 10);
    expect(parseServoParameterInput(value, '5.0'), 50);
    expect(() => parseServoParameterInput(value, '0.9'), throwsFormatException);
    expect(() => parseServoParameterInput(value, '5.1'), throwsFormatException);
    expect(
      () => parseServoParameterInput(_value(valid: false), '1'),
      throwsFormatException,
    );
    expect(servoParameterInputText(_value(valid: false)), '');
    expect(
      () => parseServoParameterInput(_value(unit: 5), '21474836.48'),
      throwsFormatException,
    );
    expect(
      () => parseServoParameterInput(_value(min: 50, max: 10), '3'),
      throwsFormatException,
    );
    expect(
      () => parseServoParameterInput(_value(index: 0x2002, unit: 6), '19'),
      throwsFormatException,
    );
  });

  test(
    'integral-disabled raw 10000 uses an explicit switch rather than a time value',
    () {
      final disabled = _value(
        index: 0x2102,
        unit: 3,
        raw: 10000,
        min: 1,
        max: 10000,
      );
      expect(servoParameterInputText(disabled), '');
      expect(servoParameterInputUnit(disabled), 'ms');
      expect(
        parseServoParameterInput(disabled, '', integralDisabled: true),
        10000,
      );
      expect(
        () => parseServoParameterInput(disabled, '1000.0'),
        throwsFormatException,
      );
      expect(parseServoParameterInput(disabled, '999.9'), 9999);
      expect(
        () => parseServoParameterInput(
          _value(index: 0x2102, unit: 3, max: 9999),
          '',
          integralDisabled: true,
        ),
        throwsFormatException,
      );
      expect(
        () => parseServoParameterInput(
          _value(index: 0x2102, unit: 2),
          '',
          integralDisabled: true,
        ),
        throwsFormatException,
      );
      expect(
        () => parseServoParameterInput(
          _value(index: 0x2101, unit: 3),
          '',
          integralDisabled: true,
        ),
        throwsFormatException,
      );
      expect(
        () => parseServoParameterInput(
          _value(index: 0x2102, unit: 3, valid: false),
          '',
          integralDisabled: true,
        ),
        throwsFormatException,
      );
      expect(
        parseServoParameterInput(_value(index: 0x2101, unit: 3), '1000.0'),
        10000,
      );
    },
  );
}
