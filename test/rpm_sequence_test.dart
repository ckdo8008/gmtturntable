import 'dart:async';
import 'package:flutter_test/flutter_test.dart';

import 'package:GMTTurnTableBLE/rpm_sequence.dart';
import 'package:GMTTurnTableBLE/rpm_settings.dart';

void main() {
  const gains = PidGains(1, 2, 3, 4, 5);

  test(
    'stop confirmation requires zero command and fresh stopped telemetry',
    () {
      final now = DateTime(2026, 11, 18, 12);
      final zero = now.subtract(const Duration(milliseconds: 500));
      bool check({double command = 0, double rpm = 0, DateTime? sample}) =>
          hasStopped(
            commandRpm: command,
            measuredRpm: rpm,
            zeroCommandTime: zero,
            sampleTime: sample,
            now: now,
          );
      expect(check(sample: now), isTrue);
      expect(check(sample: now, command: 1), isFalse);
      expect(check(sample: now, rpm: 0.2), isFalse);
      expect(check(sample: now, rpm: -0.2), isFalse);
      expect(check(sample: zero), isFalse);
      expect(check(), isFalse);
      expect(
        hasStopped(
          commandRpm: 0,
          measuredRpm: 0,
          zeroCommandTime: now.subtract(const Duration(seconds: 5)),
          sampleTime: now.subtract(const Duration(seconds: 2)),
          now: now,
        ),
        isFalse,
      );
    },
  );

  test('waits for stop, then writes both gains before starting', () async {
    final events = <String>[];
    final stopped = Completer<void>();
    final sequence = RpmSequence(
      stopAndWait: () async {
        events.add('stop');
        await stopped.future;
      },
      writeVelocity: (g) async {
        expect(g.velP, 1);
        events.add('velocity');
      },
      writeCurrent: (g) async {
        expect(g.curI, 5);
        events.add('current');
      },
      start: (rpm) => events.add('start:$rpm'),
    );
    final operation = sequence.run(45, gains);
    expect(events, ['stop']);
    await sequence.run(33.3, gains); // No overlapping operation.
    stopped.complete();
    await operation;
    expect(events, ['stop', 'velocity', 'current', 'start:45.0']);
    expect(sequence.busy, isFalse);
  });

  for (final cancelAfter in ['stop', 'velocity', 'current']) {
    test('stop/disconnect during $cancelAfter prevents restart', () async {
      final events = <String>[];
      late RpmSequence sequence;
      Future<void> step(String name) async {
        events.add(name);
        if (name == cancelAfter) sequence.cancel();
      }

      sequence = RpmSequence(
        stopAndWait: () => step('stop'),
        writeVelocity: (_) => step('velocity'),
        writeCurrent: (_) => step('current'),
        start: (_) => events.add('start'),
      );
      await sequence.run(45, gains);
      expect(events, isNot(contains('start')));
      expect(events.last, cancelAfter);
    });
  }

  test('failed gain write prevents restart and releases busy flag', () async {
    var started = false;
    final sequence = RpmSequence(
      stopAndWait: () async {},
      writeVelocity: (_) async => throw StateError('BLE write failed'),
      writeCurrent: (_) async => fail('must not write current'),
      start: (_) => started = true,
    );
    await expectLater(sequence.run(45, gains), throwsStateError);
    expect(started, isFalse);
    expect(sequence.busy, isFalse);
  });

  test('failed stop confirmation never writes gains or starts', () async {
    final sequence = RpmSequence(
      stopAndWait: () async => throw TimeoutException('not stopped'),
      writeVelocity: (_) async => fail('must wait for stop'),
      writeCurrent: (_) async => fail('must wait for stop'),
      start: (_) => fail('must not start'),
    );
    await expectLater(
      sequence.run(45, gains),
      throwsA(isA<TimeoutException>()),
    );
    expect(sequence.busy, isFalse);
  });

  test('each speed uses its own velocity and current gains', () async {
    final events = <Object>[];
    final sequence = RpmSequence(
      stopAndWait: () async => events.add('stop'),
      writeVelocity: (g) async => events.add(g.velP),
      writeCurrent: (g) async => events.add(g.curP),
      start: events.add,
    );
    await sequence.run(33.3, gains);
    await sequence.run(45, const PidGains(6, 7, 8, 9, 10));
    await sequence.run(33.3, gains);
    expect(events, [
      'stop',
      1.0,
      4.0,
      33.3,
      'stop',
      6.0,
      9.0,
      45.0,
      'stop',
      1.0,
      4.0,
      33.3,
    ]);
  });
}
