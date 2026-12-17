import 'dart:typed_data';

import 'ac_servo_protocol.dart';

BigInt _readTelemetryU64(ByteData bytes, int offset) =>
    BigInt.from(bytes.getUint32(offset, Endian.little)) |
    (BigInt.from(bytes.getUint32(offset + 4, Endian.little)) << 32);

/// A legacy BLE 2.2 measurement delivered by one 1005 notification.
///
/// This has no result-prefix payload and does not use the control token.
/// The unimplemented BLE 2.3 proposal is deliberately not accepted here.
class ServoTelemetrySample {
  const ServoTelemetrySample({
    required this.boot,
    required this.session,
    required this.cycle,
    required this.beginUs,
    required this.rxUs,
    required this.controlword,
    required this.targetRaw,
    required this.velocityRaw,
    required this.positionRaw,
    required this.statusword,
    required this.driveError,
    required this.wkcWire,
  });

  factory ServoTelemetrySample.parse(
    List<int> notification, {
    required BigInt expectedBoot,
  }) {
    if (notification.length != 88) {
      throw FormatException(
        '1005 계측 길이 오류: 수신 ${notification.length}바이트, 필요 88바이트.',
      );
    }
    if (notification.any((value) => value < 0 || value > 255)) {
      throw const FormatException('1005 계측에 바이트 범위를 벗어난 값이 있습니다.');
    }
    final raw = Uint8List.fromList(notification);
    final fragment = ByteData.sublistView(raw, 0, 12);
    final magic = fragment.getUint16(0, Endian.little);
    final version = fragment.getUint8(2);
    final flags = fragment.getUint8(3);
    final messageId = fragment.getUint32(4, Endian.little);
    final offset = fragment.getUint16(8, Endian.little);
    final total = fragment.getUint16(10, Endian.little);
    if (magic != 0x5442 ||
        version != 1 ||
        flags != 3 ||
        offset != 0 ||
        total != 76) {
      throw FormatException(
        '1005 조각 헤더 오류: magic=0x${magic.toRadixString(16)}, '
        'version=$version, flags=$flags, offset=$offset, total=$total; '
        '필요 0x5442/1/3/0/76.',
      );
    }
    final message = ServoMessage.decode(Uint8List.sublistView(raw, 12));
    if (message.kind != 4 ||
        message.opcode != 0x60 ||
        message.requestId != 0 ||
        message.token != BigInt.zero ||
        message.status != 0 ||
        message.payload.length != 48) {
      throw FormatException(
        '1005 논리 헤더 오류: kind=${message.kind}, '
        'opcode=0x${message.opcode.toRadixString(16)}, '
        'request_id=${message.requestId}, token=${message.token}, '
        'status=${message.status}, payload=${message.payload.length}; '
        '필요 kind4/opcode0x60/request0/token0/status0/payload48.',
      );
    }
    if (message.boot != expectedBoot) {
      throw FormatException(
        '1005 boot 불일치: INFO=0x${expectedBoot.toRadixString(16)}, '
        '계측=0x${message.boot.toRadixString(16)}. 다시 연결해 확인하세요.',
      );
    }
    final payload = ByteData.sublistView(message.payload);
    final cycle = payload.getUint32(8, Endian.little);
    if (cycle == 0 || messageId != cycle) {
      throw FormatException(
        '1005 cycle 오류: message_id=$messageId, cycle=$cycle; '
        '같은 1~0xFFFFFFFF 값이어야 합니다.',
      );
    }
    return ServoTelemetrySample(
      boot: message.boot,
      session: _readTelemetryU64(payload, 0),
      cycle: cycle,
      beginUs: _readTelemetryU64(payload, 12),
      rxUs: _readTelemetryU64(payload, 20),
      controlword: payload.getUint16(28, Endian.little),
      targetRaw: payload.getInt32(30, Endian.little),
      velocityRaw: payload.getInt32(34, Endian.little),
      positionRaw: payload.getInt32(38, Endian.little),
      statusword: payload.getUint16(42, Endian.little),
      driveError: payload.getUint16(44, Endian.little),
      wkcWire: payload.getUint16(46, Endian.little),
    );
  }

  final BigInt boot, session, beginUs, rxUs;
  final int cycle;
  final int controlword, targetRaw, velocityRaw, positionRaw;
  final int statusword, driveError, wkcWire;

  int get wkcSigned => wkcWire >= 0x8000 ? wkcWire - 0x10000 : wkcWire;

  /// WKC=3 is required by this firmware's input publication path.
  ///
  /// Preserve an invalid sample so callers can count it and break the graph;
  /// repeated raw values or increasing cycle alone do not prove new feedback.
  bool get feedbackValid => wkcSigned == 3 && rxUs >= beginUs;

  /// A drive error does not by itself invalidate the encoder measurement, but
  /// such samples are kept separate from normal-operation statistics.
  bool get normalOperation => feedbackValid && driveError == 0;

  /// The legacy firmware ends capture here rather than wrapping cycle to zero.
  bool get terminalCycle => cycle == 0xffffffff;

  double get motorRpm => velocityRaw * 60.0 / 8388608;
  double get targetMotorRpm => targetRaw * 60.0 / 8388608;

  double outputRpm(int n, int d) => motorRpm * _ratio(n, d);
  double outputTargetRpm(int n, int d) => targetMotorRpm * _ratio(n, d);

  static double _ratio(int n, int d) {
    RangeError.checkValueInInterval(n, 1, 10000, 'ratioN');
    RangeError.checkValueInInterval(d, 1, 10000, 'ratioD');
    return d / n;
  }
}

/// The five counters returned after the common 12-byte result prefix.
///
/// enqueued/dropped describe the USB ring. bleDropped is a separate BLE-path
/// counter and zero does not prove that all samples reached the app.
class ServoTelemetrySummary {
  const ServoTelemetrySummary({
    required this.attempts,
    required this.received,
    required this.enqueued,
    required this.dropped,
    required this.bleDropped,
  });

  factory ServoTelemetrySummary.parse(ServoMessage message) {
    if (message.kind != 2 || message.opcode != 0x61 || message.status != 0) {
      throw FormatException(
        '계측 SUMMARY 응답 오류: kind=${message.kind}, '
        'opcode=0x${message.opcode.toRadixString(16)}, status=${message.status}.',
      );
    }
    if (message.payload.length != 32) {
      throw FormatException(
        '계측 SUMMARY 길이 오류: payload ${message.payload.length}바이트, 필요 32바이트.',
      );
    }
    final bytes = ByteData.sublistView(message.payload);
    return ServoTelemetrySummary(
      attempts: bytes.getUint32(12, Endian.little),
      received: bytes.getUint32(16, Endian.little),
      enqueued: bytes.getUint32(20, Endian.little),
      dropped: bytes.getUint32(24, Endian.little),
      bleDropped: bytes.getUint32(28, Endian.little),
    );
  }

  final int attempts, received, enqueued, dropped, bleDropped;
}
