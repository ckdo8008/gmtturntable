import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:GMTTurnTableBLE/ac_servo_controller.dart';
import 'package:GMTTurnTableBLE/ac_servo_button_speeds.dart';
import 'package:GMTTurnTableBLE/ac_servo_page.dart';
import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';
import 'package:GMTTurnTableBLE/ac_servo_speed_profiles.dart';
import 'package:GMTTurnTableBLE/ble_permissions.dart';

class _Permissions extends BlePermissions {
  @override
  Future<BlePermissionState> check({bool request = false}) async =>
      const BlePermissionState(BlePermissionStatus.granted);
}

class _Store implements ServoSpeedProfilesStore {
  final values = <ServoSpeedPreset, ServoSpeedProfile>{};
  @override
  Future<Map<ServoSpeedPreset, ServoSpeedProfile>> load(
    String deviceId,
  ) async => Map.unmodifiable(values);
  @override
  Future<void> save(String deviceId, ServoSpeedProfile profile) async =>
      values[profile.preset] = profile;
  @override
  Future<void> remove(String deviceId, ServoSpeedPreset preset) async =>
      values.remove(preset);
}

class _ButtonsStore implements ServoButtonSpeedsStore {
  final values = <ServoSpeedPreset, int>{};
  @override
  Future<Map<ServoSpeedPreset, int>> load(String deviceId) async =>
      Map.unmodifiable(values);
  @override
  Future<void> save(
    String deviceId,
    ServoSpeedPreset preset,
    int microRpm,
  ) async => values[preset] = microRpm;
  @override
  Future<void> remove(String deviceId, ServoSpeedPreset preset) async =>
      values.remove(preset);
}

class _Controller extends AcServoController {
  _Controller() {
    connected = true;
    deviceId = 'page-profile-device';
    info = ServoInfo(
      major: 2,
      minor: 3,
      maxMessage: 220,
      boot: BigInt.one,
      features: 0x7fff,
      motorLimitMrpm: 450000,
    );
    status = ServoStatus(
      boot: BigInt.one,
      token: BigInt.one,
      state: 4,
      owner: 1,
      evidence: 15,
      session: BigInt.one,
      snapshotSeq: 1,
      feedbackUs: BigInt.zero,
      ageUs: 0xffffffff,
      targetRaw: 0,
      velocityRaw: 0,
      positionRaw: 0,
      unwrappedCounts: 0,
      ratioN: 10,
      ratioD: 1,
      controlword: 0,
      statusword: 0,
      driveError: 0,
      wkcWire: 0,
    );
    statusReceivedAt = DateTime.now();
  }
  final requests = <String>[];
  ServoSpeedProfilesStore? receivedStore;
  ServoSpeedProfile? playedProfile;
  ServoButtonSpeedsStore? receivedButtonStore;
  int? playedMicroRpm;
  @override
  bool get statusFresh => connected;
  @override
  Future<void> prepareSettingsForRead() async => requests.add('read-current');
  @override
  Future<void> playProductPreset(
    int preset, {
    ServoSpeedProfile? profile,
    ServoSpeedProfilesStore? profilesStore,
    ServoButtonSpeedsStore? buttonSpeedsStore,
  }) async {
    requests.add('play:$preset');
    receivedStore = profilesStore;
    receivedButtonStore = buttonSpeedsStore;
    playedMicroRpm = (await buttonSpeedsStore?.load(
      deviceId,
    ))?[ServoSpeedPreset.values[preset]];
    playedProfile =
        profile ??
        (await profilesStore?.load(deviceId))?[ServoSpeedPreset.values[preset]];
  }
}

Future<void> _mount(
  WidgetTester tester,
  _Controller c,
  _Store store, {
  _ButtonsStore? buttonStore,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: AcServoPage(
        controller: c,
        permissions: _Permissions(),
        speedProfilesStore: store,
        buttonSpeedsStore: buttonStore ?? _ButtonsStore(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'footer passes independent target speeds without requiring a gain profile',
    (tester) async {
      final c = _Controller(), store = _Store(), buttons = _ButtonsStore();
      buttons.values[ServoSpeedPreset.rpm33] = 33400000;
      buttons.values[ServoSpeedPreset.rpm45] = 44900000;
      await _mount(tester, c, store, buttonStore: buttons);
      for (final (key, target) in [
        ('servo-preset-33', 33400000),
        ('servo-preset-45', 44900000),
      ]) {
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pumpAndSettle();
        expect(c.receivedButtonStore, same(buttons));
        expect(c.playedMicroRpm, target);
        expect(c.playedProfile, isNull);
      }
      expect(c.requests, ['play:0', 'play:1']);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );

  testWidgets(
    'basic and settings omit manual preparation and opening them performs no device request',
    (tester) async {
      final c = _Controller(), store = _Store();
      await _mount(tester, c, store);
      expect(find.byKey(const ValueKey('servo-initialize')), findsNothing);
      expect(find.byKey(const ValueKey('servo-prepare-off')), findsNothing);
      expect(c.requests, isEmpty);
      await tester.tap(find.text('설정화면'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('servo-initialize')), findsNothing);
      expect(find.byKey(const ValueKey('servo-mode-pv3')), findsNothing);
      expect(find.byKey(const ValueKey('servo-pdo-apply')), findsNothing);
      expect(find.byType(SegmentedButton<ServoSpeedPreset>), findsOneWidget);
      expect(c.requests, isEmpty);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );

  testWidgets(
    'footer routes each RPM to its saved device profile through the shared store',
    (tester) async {
      final c = _Controller(), store = _Store();
      for (final preset in ServoSpeedPreset.values) {
        store.values[preset] = ServoSpeedProfile(
          preset: preset,
          values: {
            for (final i in ServoSpeedProfile.parameterIndices)
              i: ServoSpeedProfileValue(
                raw: preset == ServoSpeedPreset.rpm33 ? 100 : 200,
                unit: 0,
              ),
          },
        );
      }
      await _mount(tester, c, store);
      for (final (key, preset) in [
        ('servo-preset-33', ServoSpeedPreset.rpm33),
        ('servo-preset-45', ServoSpeedPreset.rpm45),
      ]) {
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pumpAndSettle();
        expect(c.receivedStore, same(store));
        expect(c.playedProfile, same(store.values[preset]));
      }
      expect(c.requests, ['play:0', 'play:1']);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );

  testWidgets(
    'current value request is wired to automatic non-driving settings preparation',
    (tester) async {
      final c = _Controller(), store = _Store();
      await _mount(tester, c, store);
      await tester.tap(find.text('설정화면'));
      await tester.pumpAndSettle();
      final read = find.byKey(const ValueKey('servo-tuning-read'));
      await tester.scrollUntilVisible(
        read,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(read);
      await tester.pumpAndSettle();
      expect(c.requests, ['read-current']);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );
}
