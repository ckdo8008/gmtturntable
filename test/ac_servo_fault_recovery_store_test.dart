import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:GMTTurnTableBLE/ac_servo_fault_recovery_store.dart';

class _WriteFailingPreferences extends Fake implements SharedPreferences {
  @override
  List<String>? getStringList(String key) => null;

  @override
  Future<bool> setStringList(String key, List<String> value) async => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'same device and unsigned boot cannot reserve twice across stores',
    () async {
      final boot = BigInt.parse('18446744073709551615');
      final first = SharedPreferencesServoFaultRecoveryStore();
      expect(
        await first.reserveAttempt(deviceId: '44:BD:8D:D0:9D:2A', boot: boot),
        isTrue,
      );
      final replacement = SharedPreferencesServoFaultRecoveryStore();
      expect(
        await replacement.reserveAttempt(
          deviceId: '44:bd:8d:d0:9d:2a',
          boot: boot,
        ),
        isFalse,
      );
      final preferences = await SharedPreferences.getInstance();
      expect(
        preferences.getStringList(
          SharedPreferencesServoFaultRecoveryStore.preferenceKey,
        ),
        ['44%3Abd%3A8d%3Ad0%3A9d%3A2a|18446744073709551615'],
      );
    },
  );

  test(
    'concurrent controller reservations permit exactly one workflow',
    () async {
      final outcomes = await Future.wait([
        for (var i = 0; i < 5; i++)
          SharedPreferencesServoFaultRecoveryStore().reserveAttempt(
            deviceId: 'device-a',
            boot: BigInt.one,
          ),
      ]);
      expect(outcomes.where((result) => result), hasLength(1));
    },
  );

  test('new device or new boot has an independent reservation', () async {
    final store = SharedPreferencesServoFaultRecoveryStore();
    expect(await store.reserveAttempt(deviceId: 'a', boot: BigInt.one), isTrue);
    expect(await store.reserveAttempt(deviceId: 'a', boot: BigInt.two), isTrue);
    expect(await store.reserveAttempt(deviceId: 'b', boot: BigInt.one), isTrue);
  });

  test('stored attempt survives reopening the preferences backend', () async {
    final boot = BigInt.parse('4220366537464829856');
    final store = SharedPreferencesServoFaultRecoveryStore();
    await store.reserveAttempt(deviceId: 'device-a', boot: boot);
    final saved = (await SharedPreferences.getInstance()).getStringList(
      SharedPreferencesServoFaultRecoveryStore.preferenceKey,
    );
    SharedPreferences.setMockInitialValues({
      SharedPreferencesServoFaultRecoveryStore.preferenceKey: saved!,
    });
    expect(
      await SharedPreferencesServoFaultRecoveryStore().reserveAttempt(
        deviceId: 'device-a',
        boot: boot,
      ),
      isFalse,
    );
  });

  test(
    'storage failure denies reservation without breaking later operations',
    () async {
      final failed = SharedPreferencesServoFaultRecoveryStore(
        loadPreferences: () => Future.error(StateError('storage unavailable')),
      );
      await expectLater(
        failed.reserveAttempt(deviceId: 'a', boot: BigInt.one),
        throwsStateError,
      );
      expect(
        await SharedPreferencesServoFaultRecoveryStore().reserveAttempt(
          deviceId: 'a',
          boot: BigInt.one,
        ),
        isTrue,
      );
    },
  );

  test('failed persistent write cannot grant a reservation', () async {
    final store = SharedPreferencesServoFaultRecoveryStore(
      loadPreferences: () async => _WriteFailingPreferences(),
    );
    await expectLater(
      store.reserveAttempt(deviceId: 'a', boot: BigInt.one),
      throwsStateError,
    );
  });

  test(
    'invalid identity cannot create an ambiguous recovery reservation',
    () async {
      final store = SharedPreferencesServoFaultRecoveryStore();
      for (final boot in [BigInt.from(-1), BigInt.one << 64]) {
        await expectLater(
          store.reserveAttempt(deviceId: 'a', boot: boot),
          throwsArgumentError,
        );
      }
      await expectLater(
        store.reserveAttempt(deviceId: ' ', boot: BigInt.one),
        throwsArgumentError,
      );
      expect(
        (await SharedPreferences.getInstance()).getStringList(
          SharedPreferencesServoFaultRecoveryStore.preferenceKey,
        ),
        isNull,
      );
    },
  );
}
