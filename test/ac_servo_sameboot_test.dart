import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';
import 'package:GMTTurnTableBLE/ac_servo_sameboot.dart';

final _packets = Map<String, dynamic>.from(
  jsonDecode(File('test/fixtures/sameboot_packets.json').readAsStringSync())
      as Map,
);
Uint8List _hex(String text) => Uint8List.fromList([
  for (var i = 0; i < text.length; i += 2)
    int.parse(text.substring(i, i + 2), radix: 16),
]);
ServoMessage _packet(String name) =>
    ServoMessage.decode(_hex(_packets[name] as String));
ServoInfo _info(ServoMessage m, {int features = 0xfff, int minor = 3}) =>
    ServoInfo(
      major: 2,
      minor: minor,
      maxMessage: 220,
      boot: m.boot,
      features: features,
      motorLimitMrpm: 450000,
    );
ServoSameBootResult _parse(ServoMessage m) =>
    ServoSameBootResult.parse(m, info: _info(m));
ServoMessage _changed(void Function(ByteData) change) {
  final original = _packet('status-completed');
  final payload = Uint8List.fromList(original.payload);
  change(ByteData.sublistView(payload, 12));
  return ServoMessage(
    kind: 2,
    opcode: original.opcode,
    requestId: original.requestId,
    boot: original.boot,
    token: original.token,
    payload: payload,
  );
}

void main() {
  test(
    'failed SDO keeps its completion timestamp without a valid raw value',
    () {
      final result = _parse(
        _changed((d) {
          d.setUint16(56 + 16 + 4, 9, Endian.little);
          d.setUint8(56 + 16 + 7, 2);
          d.setUint32(56 + 16 + 8, 123, Endian.little);
        }),
      );
      final failed = result.observations[1];
      expect(failed.valid, isFalse);
      expect(failed.value, isNull);
      expect(failed.raw, isNull);
      expect(failed.error, 9);
      expect(failed.source, 2);
      expect(failed.observedUs, BigInt.from(123));
    },
  );

  test('published failed restore preserves its own and stored reason', () {
    final failure = _parse(_packet('restore-error-example'));
    expect(failure.message.kind, 3);
    expect(failure.message.status, 15);
    expect(failure.stage, 6);
    expect(failure.reason, 10);
    expect(failure.storedFailureReason, 10);
    expect(failure.proof, 0);
    expect(failure.frameFault, isTrue);
  });

  test(
    'published synthetic requests encode exact action bindings and new epoch',
    () {
      final status = _parse(_packet('status-completed'));
      expect(status.generation, 1234);
      expect(status.failedSession, BigInt.parse('1230066625199609624'));
      expect(status.epoch, 1);
      expect(status.terminationValid, isTrue);
      expect(status.previousOwnerReleased, isTrue);
      expect(status.pendingSlot, 10);
      expect(status.pending, isTrue);
      expect(status.attempted, isFalse);
      expect(status.originalProtectionFlags, 3);
      expect(status.stepPayload(0), _packet('observe-request').payload);
      final observed = _parse(_packet('observe-completed'));
      expect(observed.stage, 3);
      expect(observed.epoch, 2);
      expect(observed.proof, 0);
      expect(observed.attempted, isTrue);
      expect(observed.stepPayload(1), _packet('restore-request').payload);
      final done = _parse(_packet('restore-completed'));
      expect(done.stage, 5);
      expect(done.proof, 7);
      expect(done.quarantine, isFalse);
      expect(done.frameFault, isFalse);
      // These synthetic examples contain no successful device observations.
      expect(
        done.observations.every((o) => !o.valid && o.value == null),
        isTrue,
      );
    },
  );

  test('all published logical messages survive MTU23 fragmentation', () {
    for (final name in _packets.keys) {
      final bytes = _hex(_packets[name] as String);
      final assembler = ServoReassembler();
      Uint8List? decoded;
      for (final fragment in ServoFragmenter.fragment(bytes, messageId: 1)) {
        decoded = assembler.add(fragment);
      }
      expect(decoded, bytes, reason: name);
      expect(ServoMessage.decode(decoded!).encode(), bytes);
    }
  });

  test(
    'invalid zero observations stay unknown; raw signed and u64 times are exact',
    () {
      final result = _parse(
        _changed((d) {
          // Invalid raw debris cannot turn into a valid zero or fresh value.
          d.setUint32(56, 0xfeed, Endian.little);
          for (var i = 1; i < 7; i++) {
            final offset = 56 + i * 16;
            d.setUint32(offset, 0xffffffff, Endian.little);
            d.setUint8(offset + 6, 1);
            d.setUint8(offset + 7, 2);
            d.setUint32(offset + 8, 0xffffffff, Endian.little);
            d.setUint32(offset + 12, 0xffffffff, Endian.little);
          }
        }),
      );
      expect(result.observations[0].raw, isNull);
      expect(result.observations[0].observedUs, isNull);
      expect(result.observations[1].value, 0xffffffff);
      expect(result.observations[4].value, -1);
      expect(result.observations[4].raw, 0xffffffff);
      expect(
        result.observations[4].observedUs,
        (BigInt.one << 64) - BigInt.one,
      );
      expect(result.observations.map((v) => v.name), [
        'AL',
        '603F',
        '6041',
        '6040',
        '60FF',
        '606C',
        '6064',
      ]);
    },
  );

  test('input mutation cannot alter parsed snapshot or generated binding', () {
    final original = _packet('status-completed');
    final result = _parse(original);
    original.payload.fillRange(12, 180, 0);
    expect(result.generation, 1234);
    expect(result.stepPayload(0), _packet('observe-request').payload);
  });

  test('short pre-dispatch errors are not interpreted as 168byte data', () {
    final m = _packet('status-completed');
    final short = ServoMessage(
      kind: 3,
      opcode: 0x57,
      requestId: 10,
      boot: m.boot,
      token: m.token,
      status: 6,
      payload: List.filled(12, 0),
    );
    expect(() => _parse(short), throwsFormatException);
    expect(short.status, 6);
  });

  test('unsupported feature, wrong boot, opcode, header, length rejected', () {
    final m = _packet('status-completed');
    expect(
      () => ServoSameBootResult.parse(m, info: _info(m, features: 0x7ff)),
      throwsFormatException,
    );
    expect(
      () => ServoSameBootResult.parse(m, info: _info(m, minor: 2)),
      throwsFormatException,
    );
    for (final message in [
      ServoMessage(
        kind: 1,
        opcode: 0x56,
        requestId: 10,
        boot: m.boot,
        token: m.token,
        payload: m.payload,
      ),
      ServoMessage(
        kind: 2,
        opcode: 0x51,
        requestId: 10,
        boot: m.boot,
        token: m.token,
        payload: m.payload,
      ),
      ServoMessage(
        kind: 2,
        opcode: 0x56,
        requestId: 0,
        boot: m.boot,
        token: m.token,
        payload: m.payload,
      ),
      ServoMessage(
        kind: 2,
        opcode: 0x56,
        requestId: 10,
        boot: m.boot,
        token: m.token,
        payload: m.payload.sublist(0, 179),
      ),
    ]) {
      expect(() => _parse(message), throwsFormatException);
    }
    final wrong = ServoMessage(
      kind: 2,
      opcode: 0x56,
      requestId: 10,
      boot: m.boot + BigInt.one,
      token: m.token,
      payload: m.payload,
    );
    expect(
      () => ServoSameBootResult.parse(wrong, info: _info(m)),
      throwsFormatException,
    );
  });

  test(
    'schema, reserved, boolean, source, stage, reason and proof reject corruption',
    () {
      for (final corruption in <void Function(ByteData)>[
        (d) => d.setUint8(0, 2),
        (d) => d.setUint8(1, 7),
        (d) => d.setUint8(2, 14),
        (d) => d.setUint8(2, 2),
        (d) => d.setUint8(3, 14),
        (d) => d.setUint8(28, 2),
        (d) => d.setUint8(33, 1),
        (d) => d.setUint8(42, 4),
        (d) => d.setUint8(43, 1),
        (d) => d.setUint8(62, 2),
        (d) {
          d.setUint8(62, 1);
          d.setUint8(63, 2);
        },
      ]) {
        expect(() => _parse(_changed(corruption)), throwsFormatException);
      }
    },
  );

  test('request reason and stored failure reason remain independent', () {
    final result = _parse(
      _changed((d) {
        d.setUint8(3, 9);
        d.setUint8(41, 0);
      }),
    );
    expect(result.reasonLabel, 'OK');
    expect(result.storedFailureReasonLabel, contains('READ'));
    expect(result.originalProtectionFlags, isNull);
    expect(() => result.stepPayload(2), throwsRangeError);
  });
}
