import 'dart:typed_data';

/// BLE 2.2 uses a different service and wire format from the legacy FOC drive.
const servoServiceUuid = 'c0de1000-1d7a-4b2a-9d2f-000000000002';
const servoInfoUuid = 'c0de1001-1d7a-4b2a-9d2f-000000000002';
const servoCommandUuid = 'c0de1002-1d7a-4b2a-9d2f-000000000002';
const servoResultUuid = 'c0de1003-1d7a-4b2a-9d2f-000000000002';
const servoStatusUuid = 'c0de1004-1d7a-4b2a-9d2f-000000000002';
const servoTelemetryUuid = 'c0de1005-1d7a-4b2a-9d2f-000000000002';

BigInt _readU64(ByteData data, int offset) {
  return BigInt.from(data.getUint32(offset, Endian.little)) |
      (BigInt.from(data.getUint32(offset + 4, Endian.little)) << 32);
}

void _writeU64(ByteData data, int offset, BigInt value) {
  if (value < BigInt.zero || value >= (BigInt.one << 64)) {
    throw RangeError('u64 범위를 벗어났습니다.');
  }
  final mask = BigInt.from(0xffffffff);
  data.setUint32(offset, (value & mask).toInt(), Endian.little);
  data.setUint32(offset + 4, ((value >> 32) & mask).toInt(), Endian.little);
}

void _range(int value, int min, int max, String name) {
  RangeError.checkValueInInterval(value, min, max, name);
}

class ServoInfo {
  const ServoInfo({
    required this.major,
    required this.minor,
    required this.maxMessage,
    required this.boot,
    required this.features,
    required this.motorLimitMrpm,
  });

  factory ServoInfo.parse(List<int> bytes) {
    if (bytes.length != 20) {
      throw FormatException('INFO 길이 오류: 수신 ${bytes.length}바이트, 필요 20바이트.');
    }
    final b = ByteData.sublistView(Uint8List.fromList(bytes));
    final major = b.getUint8(0);
    final minor = b.getUint8(1);
    final maxMessage = b.getUint16(2, Endian.little);
    if (major != 2) {
      throw FormatException('INFO 버전 오류: 수신 $major.$minor, 지원 major=2.');
    }
    if (maxMessage < 92) {
      throw FormatException('INFO 최대 메시지 길이 오류: 수신 $maxMessage, 필요 92 이상.');
    }
    return ServoInfo(
      major: major,
      minor: minor,
      maxMessage: maxMessage,
      boot: _readU64(b, 4),
      features: b.getUint32(12, Endian.little),
      motorLimitMrpm: b.getUint32(16, Endian.little),
    );
  }

  final int major, minor, maxMessage, features, motorLimitMrpm;
  final BigInt boot;
  bool get supportsControl => features & 0x01 != 0;
  bool get supportsParameters => features & 0x02 != 0;
  bool get supportsBackup => features & 0x04 != 0;
  bool get supportsTelemetry => features & 0x08 != 0;
  bool get supportsRecovery => features & 0x10 != 0;
  bool get supportsIndependentOperation => features & 0x20 != 0;
  bool get supportsInertia => features & 0x40 != 0;
  bool get supportsCustomStart => major == 2 && minor >= 2;
  bool get supportsPreparation => features & 0x100 != 0;
  bool get supportsPreparationDiagnostics => features & 0x200 != 0;
  bool get supportsConditionalInitialization =>
      major == 2 && minor >= 3 && features & 0x4000 != 0;
  bool get supportsSameBootResynchronization =>
      major == 2 && minor >= 3 && features & 0x800 != 0;
}

class ServoMessage {
  ServoMessage({
    required this.kind,
    required this.opcode,
    required this.requestId,
    required this.boot,
    required this.token,
    required List<int> payload,
    this.status = 0,
  }) : payload = Uint8List.fromList(payload);

  factory ServoMessage.decode(List<int> bytes) {
    if (bytes.length < 28) {
      throw FormatException(
        '메시지 헤더 길이 오류: 수신 ${bytes.length}바이트, 필요 28바이트 이상.',
      );
    }
    final raw = Uint8List.fromList(bytes);
    final b = ByteData.sublistView(raw);
    if (b.getUint8(0) != 2 || b.getUint8(1) > 4) {
      throw FormatException(
        '메시지 헤더 오류: major=${b.getUint8(0)}, kind=${b.getUint8(1)}; 지원 major=2, kind=0~4.',
      );
    }
    final length = b.getUint16(24, Endian.little);
    if (raw.length != 28 + length) {
      throw FormatException(
        '메시지 길이 오류: 수신 ${raw.length}바이트, 헤더의 payload=$length, 필요 ${28 + length}바이트.',
      );
    }
    return ServoMessage(
      kind: b.getUint8(1),
      opcode: b.getUint16(2, Endian.little),
      requestId: b.getUint32(4, Endian.little),
      boot: _readU64(b, 8),
      token: _readU64(b, 16),
      payload: raw.sublist(28),
      status: b.getUint16(26, Endian.little),
    );
  }

  final int kind, opcode, requestId, status;
  final BigInt boot, token;
  final Uint8List payload;

  Uint8List encode() {
    _range(kind, 0, 4, 'kind');
    _range(opcode, 0, 0xffff, 'opcode');
    _range(requestId, 0, 0xffffffff, 'requestId');
    _range(status, 0, 0xffff, 'status');
    _range(payload.length, 0, 0xffff, 'payload.length');
    final b = ByteData(28 + payload.length)
      ..setUint8(0, 2)
      ..setUint8(1, kind)
      ..setUint16(2, opcode, Endian.little)
      ..setUint32(4, requestId, Endian.little)
      ..setUint16(24, payload.length, Endian.little)
      ..setUint16(26, status, Endian.little);
    _writeU64(b, 8, boot);
    _writeU64(b, 16, token);
    final raw = b.buffer.asUint8List();
    raw.setRange(28, raw.length, payload);
    return raw;
  }
}

class ServoFragmenter {
  static List<Uint8List> fragment(
    List<int> message, {
    required int messageId,
    int maxPacketLength = 20,
  }) {
    _range(messageId, 0, 0xffffffff, 'messageId');
    _range(message.length, 1, 0xffff, 'message.length');
    _range(maxPacketLength, 13, 0xffff, 'maxPacketLength');
    final capacity = maxPacketLength - 12;
    final packets = <Uint8List>[];
    for (int offset = 0; offset < message.length; offset += capacity) {
      final end = (offset + capacity).clamp(0, message.length);
      final b = ByteData(12 + end - offset)
        ..setUint16(0, 0x5442, Endian.little)
        ..setUint8(2, 1)
        ..setUint8(3, (offset == 0 ? 1 : 0) | (end == message.length ? 2 : 0))
        ..setUint32(4, messageId, Endian.little)
        ..setUint16(8, offset, Endian.little)
        ..setUint16(10, message.length, Endian.little);
      final packet = b.buffer.asUint8List();
      packet.setRange(12, packet.length, message, offset);
      packets.add(packet);
    }
    return packets;
  }
}

/// Each characteristic gets its own reassembler. Fragments must be contiguous.
class ServoReassembler {
  ServoReassembler({
    this.maxMessageLength = 220,
    this.timeout = const Duration(seconds: 1),
    this.idleTimeout,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final int maxMessageLength;
  final Duration timeout;

  /// Optional gap limit for inbound fragments, independent of total assembly.
  final Duration? idleTimeout;
  final DateTime Function() _now;
  Uint8List? _buffer;
  int? _messageId;
  int _offset = 0;
  DateTime? _began;
  DateTime? _lastFragmentAt;

  void reset() {
    _buffer = null;
    _messageId = null;
    _offset = 0;
    _began = null;
    _lastFragmentAt = null;
  }

  Uint8List? add(List<int> packet) {
    try {
      return _add(packet);
    } catch (_) {
      reset();
      rethrow;
    }
  }

  Uint8List? _add(List<int> packet) {
    if (packet.length <= 12) throw const FormatException('조각 데이터가 없습니다.');
    final now = _now();
    final totalExpired = _began != null && now.difference(_began!) > timeout;
    final idleExpired =
        idleTimeout != null &&
        _lastFragmentAt != null &&
        now.difference(_lastFragmentAt!) > idleTimeout!;
    final expired = totalExpired || idleExpired;
    if (expired) reset();
    final b = ByteData.sublistView(Uint8List.fromList(packet));
    final flags = b.getUint8(3);
    if (b.getUint16(0, Endian.little) != 0x5442 ||
        b.getUint8(2) != 1 ||
        flags & ~3 != 0) {
      throw const FormatException('조각 헤더가 올바르지 않습니다.');
    }
    final id = b.getUint32(4, Endian.little);
    final offset = b.getUint16(8, Endian.little);
    final total = b.getUint16(10, Endian.little);
    final count = packet.length - 12;
    final first = flags & 1 != 0;
    final last = flags & 2 != 0;
    if (total == 0 || total > maxMessageLength || offset + count > total) {
      throw const FormatException('조각 전체 길이가 올바르지 않습니다.');
    }
    if (first) {
      if (offset != 0 || _buffer != null) {
        throw const FormatException('중복되거나 잘못된 첫 조각입니다.');
      }
      _buffer = Uint8List(total);
      _messageId = id;
      _began = now;
    }
    if (_buffer == null ||
        id != _messageId ||
        total != _buffer!.length ||
        offset != _offset ||
        last != (offset + count == total)) {
      throw FormatException(
        totalExpired
            ? '조각 전체 수신 시간 초과: 제한 ${timeout.inMilliseconds}ms.'
            : idleExpired
            ? '조각 간 수신 시간 초과: 제한 ${idleTimeout!.inMilliseconds}ms.'
            : '조각 순서 또는 길이 오류: message=$id, offset=$offset, total=$total.',
      );
    }
    _buffer!.setRange(offset, offset + count, packet, 12);
    _offset += count;
    _lastFragmentAt = now;
    if (!last) return null;
    final complete = _buffer!;
    reset();
    return complete;
  }
}

class ServoStatus {
  const ServoStatus({
    required this.boot,
    required this.token,
    required this.state,
    required this.owner,
    required this.evidence,
    required this.session,
    required this.snapshotSeq,
    required this.feedbackUs,
    required this.ageUs,
    required this.targetRaw,
    required this.velocityRaw,
    required this.positionRaw,
    required this.unwrappedCounts,
    required this.ratioN,
    required this.ratioD,
    required this.controlword,
    required this.statusword,
    required this.driveError,
    required this.wkcWire,
  });

  factory ServoStatus.parse(List<int> raw, {required BigInt expectedBoot}) {
    final message = ServoMessage.decode(raw);
    if (message.kind != 4 || message.requestId != 0) {
      throw FormatException(
        'STATUS 이벤트 헤더 오류: kind=${message.kind}, request_id=${message.requestId}; 필요 kind=4, request_id=0.',
      );
    }
    return ServoStatus.fromMessage(message, expectedBoot: expectedBoot);
  }

  /// GET_STATUS completion can also carry a snapshot, but its evidence bit 4
  /// differs from a 1004 event. Use [ageUs] separately for such command results.
  factory ServoStatus.fromMessage(
    ServoMessage message, {
    required BigInt expectedBoot,
  }) {
    if (message.opcode != 4 ||
        message.status != 0 ||
        (message.kind != 2 && message.kind != 4)) {
      throw FormatException(
        'STATUS 헤더 오류: opcode=0x${message.opcode.toRadixString(16)}, kind=${message.kind}, status=${message.status}; 필요 opcode=0x04, kind=2/4, status=0.',
      );
    }
    if (message.boot != expectedBoot) {
      throw FormatException(
        'STATUS boot 불일치: INFO=0x${expectedBoot.toRadixString(16)}, STATUS=0x${message.boot.toRadixString(16)}. 장치 재부팅 여부를 확인하고 다시 연결하세요.',
      );
    }
    if (message.payload.length != 64) {
      throw FormatException(
        'STATUS payload 길이 오류: 수신 ${message.payload.length}바이트, 필요 64바이트(전체 92바이트).',
      );
    }
    final b = ByteData.sublistView(message.payload);
    final n = b.getUint32(48, Endian.little);
    final d = b.getUint32(52, Endian.little);
    if (n < 1 || n > 10000 || d < 1 || d > 10000) {
      throw FormatException('STATUS 감속비 오류: 분자=$n, 분모=$d; 허용 범위는 각각 1~10000.');
    }
    return ServoStatus(
      boot: message.boot,
      token: message.token,
      state: b.getUint8(0),
      owner: b.getUint8(1),
      evidence: b.getUint16(2, Endian.little),
      session: _readU64(b, 4),
      snapshotSeq: b.getUint32(12, Endian.little),
      feedbackUs: _readU64(b, 16),
      ageUs: b.getUint32(24, Endian.little),
      targetRaw: b.getInt32(28, Endian.little),
      velocityRaw: b.getInt32(32, Endian.little),
      positionRaw: b.getInt32(36, Endian.little),
      unwrappedCounts: b.getInt64(40, Endian.little),
      ratioN: n,
      ratioD: d,
      controlword: b.getUint16(56, Endian.little),
      statusword: b.getUint16(58, Endian.little),
      driveError: b.getUint16(60, Endian.little),
      wkcWire: b.getUint16(62, Endian.little),
    );
  }

  final BigInt boot, token, session, feedbackUs;
  final int state, owner, evidence, snapshotSeq, ageUs;
  final int targetRaw, velocityRaw, positionRaw, unwrappedCounts;
  final int ratioN, ratioD, controlword, statusword, driveError, wkcWire;
  bool get feedbackValid => evidence & 0x10 != 0 && ageUs <= 400000;
  bool get offConfirmed => evidence & 1 != 0;
  bool get initConfirmed => evidence & 2 != 0;
  bool get doneConfirmed => evidence & 4 != 0;
  bool get repeatReady => evidence & 8 != 0;
  double get motorRpm => velocityRaw * 60.0 / 8388608;
  double get targetMotorRpm => targetRaw * 60.0 / 8388608;
  double get motorTurns => unwrappedCounts / 8388608;
  double get outputEstimatedRpm => motorRpm * ratioD / ratioN;
  double get outputTargetRpm => targetMotorRpm * ratioD / ratioN;
  double get outputEstimatedTurns => motorTurns * ratioD / ratioN;
  int get wkcSigned => wkcWire >= 0x8000 ? wkcWire - 0x10000 : wkcWire;
  String get stateLabel => servoStateLabel(state);
  String get ownerLabel => servoOwnerLabel(owner);
}

String servoStateLabel(int state) => switch (state) {
  0 => '미초기화',
  1 => '초기화 중',
  2 => '대기',
  3 => '준비 중',
  4 => '준비 완료',
  5 => 'OP / 서보 OFF',
  6 => '서보 ON',
  7 => '운전 중',
  8 => '정지 중',
  9 => '종료 중',
  10 => 'FAULT',
  _ => '알 수 없는 상태 ($state)',
};

String servoOwnerLabel(int owner) => switch (owner) {
  0 => '없음',
  1 => 'BLE',
  2 => 'USB',
  3 => '종료 중',
  _ => '알 수 없음 ($owner)',
};

String servoErrorLabel(int code) => switch (code) {
  0 => 'OK',
  1 => 'VERSION: 버전/종류 오류',
  2 => 'LENGTH: 메시지 길이 오류',
  3 => 'COMMAND: 지원하지 않는 명령',
  4 => 'RANGE: 범위 또는 모드 조건 불일치',
  5 => 'OWNER: 제어권 확인 필요',
  6 => 'BUSY: 처리 중',
  7 => 'STATE: 현재 상태에서 실행 불가',
  8 => 'STALE: boot/요청 ID 확인 필요',
  9 => 'CONFLICT: 요청 ID 충돌',
  10 => 'EXPIRED: 만료',
  11 => 'NOT_READY: 준비 조건 미충족',
  12 => 'DRIVE: 드라이브 오류',
  13 => 'COMM: 통신/확인 실패',
  14 => 'STOP_UNKNOWN: 정지 결과 미확정',
  15 => 'RECOVERY: 복구 실패',
  16 => 'VERIFY: 검증 실패',
  17 => 'BACKUP: 백업 식별 불일치',
  18 => 'VALUE: 기대 현재값 불일치',
  19 => 'QUEUE: 백업 슬롯/자원 한계',
  20 => 'RATE: MTU/구독 조건 미충족',
  21 => 'AUTH: 인증 오류',
  22 => 'CANCEL: 준비 취소',
  23 => 'INTERNAL: 내부 오류',
  _ => '알 수 없는 오류 ($code)',
};

class ServoParameterDefinition {
  const ServoParameterDefinition(
    this.index,
    this.label,
    this.unitLabel, {
    this.manualOnly = false,
    this.requiresInertia = false,
  });

  final int index;
  final String label, unitLabel;
  final bool manualOnly, requiresInertia;
  String get address => '0x${index.toRadixString(16).toUpperCase()}:00';
  static const all = [
    ServoParameterDefinition(0x6083, '가속도', 'raw command units/s²'),
    ServoParameterDefinition(0x6084, '감속도', 'raw command units/s²'),
    ServoParameterDefinition(0x2002, '자동 게인 조정 모드', 'mode bitfield'),
    ServoParameterDefinition(0x2101, '속도 루프 게인', '0.1 Hz', manualOnly: true),
    ServoParameterDefinition(0x2102, '속도 적분 시간', '0.1 ms', manualOnly: true),
    ServoParameterDefinition(0x2103, '속도 검출 필터', 'raw 코드', manualOnly: true),
    ServoParameterDefinition(0x2104, '토크 검출 필터', '0.01 ms', manualOnly: true),
    ServoParameterDefinition(0x2004, '부하 관성비', '%', requiresInertia: true),
  ];

  static ServoParameterDefinition byIndex(int index) =>
      all.firstWhere((item) => item.index == index);
  static const allowedModes = [0, 1, 2, 16, 17, 18, 32, 33, 34];
}

class ServoParameterValue {
  const ServoParameterValue({
    required this.definition,
    required this.value,
    required this.min,
    required this.max,
    required this.unit,
    required this.valid,
  });

  factory ServoParameterValue.parse(
    ServoMessage message, {
    required ServoParameterDefinition definition,
  }) {
    if (message.opcode != 0x40 ||
        message.kind != 2 ||
        message.status != 0 ||
        message.payload.length != 26) {
      throw const FormatException('파라미터 READ 응답이 올바르지 않습니다.');
    }
    final b = ByteData.sublistView(message.payload);
    final min = b.getInt32(16, Endian.little);
    final max = b.getInt32(20, Endian.little);
    final valid = b.getUint8(25);
    if (min > max || valid > 1) {
      throw const FormatException('파라미터 메타데이터가 올바르지 않습니다.');
    }
    return ServoParameterValue(
      definition: definition,
      value: b.getInt32(12, Endian.little),
      min: min,
      max: max,
      unit: b.getUint8(24),
      valid: valid == 1,
    );
  }

  final ServoParameterDefinition definition;
  final int value, min, max, unit;
  final bool valid;

  bool accepts(int proposed) =>
      valid &&
      proposed >= min &&
      proposed <= max &&
      proposed >= 0 &&
      proposed <= 0x7fffffff &&
      (definition.index != 0x2002 ||
          ServoParameterDefinition.allowedModes.contains(proposed));

  String format(int raw) => switch (unit) {
    1 => '$raw raw command units/s²',
    2 => '${(raw / 10).toStringAsFixed(1)} Hz',
    3 when definition.index == 0x2102 && raw == 10000 => '적분 비활성화 (raw 10000)',
    3 => '${(raw / 10).toStringAsFixed(1)} ms',
    4 => '$raw (raw 코드)',
    5 => '${(raw / 100).toStringAsFixed(2)} ms',
    6 =>
      '${switch (raw & 0xf) {
        0 => '수동',
        1 => '표준 자동',
        2 => '위치결정 자동',
        _ => '알 수 없음',
      }} / 부하 유형 ${raw >> 4} (raw $raw)',
    7 => '$raw %',
    _ => '$raw (unit $unit)',
  };
  String get formattedValue => format(value);
}

class ServoPayload {
  static Uint8List u16(int value) {
    _range(value, 0, 0xffff, 'value');
    return (ByteData(
      2,
    )..setUint16(0, value, Endian.little)).buffer.asUint8List();
  }

  static Uint8List u32(int value) {
    _range(value, 0, 0xffffffff, 'value');
    return (ByteData(
      4,
    )..setUint32(0, value, Endian.little)).buffer.asUint8List();
  }

  static Uint8List i32(int value) {
    _range(value, -0x80000000, 0x7fffffff, 'value');
    return (ByteData(
      4,
    )..setInt32(0, value, Endian.little)).buffer.asUint8List();
  }

  static Uint8List u64(BigInt value) {
    final b = ByteData(8);
    _writeU64(b, 0, value);
    return b.buffer.asUint8List();
  }

  static Uint8List readParameter(int index) =>
      Uint8List.fromList([...u16(index), 0]);
  static Uint8List writeParameter(int index, int expected, int value) =>
      Uint8List.fromList([...u16(index), 0, ...u32(expected), ...u32(value)]);
  static Uint8List ratio(int n, int d) {
    _range(n, 1, 10000, 'n');
    _range(d, 1, 10000, 'd');
    return Uint8List.fromList([...u32(n), ...u32(d)]);
  }
}
