import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';
import 'package:GMTTurnTableBLE/ac_servo_telemetry.dart';

final _boot = BigInt.parse('0102030405060708', radix: 16);

Uint8List _golden() {
  final fixture =
      jsonDecode(
            File(
              'docs/firmware_request/telemetry_1005_example.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;
  return Uint8List.fromList(
    (fixture['hex'] as String)
        .split(RegExp(r'\s+'))
        .map((value) => int.parse(value, radix: 16))
        .toList(),
  );
}

ServoTelemetrySample _parse(List<int> packet) =>
    ServoTelemetrySample.parse(packet, expectedBoot: _boot);

Uint8List _change16(int offset, int value) {
  final packet = _golden();
  ByteData.sublistView(packet).setUint16(offset, value, Endian.little);
  return packet;
}

ServoMessage _summary({
  int kind = 2,
  int opcode = 0x61,
  int status = 0,
  List<int>? payload,
}) => ServoMessage(
  kind: kind,
  opcode: opcode,
  requestId: 5,
  boot: _boot,
  token: BigInt.one,
  status: status,
  payload:
      payload ??
      [
        ...List<int>.filled(12, 0),
        ...ServoPayload.u32(3000),
        ...ServoPayload.u32(2999),
        ...ServoPayload.u32(2998),
        ...ServoPayload.u32(1),
        ...ServoPayload.u32(2),
      ],
);

void main() {
  group('legacy 1005 telemetry', () {
    test('decodes the supplied 88-byte synthetic fixture and raw units', () {
      final sample = _parse(_golden());
      expect(sample.boot, _boot);
      expect(sample.session, BigInt.from(9));
      expect(sample.cycle, 50);
      expect(sample.beginUs, BigInt.from(1000000));
      expect(sample.rxUs, BigInt.from(1000500));
      expect(sample.controlword, 0x000f);
      expect(sample.targetRaw, 6990507);
      expect(sample.velocityRaw, 6990507);
      expect(sample.positionRaw, 8388608);
      expect(sample.statusword, 0x0627);
      expect(sample.driveError, 0);
      expect(sample.wkcWire, 3);
      expect(sample.wkcSigned, 3);
      expect(sample.feedbackValid, isTrue);
      expect(sample.normalOperation, isTrue);
      expect(sample.terminalCycle, isFalse);
      expect(sample.motorRpm, closeTo(50.00000238418579, 1e-11));
      expect(sample.targetMotorRpm, sample.motorRpm);
      expect(sample.outputRpm(10, 1), closeTo(5.000000238418579, 1e-12));
      expect(sample.outputTargetRpm(10, 1), sample.outputRpm(10, 1));
    });

    test(
      'rejects raw logical messages, truncated or oversized notifications',
      () {
        final packet = _golden();
        for (final raw in [
          packet.sublist(12),
          packet.sublist(0, 87),
          [...packet, 0],
          <int>[],
        ]) {
          expect(() => _parse(raw), throwsFormatException);
        }
      },
    );

    test('rejects non-byte values instead of silently truncating them', () {
      final packet = _golden().toList()..[80] = 256;
      expect(() => _parse(packet), throwsFormatException);
      packet[80] = -1;
      expect(() => _parse(packet), throwsFormatException);
    });

    test('checks every fixed fragment header field', () {
      for (final (offset, value) in [(0, 0x1234), (8, 1), (10, 75)]) {
        expect(() => _parse(_change16(offset, value)), throwsFormatException);
      }
      for (final (offset, value) in [(2, 2), (3, 1), (3, 2), (3, 7)]) {
        final packet = _golden()..[offset] = value;
        expect(() => _parse(packet), throwsFormatException);
      }
    });

    test('checks event identity and rejects proposed BLE 2.3 opcode', () {
      for (final (offset, value) in [(14, 0x62), (36, 47), (38, 4)]) {
        expect(() => _parse(_change16(offset, value)), throwsFormatException);
      }
      for (final (offset, value) in [(12, 3), (13, 2), (16, 1), (28, 1)]) {
        final packet = _golden()..[offset] = value;
        expect(() => _parse(packet), throwsFormatException);
      }
    });

    test('rejects a different boot while preserving unsigned identities', () {
      expect(
        () => ServoTelemetrySample.parse(_golden(), expectedBoot: BigInt.one),
        throwsFormatException,
      );
      final packet = _golden();
      final wide = BigInt.parse('fedcba9876543210', radix: 16);
      packet.setRange(20, 28, ServoPayload.u64(wide));
      packet.setRange(40, 48, ServoPayload.u64(wide));
      packet.setRange(52, 60, ServoPayload.u64(wide));
      packet.setRange(60, 68, ServoPayload.u64(wide + BigInt.from(500)));
      final sample = ServoTelemetrySample.parse(packet, expectedBoot: wide);
      expect(sample.boot, wide);
      expect(sample.session, wide);
      expect(sample.beginUs, wide);
      expect(sample.rxUs, wide + BigInt.from(500));
      expect(sample.feedbackValid, isTrue);
    });

    test('message ID must equal nonzero cycle; UINT32_MAX is terminal', () {
      final packet = _golden();
      final bytes = ByteData.sublistView(packet);
      bytes.setUint32(4, 51, Endian.little);
      expect(() => _parse(packet), throwsFormatException);
      bytes.setUint32(4, 0, Endian.little);
      bytes.setUint32(48, 0, Endian.little);
      expect(() => _parse(packet), throwsFormatException);
      bytes.setUint32(4, 0xffffffff, Endian.little);
      bytes.setUint32(48, 0xffffffff, Endian.little);
      final sample = _parse(packet);
      expect(sample.cycle, 0xffffffff);
      expect(sample.terminalCycle, isTrue);
    });

    test('signed velocity and position are retained with correct RPM sign', () {
      final packet = _golden();
      ByteData.sublistView(packet)
        ..setInt32(70, -6990507, Endian.little)
        ..setInt32(74, -6990507, Endian.little)
        ..setInt32(78, -0x80000000, Endian.little);
      final sample = _parse(packet);
      expect(sample.targetRaw, -6990507);
      expect(sample.velocityRaw, -6990507);
      expect(sample.positionRaw, -0x80000000);
      expect(sample.motorRpm, lessThan(0));
      expect(sample.outputRpm(10, 1), lessThan(0));
    });

    test(
      'bad or negative WKC remains an invalid sample rather than fresh speed',
      () {
        for (final value in [0, 1, 2, 4, 0xffff]) {
          final sample = _parse(_change16(86, value));
          expect(sample.wkcWire, value);
          expect(sample.feedbackValid, isFalse);
          expect(sample.normalOperation, isFalse);
        }
        expect(_parse(_change16(86, 0xffff)).wkcSigned, -1);
      },
    );

    test(
      'drive error separates normal statistics without invalidating encoder feedback',
      () {
        final sample = _parse(_change16(84, 0x2310));
        expect(sample.driveError, 0x2310);
        expect(sample.feedbackValid, isTrue);
        expect(sample.normalOperation, isFalse);
      },
    );

    test(
      'invalid within-sample chronology is retained and marked unusable',
      () {
        final packet = _golden();
        packet.setRange(60, 68, ServoPayload.u64(BigInt.from(999999)));
        final sample = _parse(packet);
        expect(sample.rxUs, lessThan(sample.beginUs));
        expect(sample.feedbackValid, isFalse);
        expect(sample.normalOperation, isFalse);
      },
    );

    test(
      'output conversion validates the separately supplied STATUS ratio',
      () {
        final sample = _parse(_golden());
        for (final (n, d) in [
          (0, 1),
          (1, 0),
          (-1, 1),
          (1, -1),
          (10001, 1),
          (1, 10001),
        ]) {
          expect(() => sample.outputRpm(n, d), throwsRangeError);
          expect(() => sample.outputTargetRpm(n, d), throwsRangeError);
        }
        expect(sample.outputRpm(1, 1), sample.motorRpm);
      },
    );
  });

  group('legacy measurement SUMMARY', () {
    test('reads the five counters after the shared 12-byte prefix', () {
      final summary = ServoTelemetrySummary.parse(_summary());
      expect(summary.attempts, 3000);
      expect(summary.received, 2999);
      expect(summary.enqueued, 2998);
      expect(summary.dropped, 1);
      expect(summary.bleDropped, 2);
    });

    test('rejects accepted, errors and a different opcode', () {
      for (final message in [
        _summary(kind: 1),
        _summary(kind: 3, status: 6),
        _summary(status: 6),
        _summary(opcode: 0x60),
      ]) {
        expect(
          () => ServoTelemetrySummary.parse(message),
          throwsFormatException,
        );
      }
    });

    test('requires exact packed payload length', () {
      for (final length in [0, 12, 20, 31, 33]) {
        expect(
          () => ServoTelemetrySummary.parse(
            _summary(payload: List.filled(length, 0)),
          ),
          throwsFormatException,
        );
      }
    });

    test('preserves the entire unsigned u32 counter range', () {
      final summary = ServoTelemetrySummary.parse(
        _summary(
          payload: [
            ...List<int>.filled(12, 0),
            for (var i = 0; i < 5; i++) ...ServoPayload.u32(0xffffffff),
          ],
        ),
      );
      expect(summary.attempts, 0xffffffff);
      expect(summary.received, 0xffffffff);
      expect(summary.enqueued, 0xffffffff);
      expect(summary.dropped, 0xffffffff);
      expect(summary.bleDropped, 0xffffffff);
    });
  });
}
