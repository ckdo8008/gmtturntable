import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:GMTTurnTableBLE/rpm_settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'migrates legacy gains and copies 33.3 into missing 45 profile',
    () async {
      SharedPreferences.setMockInitialValues({
        'velP': '1',
        'velI': '2',
        'velD': '3',
        'curP': '4',
        'curI': '5',
      });
      final profiles = PidProfiles(await SharedPreferences.getInstance());
      await profiles.load();
      expect(profiles.saved(RpmPreset.rpm33), profiles.saved(RpmPreset.rpm45));
      expect(PidGains.parse(profiles.saved(RpmPreset.rpm45))!.curI, 5);
      profiles.drafts[RpmPreset.rpm33]!['velP'] = '9';
      await profiles.save(RpmPreset.rpm33, ['velP']);
      await profiles.load();
      expect(profiles.saved(RpmPreset.rpm33)['velP'], '9');
      expect(profiles.saved(RpmPreset.rpm45)['velP'], '1');
    },
  );

  test('retains existing 45 gains and backfills only missing fields', () async {
    SharedPreferences.setMockInitialValues({
      'rpm33_velP': '7',
      'velP': '1',
      'rpm45_velP': '8',
    });
    final profiles = PidProfiles(await SharedPreferences.getInstance());
    await profiles.load();
    await profiles.fillMissingFromDevice(const PidGains(10, 2, 3, 4, 5));
    expect(profiles.saved(RpmPreset.rpm33)['velP'], '7');
    expect(profiles.saved(RpmPreset.rpm45)['velP'], '8');
    expect(PidGains.parse(profiles.saved(RpmPreset.rpm45))!.velI, 2);
  });

  test('rejects incomplete or non-finite gains', () {
    expect(PidGains.parse({}), isNull);
    expect(
      PidGains.parse({
        'velP': 'NaN',
        'velI': '2',
        'velD': '3',
        'curP': '4',
        'curI': '5',
      }),
      isNull,
    );
  });

  test('initial manual 33.3 settings seed an absent 45 profile', () async {
    SharedPreferences.setMockInitialValues({});
    final profiles = PidProfiles(await SharedPreferences.getInstance());
    await profiles.load();
    profiles.drafts[RpmPreset.rpm33]!.addAll({
      'velP': '1',
      'velI': '2',
      'velD': '3',
      'curP': '4',
      'curI': '5',
    });
    await profiles.save(RpmPreset.rpm33, PidProfiles.fields);
    expect(profiles.saved(RpmPreset.rpm45), profiles.saved(RpmPreset.rpm33));
  });
}
