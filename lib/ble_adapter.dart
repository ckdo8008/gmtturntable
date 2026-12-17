import 'dart:async';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

/// Reads the adapter stream so FlutterBluePlus can query an unseeded cache.
/// A cached `adapterStateNow == unknown` is not evidence that Bluetooth is off.
Future<BluetoothAdapterState> readBleAdapterState({
  Stream<BluetoothAdapterState>? states,
  Duration timeout = const Duration(seconds: 5),
}) async {
  if (timeout <= Duration.zero) {
    throw ArgumentError.value(timeout, 'timeout', '대기시간은 0보다 커야 합니다.');
  }
  final result = Completer<BluetoothAdapterState>();
  final subscription = (states ?? FlutterBluePlus.adapterState).listen(
    (state) {
      if (result.isCompleted) return;
      switch (state) {
        case BluetoothAdapterState.on:
        case BluetoothAdapterState.off:
        case BluetoothAdapterState.unavailable:
        case BluetoothAdapterState.unauthorized:
          result.complete(state);
        case BluetoothAdapterState.unknown:
        case BluetoothAdapterState.turningOn:
        case BluetoothAdapterState.turningOff:
          break;
      }
    },
    onError: (Object error, StackTrace stack) {
      if (!result.isCompleted) result.completeError(error, stack);
    },
    onDone: () {
      if (!result.isCompleted) {
        result.completeError(
          StateError('Bluetooth 상태를 확인할 수 없습니다. 상태 수신이 종료되었습니다.'),
        );
      }
    },
  );
  final timer = Timer(timeout, () {
    if (!result.isCompleted) {
      result.completeError(
        TimeoutException('Bluetooth 상태를 확인할 수 없습니다. 잠시 후 다시 검색하세요.', timeout),
      );
    }
  });
  try {
    return await result.future;
  } finally {
    timer.cancel();
    // The native query may still be pending inside FBP's async* stream. Request
    // cancellation now without letting that query extend our bounded timeout.
    unawaited(subscription.cancel().catchError((Object _) {}));
  }
}
