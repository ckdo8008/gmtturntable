import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:GMTTurnTableBLE/ac_servo_fault_recovery_store.dart';
import 'package:GMTTurnTableBLE/ac_servo_sameboot_store.dart';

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
    'one durable reservation per device boot action independent of legacy50',
    () async {
      final boot = (BigInt.one << 64) - BigInt.one;
      expect(
        await SharedPreferencesServoFaultRecoveryStore().reserveAttempt(
          deviceId: 'A',
          boot: boot,
        ),
        isTrue,
      );
      final store = SharedPreferencesServoSameBootRecoveryStore();
      expect(
        await store.reserveStep(deviceId: 'A', boot: boot, action: 0),
        isTrue,
      );
      expect(
        await store.reserveStep(deviceId: 'a', boot: boot, action: 1),
        isTrue,
      );
      final replacement = SharedPreferencesServoSameBootRecoveryStore();
      expect(
        await replacement.reserveStep(deviceId: 'a', boot: boot, action: 0),
        isFalse,
      );
      expect(
        await replacement.reserveStep(deviceId: 'a', boot: boot, action: 1),
        isFalse,
      );
      expect(
        await replacement.reserveStep(
          deviceId: 'a',
          boot: BigInt.one,
          action: 0,
        ),
        isTrue,
      );
      final p = await SharedPreferences.getInstance();
      expect(
        p.getStringList(SharedPreferencesServoFaultRecoveryStore.preferenceKey),
        hasLength(1),
      );
      final saved = p.getStringList(
        SharedPreferencesServoSameBootRecoveryStore.preferenceKey,
      )!;
      SharedPreferences.setMockInitialValues({
        SharedPreferencesServoSameBootRecoveryStore.preferenceKey: saved,
      });
      expect(
        await replacement.reserveStep(deviceId: 'a', boot: boot, action: 1),
        isFalse,
      );
    },
  );

  test(
    'concurrent instances cannot duplicate an execution reservation',
    () async {
      final results = await Future.wait([
        for (var i = 0; i < 5; i++)
          SharedPreferencesServoSameBootRecoveryStore().reserveStep(
            deviceId: 'a',
            boot: BigInt.one,
            action: 0,
          ),
      ]);
      expect(results.where((x) => x), hasLength(1));
    },
  );

  test(
    'storage failure fails closed and subsequent reservations still work',
    () async {
      final failed = SharedPreferencesServoSameBootRecoveryStore(
        loadPreferences: () async => _FailingPreferences(),
      );
      await expectLater(
        failed.reserveStep(deviceId: 'a', boot: BigInt.one, action: 0),
        throwsStateError,
      );
      expect(
        await SharedPreferencesServoSameBootRecoveryStore().reserveStep(
          deviceId: 'a',
          boot: BigInt.one,
          action: 0,
        ),
        isTrue,
      );
    },
  );

  test(
    'invalid action and device identity never consume a reservation',
    () async {
      final store = SharedPreferencesServoSameBootRecoveryStore();
      for (final action in [-1, 2]) {
        await expectLater(
          store.reserveStep(deviceId: 'a', boot: BigInt.one, action: action),
          throwsArgumentError,
        );
      }
      await expectLater(
        store.reserveStep(deviceId: ' ', boot: BigInt.one, action: 0),
        throwsArgumentError,
      );
      await expectLater(
        store.reserveStep(deviceId: 'a', boot: BigInt.one << 64, action: 0),
        throwsArgumentError,
      );
      expect(
        await store.reserveStep(deviceId: 'a', boot: BigInt.one, action: 0),
        isTrue,
      );
    },
  );
}
