import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:GMTTurnTableBLE/ac_servo_preparation.dart';
import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';

const _frames = {
  'mode':
      '02025200680000007b000000000000002a000000000000002400000002010000000000000000000001020002020d0000db820000030303070000000000000000',
  'pv3':
      '02025300690000007b000000000000002a000000000000002400000002010000000000000000000001020002020d0000db8200000803030f0000000000000000',
  'legacy':
      '020254006a0000007b000000000000002a000000000000002400000002010000000000000000000001030012020d0000db820000000000000100000000000000',
  'converted':
      '020254006b0000007b000000000000002a00000000000000240000000201000000000000000000000103001a020d0000db820000000000000614000000000000',
  'ready':
      '020255006c0000007b000000000000002a00000000000000240000000401000000000000000000000104002a020d0000db820000030303070000000000000000',
  'mismatch':
      '020353006d0000007b000000000000002a000000000000002400100002010000000000000000000001020102020d1000db820000030000010000000000000000',
};
Uint8List _hex(String value) => Uint8List.fromList([
  for (var i = 0; i < value.length; i += 2)
    int.parse(value.substring(i, i + 2), radix: 16),
]);
ServoInfo _info({int features = 0x7fff, int minor = 3}) => ServoInfo(
  major: 2,
  minor: minor,
  maxMessage: 220,
  boot: BigInt.from(123),
  features: features,
  motorLimitMrpm: 450000,
);
ServoMessage _frame(String name) => ServoMessage.decode(_hex(_frames[name]!));
ServoPreparationResult _parse(String name) =>
    ServoPreparationResult.parse(_frame(name), info: _info());
ServoMessage _changed(String name, void Function(Uint8List) change) {
  final m = _frame(name);
  final p = Uint8List.fromList(m.payload);
  change(p);
  return ServoMessage(
    kind: m.kind,
    opcode: m.opcode,
    requestId: m.requestId,
    boot: m.boot,
    token: m.token,
    status: m.status,
    payload: p,
  );
}

void main() {
  test(
    'conditional initialization uses bit14 and protocol rather than all-feature equality',
    () {
      expect(_info().supportsConditionalInitialization, isTrue);
      expect(_info(features: 0x4001).supportsConditionalInitialization, isTrue);
      expect(
        _info(features: 0x3fff).supportsConditionalInitialization,
        isFalse,
      );
      expect(_info(minor: 2).supportsConditionalInitialization, isFalse);
    },
  );
  test(
    'published mode-read and PV3-write packets keep validity and write-attempt distinct',
    () {
      final read = _parse('mode');
      expect(read.dataKind, 2);
      expect([read.modeBefore, read.modeAfter, read.modeDisplay], [3, 3, 3]);
      expect(read.modeWriteAttempted, isFalse);
      final write = _parse('pv3');
      expect([write.modeBefore, write.modeAfter, write.modeDisplay], [8, 3, 3]);
      expect(write.modeWriteAttempted, isTrue);
      expect(write.modeCode, 0);
    },
  );
  test(
    'query LEGACY is not target-ready; converted response records20 writes',
    () {
      final legacy = _parse('legacy');
      expect(legacy.message.kind, 2);
      expect(legacy.mappingCode, 1);
      expect(legacy.legacyMappingConfirmed, isTrue);
      expect(legacy.targetMappingMatched, isFalse);
      expect(legacy.mappingWriteAttempts, 0);
      final converted = _parse('converted');
      expect(converted.mappingCode, 6);
      expect(converted.mappingWriteAttempts, 20);
      expect(converted.targetMappingMatched, isTrue);
      expect(converted.initClosed, isTrue);
    },
  );
  test('PREPARE_OFF result isREADY, newSDO modes and communication-proof', () {
    final ready = _parse('ready');
    expect(ready.message.payload[0], 4);
    expect(ready.dataKind, 4);
    expect(ready.communicationPrepared, isTrue);
    expect(ready.targetMappingMatched, isTrue);
    expect(ready.ownerReleased, isFalse);
    expect(ready.initClosed, isTrue);
  });
  test('expected mismatch remainsfailed with partial valid mode data', () {
    final failed = _parse('mismatch');
    expect(failed.message.kind, 3);
    expect(failed.message.status, 16);
    expect(failed.ttCode, 16);
    expect(failed.modeCode, 1);
    expect(failed.modeBefore, 3);
    expect(failed.modeAfter, isNull);
    expect(failed.modeDisplay, isNull);
    expect(failed.modeWriteAttempted, isFalse);
  });
  test('MODE_READ rejects write-attempt flag and corrupt valid bits', () {
    for (final value in [0x0f, 0x17]) {
      expect(
        () => ServoPreparationResult.parse(
          _changed('mode', (p) => p[27] = value),
          info: _info(),
        ),
        throwsFormatException,
      );
    }
  });
  test(
    'short errors are not success bodies and wrong dataKind cannot cross commands',
    () {
      for (final opcode in [0x52, 0x53, 0x54, 0x55]) {
        final m = _frame('mode');
        final short = ServoMessage(
          kind: 3,
          opcode: opcode,
          requestId: 1,
          boot: m.boot,
          token: m.token,
          status: 6,
          payload: List.filled(12, 0),
        );
        expect(
          () => ServoPreparationResult.parse(short, info: _info()),
          throwsFormatException,
        );
      }
      expect(
        () => ServoPreparationResult.parse(
          _changed('mode', (p) => p[13] = 3),
          info: _info(),
        ),
        throwsFormatException,
      );
    },
  );
  test(
    'INITIALIZE failure may include inner recovery data without becoming RECOVER success',
    () {
      final source = _frame('mismatch');
      final p = Uint8List.fromList(source.payload)..[13] = 1;
      final m = ServoMessage(
        kind: 3,
        opcode: 0x10,
        requestId: 4,
        boot: source.boot,
        token: source.token,
        status: source.status,
        payload: p,
      );
      final failed = ServoPreparationResult.parse(m, info: _info());
      expect(failed.message.opcode, 0x10);
      expect(failed.message.kind, 3);
      expect(failed.dataKind, 1);
    },
  );
}
