import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:GMTTurnTableBLE/ac_servo_preparation.dart';
import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';

final _boot = BigInt.parse('7970414508562534212');
const _actual =
    '0a010000e41f22d4a08ce91c01000000011c00001f86000000000000000000000000010101010100000001010100040000010000000000000000000000000000000000000000000000000000';

ServoInfo _info(int features) => ServoInfo(
  major: 2,
  minor: 3,
  maxMessage: 220,
  boot: _boot,
  features: features,
  motorLimitMrpm: 450000,
);

ServoMessage _message({
  int opcode = 0x51,
  int features = 0x7ff,
  int kind = 2,
  int status = 0,
  void Function(Uint8List)? change,
}) {
  final bytes = Uint8List.fromList([
    for (var i = 0; i < _actual.length; i += 2)
      int.parse(_actual.substring(i, i + 2), radix: 16),
  ]);
  final payload = Uint8List.fromList(
    bytes.take(opcode == 0x51 && features & 0x200 != 0 ? 76 : 36).toList(),
  );
  if (opcode == 0x50) payload[13] = 1;
  ByteData.sublistView(payload).setUint16(18, status, Endian.little);
  change?.call(payload);
  return ServoMessage(
    kind: kind,
    opcode: opcode,
    requestId: 2,
    boot: _boot,
    token: BigInt.from(3),
    payload: payload,
    status: status,
  );
}

void main() {
  test('actual bit9 response decodes one occupied slot at index10', () {
    final result = ServoPreparationResult.parse(_message(), info: _info(0x7ff));
    expect(result.message.payload.length, 76);
    expect(result.journalLabel, 'ACTIVE');
    expect(result.generation, 34335);
    expect(result.phase, 28);
    expect(result.quarantine, isTrue);
    expect(result.frameFault, isTrue);
    expect(result.bootJournalLocked, isFalse);
    expect(result.siiFault, isFalse);
    final transport = result.transport!;
    expect(transport.valid, isTrue);
    expect(transport.soemPresent, isTrue);
    expect(transport.owner, 0);
    expect(transport.seedReady, isTrue);
    expect(transport.frameFaultLatched, isTrue);
    expect(transport.usedSlotCount, 1);
    expect(transport.slotBitmap, 0x400);
    expect(transport.usedSlotIndices, [10]);
    expect(transport.effectiveFrameFault, isTrue);
    expect(transport.observationUsed, isFalse);
    expect(transport.observationReason, 0);
    expect(result.modeBefore, isNull);
    expect(result.modeAfter, isNull);
    expect(result.modeDisplay, isNull);
    expect(result.firstFailure!.observed, isFalse);
    expect(result.firstFailure!.status, isNull);
    expect(result.lastRecoveryFailure!.requestId, isNull);
  });

  test('bit8 status36 and bit9 recovery36 keep their own result shapes', () {
    final old = ServoPreparationResult.parse(
      _message(features: 0x1ff),
      info: _info(0x1ff),
    );
    expect(old.transport, isNull);
    expect(old.firstFailure, isNull);
    final recovery = ServoPreparationResult.parse(
      _message(opcode: 0x50),
      info: _info(0x7ff),
    );
    expect(recovery.dataKind, 1);
    expect(recovery.message.payload.length, 36);
    expect(recovery.transport, isNull);
  });

  test(
    'invalid transport data is unknown even when raw fields look usable',
    () {
      final result = ServoPreparationResult.parse(
        _message(
          change: (p) {
            p[12 + 25] = 0;
            p[12 + 26] = 255;
          },
        ),
        info: _info(0x7ff),
      );
      final t = result.transport!;
      expect(t.valid, isFalse);
      expect(t.soemPresent, isNull);
      expect(t.owner, isNull);
      expect(t.seedReady, isNull);
      expect(t.usedSlotCount, isNull);
      expect(t.slotBitmap, isNull);
      expect(t.usedSlotIndices, isNull);
      expect(t.effectiveFrameFault, isNull);
    },
  );

  test('failure records expose observed metadata and gate stage/detail', () {
    final result = ServoPreparationResult.parse(
      _message(
        change: (p) {
          final b = ByteData.sublistView(p);
          p[52] = 1;
          p[53] = 1;
          b.setUint16(54, 0x50, Endian.little);
          b.setUint32(56, 0xffffffff, Endian.little);
          b.setUint16(60, 15, Endian.little);
          p[62] = 7;
          p[63] = 4;
          p[64] = 2;
          p[65] = 255;
        },
      ),
      info: _info(0x7ff),
    );
    expect(result.firstFailure!.opcode, 0x50);
    expect(result.firstFailure!.requestId, 0xffffffff);
    expect(result.firstFailure!.status, 15);
    expect(result.firstFailure!.stage, 7);
    expect(result.firstFailure!.detail, 4);
    expect(result.lastRecoveryFailure!.recordState, 2);
    expect(result.lastRecoveryFailure!.status, isNull);
    expect(result.lastRecoveryFailure!.stage, isNull);
  });

  test(
    'mode valid bits and signed values are independent of transport valid',
    () {
      final result = ServoPreparationResult.parse(
        _message(
          change: (p) {
            p[24] = 255;
            p[25] = 3;
            p[26] = 8;
            p[27] = 5;
          },
        ),
        info: _info(0x7ff),
      );
      expect(result.modeBefore, -1);
      expect(result.modeAfter, isNull);
      expect(result.modeDisplay, 8);
    },
  );

  test(
    'parsed protection evidence does not change with exposed raw payload',
    () {
      final response = _message();
      final result = ServoPreparationResult.parse(response, info: _info(0x7ff));
      response.payload[34] = 0;
      response.payload[44] = 0;
      expect(result.quarantine, isTrue);
      expect(result.transport!.usedSlotCount, 1);
    },
  );

  for (final scenario in [
    'length',
    'schema',
    'kind',
    'ttcode',
    'diag-schema',
    'diag-valid',
    'boolean',
    'record',
  ]) {
    test('rejects malformed $scenario without interpreting unknown data', () {
      final response = _message(
        change: (p) {
          switch (scenario) {
            case 'length':
              break;
            case 'schema':
              p[12] = 2;
            case 'kind':
              p[13] = 1;
            case 'ttcode':
              p[18] = 15;
            case 'diag-schema':
              p[36] = 2;
            case 'diag-valid':
              p[37] = 2;
            case 'boolean':
              p[38] = 2;
            case 'record':
              p[52] = 3;
          }
        },
      );
      final malformed = scenario == 'length'
          ? ServoMessage(
              kind: 2,
              opcode: 0x51,
              requestId: 2,
              boot: _boot,
              token: BigInt.from(3),
              payload: response.payload.take(75).toList(),
            )
          : response;
      expect(
        () => ServoPreparationResult.parse(malformed, info: _info(0x7ff)),
        throwsFormatException,
      );
    });
  }

  test(
    'capability controls exact length and no opcode borrows another shape',
    () {
      expect(
        () => ServoPreparationResult.parse(_message(), info: _info(0xff)),
        throwsFormatException,
      );
      expect(
        () => ServoPreparationResult.parse(_message(), info: _info(0x1ff)),
        throwsFormatException,
      );
      expect(
        () => ServoPreparationResult.parse(
          _message(features: 0x1ff),
          info: _info(0x7ff),
        ),
        throwsFormatException,
      );
      final wrongOpcode = ServoMessage(
        kind: 2,
        opcode: 0x50,
        requestId: 2,
        boot: _boot,
        token: BigInt.from(3),
        payload: _message().payload,
      );
      expect(
        () => ServoPreparationResult.parse(wrongOpcode, info: _info(0x7ff)),
        throwsFormatException,
      );
    },
  );
}
