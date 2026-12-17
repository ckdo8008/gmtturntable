import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:GMTTurnTableBLE/ble_adapter.dart';

void main() {
  test(
    'waits through an unseeded cache and transition before reporting on',
    () async {
      var cancelled = false;
      final states = StreamController<BluetoothAdapterState>(
        sync: true,
        onCancel: () => cancelled = true,
      );
      var completed = false;
      final pending = readBleAdapterState(states: states.stream).then((state) {
        completed = true;
        return state;
      });
      states.add(BluetoothAdapterState.unknown);
      states.add(BluetoothAdapterState.turningOn);
      await Future<void>.delayed(Duration.zero);
      expect(completed, isFalse);
      states.add(BluetoothAdapterState.on);
      expect(await pending, BluetoothAdapterState.on);
      expect(cancelled, isTrue);
      await states.close();
    },
  );

  test(
    'accepts an already-on initial query value without a change event',
    () async {
      expect(
        await readBleAdapterState(
          states: Stream.value(BluetoothAdapterState.on),
        ),
        BluetoothAdapterState.on,
      );
    },
  );

  for (final state in [
    BluetoothAdapterState.off,
    BluetoothAdapterState.unavailable,
    BluetoothAdapterState.unauthorized,
  ]) {
    test('returns definitive $state and cancels its subscription', () async {
      var cancelled = false;
      final states = StreamController<BluetoothAdapterState>(
        sync: true,
        onCancel: () => cancelled = true,
      );
      final pending = readBleAdapterState(states: states.stream);
      states.add(BluetoothAdapterState.turningOff);
      states.add(state);
      expect(await pending, state);
      expect(cancelled, isTrue);
      await states.close();
    });
  }

  test(
    'preserves the platform error and cancels the failed subscription',
    () async {
      var cancelled = false;
      final states = StreamController<BluetoothAdapterState>(
        sync: true,
        onCancel: () => cancelled = true,
      );
      final error = PlatformException(code: 'adapter-query-failed');
      final pending = expectLater(
        readBleAdapterState(states: states.stream),
        throwsA(same(error)),
      );
      states.addError(error, StackTrace.current);
      await pending;
      expect(cancelled, isTrue);
      await states.close();
    },
  );

  test(
    'a closed stream without a definitive state reports an unavailable state',
    () async {
      final states = StreamController<BluetoothAdapterState>();
      final pending = expectLater(
        readBleAdapterState(states: states.stream),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Bluetooth 상태를 확인할 수 없습니다'),
          ),
        ),
      );
      states.add(BluetoothAdapterState.unknown);
      await states.close();
      await pending;
    },
  );

  test('transitional events cannot keep the overall timeout alive', () async {
    var cancelled = false;
    final states = StreamController<BluetoothAdapterState>(
      sync: true,
      onCancel: () => cancelled = true,
    );
    final pending = readBleAdapterState(
      states: states.stream,
      timeout: const Duration(milliseconds: 50),
    );
    final transitions = Timer.periodic(const Duration(milliseconds: 5), (_) {
      states.add(BluetoothAdapterState.turningOn);
    });
    try {
      await expectLater(
        pending.timeout(const Duration(seconds: 1)),
        throwsA(
          isA<TimeoutException>().having(
            (e) => e.duration,
            'duration',
            const Duration(milliseconds: 50),
          ),
        ),
      );
      expect(cancelled, isTrue);
    } finally {
      transitions.cancel();
      await states.close();
    }
  });

  test(
    'pending query cancellation cannot extend the returned timeout',
    () async {
      var cancellationRequested = false;
      final cancellation = Completer<void>();
      final states = StreamController<BluetoothAdapterState>(
        onCancel: () {
          cancellationRequested = true;
          return cancellation.future;
        },
      );
      try {
        await expectLater(
          readBleAdapterState(
            states: states.stream,
            timeout: const Duration(milliseconds: 25),
          ).timeout(const Duration(seconds: 1)),
          throwsA(
            isA<TimeoutException>().having(
              (e) => e.duration,
              'duration',
              const Duration(milliseconds: 25),
            ),
          ),
        );
        expect(cancellationRequested, isTrue);
        expect(cancellation.isCompleted, isFalse);
      } finally {
        cancellation.complete();
        await states.close();
      }
    },
  );

  test(
    'only the helper subscription is cancelled on a shared state stream',
    () async {
      final states = StreamController<BluetoothAdapterState>.broadcast(
        sync: true,
      );
      final observed = <BluetoothAdapterState>[];
      final observer = states.stream.listen(observed.add);
      final pending = readBleAdapterState(states: states.stream);
      states.add(BluetoothAdapterState.on);
      expect(await pending, BluetoothAdapterState.on);
      states.add(BluetoothAdapterState.off);
      expect(observed, [BluetoothAdapterState.on, BluetoothAdapterState.off]);
      await observer.cancel();
      await states.close();
    },
  );
}
