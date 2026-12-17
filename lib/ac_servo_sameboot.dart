import 'dart:typed_data';

import 'ac_servo_protocol.dart';

BigInt _u64(ByteData data, int offset) =>
    BigInt.from(data.getUint32(offset, Endian.little)) |
    (BigInt.from(data.getUint32(offset + 4, Endian.little)) << 32);

String servoSameBootReasonLabel(int reason) => switch (reason) {
  0 => 'OK',
  1 => 'UNOBSERVED · 동일 boot 종료 근거 없음',
  2 => 'BINDING · 세션·세대·epoch 불일치',
  3 => 'USED · 시도 사용 또는 단계 순서 불일치',
  4 => 'OWNER · 소유권 충돌',
  5 => 'REFERENCES · 진행 참조 또는 슬롯 귀속 미확인',
  6 => 'STOP · Ethernet/MAC 정지 실패',
  7 => 'DRAIN · callback 종료 확인 실패',
  8 => 'RESTART · 통신 경로 재개 실패',
  9 => 'READ · 새 장치 관찰 실패',
  10 => 'RESTORE · phase28 원복 실패',
  11 => 'FINISH · 최종 종료 검증 실패',
  12 => 'TIMEOUT · P4 실행 시간 초과',
  13 => 'JOURNAL · 저널 검증 실패',
  _ => 'unknown ($reason)',
};

/// A stored, sequential observation. Its valid bits do not establish freshness
/// at the phone's current time, or a simultaneous PDO measurement.
class ServoSameBootResult {
  ServoSameBootResult._(this.message, this._data, this.observations);

  factory ServoSameBootResult.parse(
    ServoMessage message, {
    required ServoInfo info,
  }) {
    if (!info.supportsSameBootResynchronization ||
        ![0x56, 0x57].contains(message.opcode) ||
        ![2, 3].contains(message.kind) ||
        message.requestId == 0 ||
        message.boot != info.boot ||
        (message.kind == 2 && message.status != 0) ||
        (message.kind == 3 && message.status != 15)) {
      throw const FormatException('동일 boot 최종 응답 헤더 또는 지원 기능 오류');
    }
    if (message.payload.length != 180) {
      throw FormatException(
        '동일 boot payload 길이 오류: ${message.payload.length}, 필요 180.',
      );
    }
    final data = ByteData.sublistView(Uint8List.fromList(message.payload), 12);
    if (data.getUint8(0) != 1 ||
        data.getUint8(1) > 6 ||
        data.getUint8(2) > 13 ||
        data.getUint8(3) > 13 ||
        (message.kind == 2 && data.getUint8(2) != 0) ||
        (message.kind == 3 && data.getUint8(2) == 0) ||
        ![0, 7].contains(data.getUint8(33))) {
      throw const FormatException('동일 boot schema·단계·사유·완료 증거 오류');
    }
    for (final offset in [28, 29, 31, 32, 34, 35, 41]) {
      if (data.getUint8(offset) > 1) {
        throw const FormatException('동일 boot boolean 필드 오류');
      }
    }
    if (data.getUint8(41) == 1 && data.getUint8(42) & ~3 != 0) {
      throw const FormatException('동일 boot 이전 보호 flags 오류');
    }
    for (var offset = 43; offset < 56; offset++) {
      if (data.getUint8(offset) != 0) {
        throw const FormatException('동일 boot reserved 필드 오류');
      }
    }
    final observations = <ServoSameBootObservation>[];
    for (var index = 0; index < 7; index++) {
      observations.add(ServoSameBootObservation._parse(data, index));
    }
    return ServoSameBootResult._(
      message,
      data,
      List.unmodifiable(observations),
    );
  }

  final ServoMessage message;
  final ByteData _data;
  final List<ServoSameBootObservation> observations;
  int get stage => _data.getUint8(1);
  int get reason => _data.getUint8(2);
  int get storedFailureReason => _data.getUint8(3);
  int get generation => _data.getUint32(4, Endian.little);
  BigInt get failedSession => _u64(_data, 8);
  int get epoch => _data.getUint32(16, Endian.little);
  BigInt get actionStartedUs => _u64(_data, 20);
  bool get terminationValid => _data.getUint8(28) == 1;
  bool get previousOwnerReleased => _data.getUint8(29) == 1;
  int get pendingSlot => _data.getUint8(30);
  bool get pending => _data.getUint8(31) == 1;
  bool get attempted => _data.getUint8(32) == 1;
  int get proof => _data.getUint8(33);
  bool get quarantine => _data.getUint8(34) == 1;
  bool get frameFault => _data.getUint8(35) == 1;
  int get nicEpoch => _data.getUint32(36, Endian.little);
  int get lowerStage => _data.getUint8(40);
  int? get originalProtectionFlags =>
      _data.getUint8(41) == 1 ? _data.getUint8(42) : null;
  String get reasonLabel => servoSameBootReasonLabel(reason);
  String get storedFailureReasonLabel =>
      servoSameBootReasonLabel(storedFailureReason);
  String get stageLabel => switch (stage) {
    0 => 'IDLE · 미실행',
    1 => 'QUIESCING · 이전 통신 종료',
    2 => 'TRANSPORT · 통신 경로 재동기화',
    3 => 'OBSERVED · 관찰 완료, 복원 미완료',
    4 => 'RESTORING · 설정·상태 원복',
    5 => 'DONE · 종료 완료',
    6 => 'FAILED · 실행 실패',
    _ => 'unknown',
  };

  /// Only the failure binding from this response is used. The second action
  /// must use the new epoch returned by the completed first action.
  Uint8List stepPayload(int action) {
    RangeError.checkValueInInterval(action, 0, 1, 'action');
    final bytes = ByteData(17)
      ..setUint8(0, action)
      ..setUint32(
        1,
        (failedSession & BigInt.from(0xffffffff)).toInt(),
        Endian.little,
      )
      ..setUint32(5, (failedSession >> 32).toInt(), Endian.little)
      ..setUint32(9, generation, Endian.little)
      ..setUint32(13, epoch, Endian.little);
    return bytes.buffer.asUint8List();
  }
}

class ServoSameBootObservation {
  ServoSameBootObservation._(this._data, this.index);
  factory ServoSameBootObservation._parse(ByteData data, int index) {
    final offset = 56 + index * 16;
    final valid = data.getUint8(offset + 6);
    final source = data.getUint8(offset + 7);
    if (valid > 1 ||
        source > 2 ||
        (valid == 1 && source != (index == 0 ? 1 : 2))) {
      throw const FormatException('동일 boot 관찰 valid·출처 오류');
    }
    return ServoSameBootObservation._(data, index);
  }

  final ByteData _data;
  final int index;
  int get _offset => 56 + index * 16;
  String get name =>
      const ['AL', '603F', '6041', '6040', '60FF', '606C', '6064'][index];
  bool get valid => _data.getUint8(_offset + 6) == 1;
  int? get raw => valid ? _data.getUint32(_offset, Endian.little) : null;
  int? get value => !valid
      ? null
      : index >= 4
      ? _data.getInt32(_offset, Endian.little)
      : raw;
  int get error => _data.getUint16(_offset + 4, Endian.little);
  int get source => _data.getUint8(_offset + 7);
  BigInt? get observedUs {
    // A failed read can still have a recorded completion time. The timestamp
    // never promotes the raw value to valid; zero means no recorded time.
    final time = _u64(_data, _offset + 8);
    return time == BigInt.zero ? null : time;
  }
}
