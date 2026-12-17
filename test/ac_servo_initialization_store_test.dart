import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:GMTTurnTableBLE/ac_servo_initialization_store.dart';

class _FailingPreferences extends Fake implements SharedPreferences {
  @override
  List<String>? getStringList(String key) => null;
  @override
  Future<bool> setStringList(String key, List<String> value) async => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'failed or uncertain initialization stays reserved across replacement controller',
    () async {
      final boot = (BigInt.one << 64) - BigInt.one;
      final first = SharedPreferencesServoInitializationStore();
      expect(await first.reserveAttempt(deviceId: 'A', boot: boot), isTrue);
      expect(
        await SharedPreferencesServoInitializationStore().reserveAttempt(
          deviceId: 'a',
          boot: boot,
        ),
        isFalse,
      );
      expect(
        await first.reserveAttempt(deviceId: 'a', boot: BigInt.one),
        isTrue,
      );
    },
  );
  test(
    'only verified success completion allows a later explicit attempt in same boot',
    () async {
      final store = SharedPreferencesServoInitializationStore();
      expect(
        await store.reserveAttempt(deviceId: 'a', boot: BigInt.one),
        isTrue,
      );
      await store.completeAttempt(deviceId: 'a', boot: BigInt.one);
      expect(
        await store.reserveAttempt(deviceId: 'a', boot: BigInt.one),
        isTrue,
      );
    },
  );
  test(
    'concurrent reservations are exclusive and durable storage fails closed',
    () async {
      final values = await Future.wait([
        for (var i = 0; i < 4; i++)
          SharedPreferencesServoInitializationStore().reserveAttempt(
            deviceId: 'a',
            boot: BigInt.one,
          ),
      ]);
      expect(values.where((v) => v), hasLength(1));
      final failed = SharedPreferencesServoInitializationStore(
        loadPreferences: () async => _FailingPreferences(),
      );
      await expectLater(
        failed.reserveAttempt(deviceId: 'b', boot: BigInt.one),
        throwsStateError,
      );
    },
  );
  test('invalid identity or unsigned boot never records an attempt', () async {
    final store = SharedPreferencesServoInitializationStore();
    await expectLater(
      store.reserveAttempt(deviceId: ' ', boot: BigInt.one),
      throwsArgumentError,
    );
    await expectLater(
      store.reserveAttempt(deviceId: 'a', boot: BigInt.one << 64),
      throwsArgumentError,
    );
  });
}
