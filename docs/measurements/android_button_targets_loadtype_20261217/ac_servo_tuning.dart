import 'ac_servo_protocol.dart';

enum ServoTuningMode { automatic, manual }

enum ServoLoadType {
  rigid,
  highInertia,
  softBody;

  int get code => index;
  String get label => switch (this) {
    rigid => '강체',
    highInertia => '큰 관성',
    softBody => '소프트 바디',
  };
}

/// P00.02/2002 stores the load type separately from the tuning mode.
ServoLoadType? servoLoadType(ServoParameterValue? value) {
  if (value == null ||
      value.definition.index != 0x2002 ||
      !value.accepts(value.value)) {
    return null;
  }
  final code = (value.value >> 4) & 0x0f;
  return code < ServoLoadType.values.length ? ServoLoadType.values[code] : null;
}

/// Preserve manual / standard-auto / positioning-auto when changing load.
int servoWithLoadType(int currentRaw, ServoLoadType type) {
  if (!ServoParameterDefinition.allowedModes.contains(currentRaw)) {
    throw ArgumentError('지원되는 현재 튜닝 모드를 먼저 조회하세요.');
  }
  return (currentRaw & 0x0f) | (type.code << 4);
}

/// Manual P01.03 table only. Other valid API codes have no documented Hz here.
int? servoVelocityFilterCutoffHz(int code) {
  const cutoffHz = [
    2500,
    2250,
    2100,
    2000,
    1800,
    1600,
    1500,
    1400,
    1300,
    1200,
    1100,
    1000,
    950,
    900,
    850,
    800,
    750,
    700,
    650,
    600,
    550,
    500,
    450,
    400,
    350,
    300,
    250,
    200,
    175,
    150,
    125,
    100,
  ];
  return code >= 0 && code < cutoffHz.length ? cutoffHz[code] : null;
}

/// Decode the driver mode without confusing its load-type bits with the mode.
ServoTuningMode? servoTuningMode(ServoParameterValue? value) {
  if (value == null ||
      value.definition.index != 0x2002 ||
      !value.accepts(value.value)) {
    return null;
  }
  return switch (value.value & 0x0f) {
    0 => ServoTuningMode.manual,
    1 || 2 => ServoTuningMode.automatic,
    _ => null,
  };
}

int _fractionDigits(ServoParameterValue value) => switch (value.unit) {
  2 || 3 => 1,
  5 => 2,
  _ => 0,
};

bool _isIntegralTime(ServoParameterValue value) =>
    value.definition.index == 0x2102 && value.unit == 3;

/// Editable physical value, separate from the original raw integer in READ.
String servoParameterInputText(ServoParameterValue value) {
  if (!value.valid || (_isIntegralTime(value) && value.value == 10000)) {
    return '';
  }
  final digits = _fractionDigits(value);
  if (digits == 0) return '${value.value}';
  final scale = digits == 1 ? 10 : 100;
  final negative = value.value < 0;
  final magnitude = value.value.abs();
  return '${negative ? "-" : ""}${magnitude ~/ scale}.'
      '${(magnitude % scale).toString().padLeft(digits, "0")}';
}

String servoParameterInputUnit(ServoParameterValue value) =>
    switch (value.unit) {
      1 => 'raw command units/s²',
      2 => 'Hz',
      3 || 5 => 'ms',
      4 => '코드',
      7 => '%',
      _ => 'raw',
    };

/// Convert exact decimal input to wire raw units without floating-point rounding.
int parseServoParameterInput(
  ServoParameterValue value,
  String text, {
  bool integralDisabled = false,
}) {
  if (integralDisabled) {
    if (!_isIntegralTime(value) || !value.accepts(10000)) {
      throw const FormatException('이 항목에서는 적분 비활성화를 사용할 수 없습니다.');
    }
    return 10000;
  }

  final match = RegExp(r'^\+?(\d*)(?:\.(\d*))?$').firstMatch(text.trim());
  if (match == null ||
      ((match.group(1)?.isEmpty ?? true) &&
          (match.group(2)?.isEmpty ?? true))) {
    throw const FormatException('0 이상의 숫자를 소수점(.)으로 입력하세요.');
  }
  final integerPart = match.group(1)!.isEmpty ? '0' : match.group(1)!;
  // Extra trailing zeroes are exact; extra significant digits are not rounded.
  final fractionalPart = (match.group(2) ?? '').replaceFirst(
    RegExp(r'0+$'),
    '',
  );
  final digits = _fractionDigits(value);
  if (fractionalPart.length > digits) {
    throw FormatException(
      digits == 0
          ? '이 항목은 정수로 입력하세요.'
          : '${digits == 1 ? "0.1" : "0.01"} ${servoParameterInputUnit(value)} 단위로 입력하세요.',
    );
  }
  final scale = BigInt.from(digits == 0 ? 1 : (digits == 1 ? 10 : 100));
  final scaledFraction = fractionalPart.padRight(digits, '0');
  final raw =
      BigInt.parse(integerPart) * scale +
      BigInt.parse(scaledFraction.isEmpty ? '0' : scaledFraction);
  if (raw > BigInt.from(0x7fffffff) || !value.accepts(raw.toInt())) {
    throw FormatException(
      '장치에서 읽은 허용 범위(raw ${value.min}~${value.max})를 확인하세요.',
    );
  }
  if (_isIntegralTime(value) && raw == BigInt.from(10000)) {
    throw const FormatException(
      'raw 10000은 시간이 아닌 적분 비활성화 값입니다. 비활성화 스위치를 사용하세요.',
    );
  }
  return raw.toInt();
}
