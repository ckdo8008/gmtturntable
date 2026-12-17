import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';

Uint8List hex(String input) => Uint8List.fromList(
  input
      .trim()
      .split(RegExp(r'\s+'))
      .map((part) => int.parse(part, radix: 16))
      .toList(),
);

final boot = BigInt.parse('0102030405060708', radix: 16);
final token = BigInt.parse('1122334455667788', radix: 16);

// Synthetic wire examples in Android BLE 2.2, not hardware captures.
Uint8List statusExample() => hex(
  '02 04 04 00 00 00 00 00 08 07 06 05 04 03 02 01 '
  '01 00 00 00 00 00 00 00 40 00 00 00 07 01 10 00 '
  '09 00 00 00 00 00 00 00 32 00 00 00 40 42 0f 00 '
  '00 00 00 00 e8 03 00 00 ab aa 6a 00 ab aa 6a 00 '
  '00 00 80 00 00 00 80 00 00 00 00 00 0a 00 00 00 '
  '01 00 00 00 0f 00 27 06 00 00 03 00',
);

ServoMessage request({BigInt? requestBoot, BigInt? requestToken}) =>
    ServoMessage(
      kind: 0,
      opcode: 0x22,
      requestId: 203,
      boot: requestBoot ?? boot,
      token: requestToken ?? token,
      payload: ServoPayload.i32(5000000),
    );

void main() {
  group('INFO capability discovery', () {
    test('reads the 20-byte INFO and ignores unknown feature bits', () {
      final raw = hex(
        '02 02 dc 00 08 07 06 05 04 03 02 01 7f 80 00 00 d0 dd 06 00',
      );
      final info = ServoInfo.parse(raw);
      expect(info.boot, boot);
      expect(info.maxMessage, 220);
      expect(info.motorLimitMrpm, 450000);
      expect(info.supportsControl, isTrue);
      expect(info.supportsParameters, isTrue);
      expect(info.supportsBackup, isTrue);
      expect(info.supportsTelemetry, isTrue);
      expect(info.supportsRecovery, isTrue);
      expect(info.supportsIndependentOperation, isTrue);
      expect(info.supportsInertia, isTrue);
      expect(info.supportsCustomStart, isTrue);
      raw[12] = 0x3f;
      expect(ServoInfo.parse(raw).supportsInertia, isFalse);
    });

    test('rejects truncated, unsupported and impossible INFO', () {
      final raw = hex(
        '02 02 dc 00 08 07 06 05 04 03 02 01 7f 00 00 00 d0 dd 06 00',
      );
      expect(() => ServoInfo.parse(raw.sublist(1)), throwsFormatException);
      raw[0] = 1;
      expect(() => ServoInfo.parse(raw), throwsFormatException);
      raw[0] = 2;
      raw[2] = 28;
      expect(() => ServoInfo.parse(raw), throwsFormatException);
    });

    test(
      'INFO errors identify received length, version and maximum message',
      () {
        final raw = hex(
          '02 02 dc 00 08 07 06 05 04 03 02 01 7f 00 00 00 d0 dd 06 00',
        );
        expect(
          () => ServoInfo.parse(raw.sublist(1)),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'length diagnostic',
              allOf(contains('19'), contains('20')),
            ),
          ),
        );
        raw[0] = 1;
        expect(
          () => ServoInfo.parse(raw),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'version diagnostic',
              contains('1.2'),
            ),
          ),
        );
        raw[0] = 2;
        raw[2] = 28;
        expect(
          () => ServoInfo.parse(raw),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'maximum diagnostic',
              allOf(contains('28'), contains('92')),
            ),
          ),
        );
      },
    );
  });

  group('logical messages', () {
    test('matches START i32 little-endian wire example', () {
      final expected = hex(
        '02 00 22 00 cb 00 00 00 08 07 06 05 04 03 02 01 '
        '88 77 66 55 44 33 22 11 04 00 00 00 40 4b 4c 00',
      );
      expect(request().encode(), expected);
      final decoded = ServoMessage.decode(expected);
      expect(decoded.opcode, 0x22);
      expect(decoded.requestId, 203);
      expect(decoded.boot, boot);
      expect(decoded.token, token);
      expect(decoded.encode(), expected);
    });

    test(
      'preserves u64 values beyond signed64 and floating-point precision',
      () {
        final hugeBoot = (BigInt.one << 64) - BigInt.one;
        final hugeToken = (BigInt.one << 63) + BigInt.from(17);
        final decoded = ServoMessage.decode(
          request(requestBoot: hugeBoot, requestToken: hugeToken).encode(),
        );
        expect(decoded.boot, hugeBoot);
        expect(decoded.token, hugeToken);
        expect(ServoPayload.u64(hugeBoot), List.filled(8, 255));
        expect(() => ServoPayload.u64(BigInt.one << 64), throwsRangeError);
        expect(() => ServoPayload.u64(-BigInt.one), throwsRangeError);
      },
    );

    test(
      'rejects malformed logical headers instead of accepting partial payloads',
      () {
        final raw = request().encode();
        expect(
          () => ServoMessage.decode(raw.sublist(0, 27)),
          throwsFormatException,
        );
        expect(
          () => ServoMessage.decode(raw.sublist(0, raw.length - 1)),
          throwsFormatException,
        );
        raw[0] = 1;
        expect(() => ServoMessage.decode(raw), throwsFormatException);
        raw[0] = 2;
        raw[1] = 5;
        expect(() => ServoMessage.decode(raw), throwsFormatException);
      },
    );

    test(
      'logical length errors include actual and header-declared lengths',
      () {
        final raw = request().encode();
        expect(
          () => ServoMessage.decode(raw.sublist(0, 20)),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'short header',
              allOf(contains('20'), contains('28')),
            ),
          ),
        );
        expect(
          () => ServoMessage.decode(raw.sublist(0, 31)),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'payload mismatch',
              allOf(contains('31'), contains('payload=4'), contains('32')),
            ),
          ),
        );
      },
    );
  });

  group('fragment transport', () {
    test('MTU23 creates 8-byte payload chunks and round-trips in order', () {
      final message = request().encode();
      final fragments = ServoFragmenter.fragment(
        message,
        messageId: 0xfedcba98,
      );
      expect(fragments.length, 4);
      expect(fragments.map((packet) => packet.length), everyElement(20));
      expect(
        fragments.first.sublist(0, 12),
        hex('42 54 01 01 98 ba dc fe 00 00 20 00'),
      );
      expect(
        fragments.last.sublist(0, 12),
        hex('42 54 01 02 98 ba dc fe 18 00 20 00'),
      );
      final assembler = ServoReassembler();
      for (final packet in fragments.take(3)) {
        expect(assembler.add(packet), isNull);
      }
      expect(assembler.add(fragments.last), message);
    });

    test(
      'a single first+last fragment is accepted without requesting larger MTU',
      () {
        final raw = request().encode();
        final packet = ServoFragmenter.fragment(
          raw,
          messageId: 1,
          maxPacketLength: 64,
        ).single;
        expect(packet[3], 3);
        expect(ServoReassembler().add(packet), raw);
      },
    );

    test(
      'rejects skipped offsets, changed IDs and totals, duplicate first, missing last',
      () {
        final fragments = ServoFragmenter.fragment(
          request().encode(),
          messageId: 8,
        );
        final assembler = ServoReassembler();
        expect(() => assembler.add(fragments[1]), throwsFormatException);
        assembler.add(fragments.first);
        expect(() => assembler.add(fragments[2]), throwsFormatException);
        assembler.add(fragments.first);
        final changedId = Uint8List.fromList(fragments[1])..[4] = 9;
        expect(() => assembler.add(changedId), throwsFormatException);
        assembler.add(fragments.first);
        final changedTotal = Uint8List.fromList(fragments[1])..[10] = 33;
        expect(() => assembler.add(changedTotal), throwsFormatException);
        assembler.add(fragments.first);
        expect(() => assembler.add(fragments.first), throwsFormatException);
        for (final packet in fragments.take(3)) {
          assembler.add(packet);
        }
        final missingLast = Uint8List.fromList(fragments.last)..[3] = 0;
        expect(() => assembler.add(missingLast), throwsFormatException);
        // A malformed frame resets the partial message; the next one can recover.
        Uint8List? decoded;
        for (final packet in fragments) {
          decoded = assembler.add(packet);
        }
        expect(decoded, request().encode());
      },
    );

    test('rejects expired partial frames and oversized allocations', () {
      var now = DateTime.utc(2026, 12, 15);
      final assembler = ServoReassembler(now: () => now);
      final fragments = ServoFragmenter.fragment(
        request().encode(),
        messageId: 8,
      );
      assembler.add(fragments.first);
      now = now.add(const Duration(seconds: 2));
      expect(() => assembler.add(fragments[1]), throwsFormatException);
      final oversized = Uint8List.fromList(fragments.first)..[10] = 221;
      expect(() => assembler.add(oversized), throwsFormatException);
      final unknownFlags = Uint8List.fromList(fragments.first)..[3] = 5;
      expect(() => assembler.add(unknownFlags), throwsFormatException);
    });

    test(
      'inbound fragments may take more than one second with bounded gaps',
      () {
        var now = DateTime.utc(2026, 12, 15);
        final assembler = ServoReassembler(
          timeout: const Duration(seconds: 30),
          idleTimeout: const Duration(seconds: 2),
          now: () => now,
        );
        final raw = request().encode();
        final fragments = ServoFragmenter.fragment(raw, messageId: 17);
        Uint8List? decoded;
        for (final packet in fragments) {
          now = now.add(const Duration(milliseconds: 900));
          decoded = assembler.add(packet);
        }
        expect(decoded, raw);
      },
    );

    test('inbound fragments still reject a gap exceeding the idle deadline', () {
      var now = DateTime.utc(2026, 12, 15);
      final assembler = ServoReassembler(
        timeout: const Duration(seconds: 30),
        idleTimeout: const Duration(seconds: 2),
        now: () => now,
      );
      final fragments = ServoFragmenter.fragment(
        request().encode(),
        messageId: 18,
      );
      assembler.add(fragments.first);
      now = now.add(const Duration(milliseconds: 2001));
      expect(
        () => assembler.add(fragments[1]),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'idle limit',
            contains('조각 간'),
          ),
        ),
      );
      // Rejection discards the old partial message, allowing a clean next frame.
      Uint8List? decoded;
      for (final packet in fragments) {
        decoded = assembler.add(packet);
      }
      expect(decoded, request().encode());
    });

    test(
      'inbound fragments retain a total deadline despite recent fragments',
      () {
        var now = DateTime.utc(2026, 12, 15);
        final assembler = ServoReassembler(
          timeout: const Duration(seconds: 30),
          idleTimeout: const Duration(seconds: 2),
          now: () => now,
        );
        final fragments = ServoFragmenter.fragment(
          request().encode(),
          messageId: 19,
          maxPacketLength: 13,
        );
        assembler.add(fragments.first);
        for (final packet in fragments.skip(1).take(30)) {
          now = now.add(const Duration(seconds: 1));
          expect(assembler.add(packet), isNull);
        }
        now = now.add(const Duration(seconds: 1));
        expect(
          () => assembler.add(fragments.last),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'total limit',
              contains('전체'),
            ),
          ),
        );
      },
    );
  });

  group('STATUS snapshots', () {
    test('decodes synthetic STATUS92 and estimated output values', () {
      final status = ServoStatus.parse(statusExample(), expectedBoot: boot);
      expect(status.state, 7);
      expect(status.owner, 1);
      expect(status.session, BigInt.from(9));
      expect(status.feedbackUs, BigInt.from(1000000));
      expect(status.feedbackValid, isTrue);
      expect(status.motorRpm, closeTo(50, 0.00001));
      expect(status.outputEstimatedRpm, closeTo(5, 0.000001));
      expect(status.outputEstimatedTurns, closeTo(0.1, 0.000001));
      expect(status.unwrappedCounts, 8388608);
      expect(status.wkcSigned, 3);
    });

    test('raw signed values, int64 positions and signed WKC are preserved', () {
      final raw = statusExample();
      final b = ByteData.sublistView(raw)
        ..setInt32(60, -6990507, Endian.little)
        ..setInt32(64, -8388608, Endian.little)
        ..setInt64(68, -0x100000001, Endian.little)
        ..setUint16(90, 0xffff, Endian.little);
      final status = ServoStatus.parse(
        b.buffer.asUint8List(),
        expectedBoot: boot,
      );
      expect(status.motorRpm, closeTo(-50, 0.00001));
      expect(status.positionRaw, -8388608);
      expect(status.unwrappedCounts, -0x100000001);
      expect(status.wkcWire, 65535);
      expect(status.wkcSigned, -1);
    });

    test('checks feedback evidence as well as age sentinel and threshold', () {
      final raw = statusExample();
      final b = ByteData.sublistView(raw)..setUint32(52, 400000, Endian.little);
      expect(ServoStatus.parse(raw, expectedBoot: boot).feedbackValid, isTrue);
      b.setUint32(52, 400001, Endian.little);
      expect(ServoStatus.parse(raw, expectedBoot: boot).feedbackValid, isFalse);
      b.setUint32(52, 0xffffffff, Endian.little);
      expect(ServoStatus.parse(raw, expectedBoot: boot).feedbackValid, isFalse);
      b.setUint32(52, 0, Endian.little);
      b.setUint16(30, 0, Endian.little);
      expect(ServoStatus.parse(raw, expectedBoot: boot).feedbackValid, isFalse);
    });

    test(
      'validates status event boot, opcode, request ID, status and ratio',
      () {
        expect(
          () => ServoStatus.parse(statusExample(), expectedBoot: BigInt.zero),
          throwsFormatException,
        );
        for (final change in <void Function(Uint8List)>[
          (raw) => raw[1] = 2,
          (raw) => raw[2] = 3,
          (raw) => raw[4] = 1,
          (raw) => raw[26] = 1,
          (raw) => raw[76] = 0,
        ]) {
          final raw = statusExample();
          change(raw);
          expect(
            () => ServoStatus.parse(raw, expectedBoot: boot),
            throwsFormatException,
          );
        }
      },
    );

    test('STATUS errors identify boot, header, payload size and ratio', () {
      expect(
        () => ServoStatus.parse(statusExample(), expectedBoot: BigInt.zero),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'boot mismatch',
            allOf(
              contains('boot'),
              contains('INFO=0x0'),
              contains('STATUS=0x102030405060708'),
            ),
          ),
        ),
      );
      final wrongOpcode = statusExample()..[2] = 3;
      expect(
        () => ServoStatus.parse(wrongOpcode, expectedBoot: boot),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'opcode mismatch',
            contains('opcode=0x3'),
          ),
        ),
      );
      final original = ServoMessage.decode(statusExample());
      final shortPayload = ServoMessage(
        kind: original.kind,
        opcode: original.opcode,
        requestId: original.requestId,
        boot: original.boot,
        token: original.token,
        payload: original.payload.take(63).toList(),
      );
      expect(
        () => ServoStatus.parse(shortPayload.encode(), expectedBoot: boot),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'payload size',
            allOf(contains('63'), contains('64')),
          ),
        ),
      );
      final wrongRatio = statusExample();
      ByteData.sublistView(wrongRatio).setUint32(76, 0, Endian.little);
      expect(
        () => ServoStatus.parse(wrongRatio, expectedBoot: boot),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'ratio',
            allOf(contains('분자=0'), contains('분모=1')),
          ),
        ),
      );
    });
  });

  group('parameter metadata', () {
    ServoParameterValue value({
      int index = 0x2101,
      int unit = 2,
      int raw = 1150,
    }) {
      final p = ByteData(26)
        ..setInt32(12, raw, Endian.little)
        ..setInt32(16, 0, Endian.little)
        ..setInt32(20, 32767, Endian.little)
        ..setUint8(24, unit)
        ..setUint8(25, 1);
      return ServoParameterValue.parse(
        ServoMessage(
          kind: 2,
          opcode: 0x40,
          requestId: 1,
          boot: boot,
          token: token,
          payload: p.buffer.asUint8List(),
        ),
        definition: ServoParameterDefinition.byIndex(index),
      );
    }

    test(
      'formats only the units returned by READ including integral disabled',
      () {
        expect(value().formattedValue, '115.0 Hz');
        expect(value(index: 0x2102, unit: 3, raw: 70).formattedValue, '7.0 ms');
        expect(
          value(index: 0x2102, unit: 3, raw: 10000).formattedValue,
          contains('비활성화'),
        );
        expect(
          value(index: 0x2103, unit: 4, raw: 14).formattedValue,
          '14 (raw 코드)',
        );
        expect(
          value(index: 0x2104, unit: 5, raw: 20).formattedValue,
          '0.20 ms',
        );
        expect(value(index: 0x2004, unit: 7, raw: 250).formattedValue, '250 %');
      },
    );

    test('mode bitfield is restricted to nine valid combinations', () {
      final mode = value(index: 0x2002, unit: 6, raw: 17);
      expect(mode.formattedValue, contains('표준 자동'));
      expect(mode.formattedValue, contains('부하 유형 1'));
      expect(mode.accepts(16), isTrue);
      expect(mode.accepts(18), isTrue);
      expect(mode.accepts(19), isFalse);
      expect(mode.accepts(-1), isFalse);
    });

    test(
      'command payloads preserve expected current and validate RAM ratio range',
      () {
        expect(ServoPayload.readParameter(0x2004), hex('04 20 00'));
        expect(
          ServoPayload.writeParameter(0x2004, 73, 74),
          hex('04 20 00 49 00 00 00 4a 00 00 00'),
        );
        expect(ServoPayload.ratio(10, 1), hex('0a 00 00 00 01 00 00 00'));
        expect(() => ServoPayload.ratio(0, 1), throwsRangeError);
        expect(() => ServoPayload.ratio(10001, 1), throwsRangeError);
        expect(ServoParameterDefinition.all, hasLength(8));
        expect(
          ServoParameterDefinition.byIndex(0x2004).requiresInertia,
          isTrue,
        );
        expect(ServoParameterDefinition.byIndex(0x2103).manualOnly, isTrue);
      },
    );

    test(
      'unknown error codes remain errors and are displayed with raw codes',
      () {
        expect(servoErrorLabel(0x1234), contains('4660'));
      },
    );
  });
}
