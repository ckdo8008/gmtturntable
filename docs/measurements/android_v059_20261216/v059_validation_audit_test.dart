import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:GMTTurnTableBLE/ac_servo_controller.dart';
import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';
import 'v059_validation_probe.dart' as probe;

class SinkTransport implements ServoTransport {
  final assembly = ServoReassembler();
  final received = <ServoMessage>[];
  @override
  String get deviceId => 'test';
  @override
  String get deviceName => 'test';
  @override
  Stream<List<int>> get results => const Stream.empty();
  @override
  Stream<void> get disconnections => const Stream.empty();
  @override
  Future<void> open() async {}
  @override
  Future<void> close() async {}
  @override
  Future<void> subscribeResults() async {}
  @override
  Future<void> prepareStatusReads() async {}
  @override
  Future<List<int>> readStatus() => throw UnimplementedError();
  @override
  Future<List<int>> readInfo() async => [
    2,
    3,
    220,
    0,
    ...ServoPayload.u64(BigInt.from(123)),
    ...ServoPayload.u32(0x7fff),
    ...ServoPayload.u32(450000),
  ];
  @override
  Future<void> writeCommand(List<int> packet) async {
    final raw = assembly.add(packet);
    if (raw != null) received.add(ServoMessage.decode(raw));
  }
}

void main() {
  late SinkTransport sink;
  late probe.AuditedTransport audit;
  int nextId = 0;
  Future<void> send(int op, [List<int> payload = const []]) async {
    final request = ServoMessage(
      kind: 0,
      opcode: op,
      requestId: ++nextId,
      boot: BigInt.from(123),
      token: BigInt.one,
      payload: payload,
    );
    for (final packet in ServoFragmenter.fragment(
      request.encode(),
      messageId: request.requestId,
    )) {
      await audit.writeCommand(packet);
    }
  }

  setUp(() async {
    sink = SinkTransport();
    audit = probe.AuditedTransport(sink);
    await audit.readInfo();
  });

  for (final forbidden in [0x30, 0x41, 0x50, 0x57, 0x58, 0x59, 0x5a]) {
    test(
      '${probe.stage} denied opcode$forbidden cannot leak into a later RELEASE',
      () async {
        await expectLater(send(forbidden), throwsStateError);
        expect(sink.received, isEmpty);
        await send(2);
        expect(sink.received.map((m) => m.opcode), [2]);
      },
    );
  }
  test('malformed fragment flushes assembly before any later read', () async {
    final req = ServoMessage(
      kind: 0,
      opcode: 1,
      requestId: 1,
      boot: BigInt.from(123),
      token: BigInt.zero,
      payload: [],
    );
    final packets = ServoFragmenter.fragment(req.encode(), messageId: 1);
    await audit.writeCommand(packets.first);
    await expectLater(
      audit.writeCommand(List.of(packets[1])..[0] = 0),
      throwsFormatException,
    );
    await send(0x51);
    expect(sink.received.map((m) => m.opcode), [0x51]);
  });
  test(
    'only supported parameter READ indexes withsub0 are forwarded',
    () async {
      await expectLater(send(0x40, [0xff, 0xff, 0]), throwsStateError);
      await expectLater(send(0x40, [0x83, 0x60, 1]), throwsStateError);
      await send(0x40, [0x83, 0x60, 0]);
      expect(sink.received, hasLength(1));
    },
  );
  if (probe.stage == 'baseline') {
    for (final op in [0x10, 0x22, 0x23, 0x53, 0x55]) {
      test('baseline denies modifying step$op', () async {
        await expectLater(send(op), throwsStateError);
        expect(sink.received, isEmpty);
      });
    }
    test('baseline permits mappingquerybutneverapplication', () async {
      await expectLater(send(0x54, [1]), throwsStateError);
      await send(0x54, [0]);
      expect(sink.received.single.payload, [0]);
    });
  } else {
    final modifying = {
      if (probe.stage == 'postpower') 0x10: <int>[],
      if (probe.stage == 'postpower') 0x53: [8],
      if (probe.stage == 'postpower') 0x54: [1],
      0x55: <int>[],
      0x22: [0xc0, 0xb4, 0xb3, 0xff],
      0x23: <int>[],
    };
    if (probe.stage == 'resume') {
      for (final entry in {
        0x10: <int>[],
        0x53: [8],
        0x54: [1],
      }.entries) {
        test('resume forbids repeatingcompletedstep${entry.key}', () async {
          await expectLater(send(entry.key, entry.value), throwsStateError);
          await send(0x51);
          expect(sink.received.map((m) => m.opcode), [0x51]);
        });
      }
    }
    for (final entry in modifying.entries) {
      test(
        'postpower modifying${entry.key} runsatmostonceanddenialcannotflush',
        () async {
          await send(entry.key, entry.value);
          await expectLater(send(entry.key, entry.value), throwsStateError);
          await send(2);
          expect(sink.received.map((m) => m.opcode), [entry.key, 2]);
        },
      );
    }
    test(
      'postpower rejectswrongdirection/speed/expectedmode/mapshape',
      () async {
        await expectLater(send(0x22, [0x40, 0x4b, 0x4c, 0]), throwsStateError);
        await expectLater(send(0x53, [3]), throwsStateError);
        await expectLater(send(0x54, [2]), throwsStateError);
        await expectLater(send(0x55, [1]), throwsStateError);
        await send(0x51);
        expect(sink.received.map((m) => m.opcode), [0x51]);
      },
    );
  }
}
