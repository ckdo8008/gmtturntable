import 'dart:typed_data';

import 'ac_servo_protocol.dart';

/// Preparation API data. Transport observations and STATUS are separate
/// cached snapshots; neither establishes a fresh physical drive measurement.
class ServoPreparationResult {
  ServoPreparationResult._(
    this.message,
    this._data,
    this.transport,
    this.firstFailure,
    this.lastRecoveryFailure,
  );

  factory ServoPreparationResult.parse(
    ServoMessage message, {
    required ServoInfo info,
  }) {
    if (!info.supportsPreparation) {
      throw const FormatException('복구·준비 응답 기능이 광고되지 않았습니다.');
    }
    const dataKinds = {
      0x10: 1,
      0x50: 1,
      0x51: 0,
      0x52: 2,
      0x53: 2,
      0x54: 3,
      0x55: 4,
    };
    if (!dataKinds.containsKey(message.opcode) ||
        ![2, 3].contains(message.kind) ||
        message.requestId == 0 ||
        message.boot != info.boot ||
        (message.kind == 2 && message.status != 0) ||
        (message.kind == 3 && message.status == 0) ||
        (message.opcode == 0x10 && message.kind != 3)) {
      throw const FormatException('복구·준비 최종 응답 헤더가 올바르지 않습니다.');
    }
    final diagnostics =
        message.opcode == 0x51 && info.supportsPreparationDiagnostics;
    final length = diagnostics ? 76 : 36;
    if (message.payload.length != length) {
      throw FormatException(
        '복구·준비 payload 길이 오류: ${message.payload.length}, 필요 $length.',
      );
    }
    final data = ByteData.sublistView(Uint8List.fromList(message.payload), 12);
    if (data.getUint8(0) != 1 ||
        data.getUint8(1) != dataKinds[message.opcode] ||
        data.getUint16(6, Endian.little) != message.status ||
        data.getUint8(4) > 3 ||
        data.getUint8(21) > 1 ||
        data.getUint8(22) > 1 ||
        data.getUint8(23) > 1) {
      throw const FormatException('복구·준비 schema·종류·결과 또는 보호 필드 오류');
    }
    if ([0x52, 0x53, 0x54, 0x55].contains(message.opcode)) {
      if (data.getUint8(15) & ~0x0f != 0 ||
          (message.opcode == 0x52 && data.getUint8(15) & 8 != 0)) {
        throw const FormatException('모드 valid 또는 읽기 응답의 write_attempted 오류');
      }
    }
    return ServoPreparationResult._(
      message,
      data,
      diagnostics ? ServoPreparationTransportSnapshot._parse(data) : null,
      diagnostics ? ServoPreparationFailureRecord._parse(data, 40) : null,
      diagnostics ? ServoPreparationFailureRecord._parse(data, 52) : null,
    );
  }

  final ServoMessage message;
  final ByteData _data;
  final ServoPreparationTransportSnapshot? transport;
  final ServoPreparationFailureRecord? firstFailure, lastRecoveryFailure;
  int get schema => _data.getUint8(0);
  int get dataKind => _data.getUint8(1);
  int get stage => _data.getUint8(2);
  int get flags => _data.getUint8(3);
  int get journal => _data.getUint8(4);
  int get phase => _data.getUint8(5);
  int get ttCode => _data.getUint16(6, Endian.little);
  int get generation => _data.getUint32(8, Endian.little);
  int? get modeBefore => _mode(12, 1);
  int? get modeAfter => _mode(13, 2);
  int? get modeDisplay => _mode(14, 4);
  int? _mode(int offset, int mask) =>
      (_data.getUint8(15) & mask) != 0 ? _data.getInt8(offset) : null;
  int get detail => _data.getUint8(16);
  int get modeCode => stage;
  int get mappingCode => detail;
  bool get modeWriteAttempted => _data.getUint8(15) & 8 != 0;
  int get mappingWriteAttempts => _data.getUint8(17);
  int get mismatchIndex => _data.getUint16(18, Endian.little);
  int get mismatchSubIndex => _data.getUint8(20);
  bool get ownerReleased => _data.getUint8(21) == 1;
  bool get quarantine => _data.getUint8(22) == 1;
  bool get frameFault => _data.getUint8(23) == 1;
  bool get doneNoOp => flags & 1 != 0;
  bool get initClosed => flags & 2 != 0;
  bool get targetMappingMatched => flags & 8 != 0;
  bool get legacyMappingConfirmed => flags & 16 != 0;
  bool get communicationPrepared => flags & 32 != 0;
  bool get bootJournalLocked => flags & 0x40 != 0;
  bool get siiFault => flags & 0x80 != 0;
  String get journalLabel => switch (journal) {
    0 => 'EMPTY',
    1 => 'ACTIVE',
    2 => 'DONE',
    3 => 'ERROR',
    _ => 'unknown',
  };
}

class ServoPreparationTransportSnapshot {
  ServoPreparationTransportSnapshot._(this._data);
  factory ServoPreparationTransportSnapshot._parse(ByteData data) {
    if (data.getUint8(24) != 1 || data.getUint8(25) > 1) {
      throw const FormatException('transport 진단 schema 또는 valid 오류');
    }
    if (data.getUint8(25) == 1) {
      for (final offset in [26, 27, 30, 31, 37]) {
        if (data.getUint8(offset) > 1) {
          throw const FormatException('유효 transport 진단의 boolean 필드 오류');
        }
      }
    }
    return ServoPreparationTransportSnapshot._(data);
  }
  final ByteData _data;
  bool get valid => _data.getUint8(25) == 1;
  int? _value(int offset) => valid ? _data.getUint8(offset) : null;
  bool? _flag(int offset) => valid ? _data.getUint8(offset) == 1 : null;
  bool? get soemPresent => _flag(26);
  bool? get observationUsed => _flag(27);
  int? get observationReason => _value(28);
  int? get owner => _value(29);
  bool? get seedReady => _flag(30);
  bool? get frameFaultLatched => _flag(31);
  int? get usedSlotCount => _value(32);
  int? get slotBitmap => valid ? _data.getUint32(33, Endian.little) : null;
  bool? get effectiveFrameFault => _flag(37);
  List<int>? get usedSlotIndices {
    final bitmap = slotBitmap;
    if (bitmap == null) return null;
    return [
      for (var bit = 0; bit < 32; bit++)
        if (bitmap & (1 << bit) != 0) bit,
    ];
  }
}

class ServoPreparationFailureRecord {
  ServoPreparationFailureRecord._(this._data, this._offset);
  factory ServoPreparationFailureRecord._parse(ByteData data, int offset) {
    if (data.getUint8(offset) > 2 ||
        (data.getUint8(offset) == 1 && data.getUint8(offset + 1) > 1)) {
      throw const FormatException('실패 이력의 상태 또는 stage/detail valid 오류');
    }
    return ServoPreparationFailureRecord._(data, offset);
  }
  final ByteData _data;
  final int _offset;
  int get recordState => _data.getUint8(_offset);
  bool get observed => recordState == 1;
  bool get stageDetailValid => observed && _data.getUint8(_offset + 1) == 1;
  int? get opcode =>
      observed ? _data.getUint16(_offset + 2, Endian.little) : null;
  int? get requestId =>
      observed ? _data.getUint32(_offset + 4, Endian.little) : null;
  int? get status =>
      observed ? _data.getUint16(_offset + 8, Endian.little) : null;
  int? get stage => stageDetailValid ? _data.getUint8(_offset + 10) : null;
  int? get detail => stageDetailValid ? _data.getUint8(_offset + 11) : null;
}
