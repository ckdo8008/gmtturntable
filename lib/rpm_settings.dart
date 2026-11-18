import 'package:shared_preferences/shared_preferences.dart';

enum RpmPreset { rpm33, rpm45 }

class PidGains {
  const PidGains(this.velP, this.velI, this.velD, this.curP, this.curI);

  final double velP, velI, velD, curP, curI;

  static PidGains? parse(Map<String, String> values) {
    final parsed = PidProfiles.fields
        .map((key) => double.tryParse(values[key] ?? ''))
        .toList();
    if (parsed.any((v) => v == null || !v.isFinite)) return null;
    return PidGains(parsed[0]!, parsed[1]!, parsed[2]!, parsed[3]!, parsed[4]!);
  }
}

class PidProfiles {
  PidProfiles(this.prefs);

  static const fields = ['velP', 'velI', 'velD', 'curP', 'curI'];
  final SharedPreferences prefs;
  final Map<RpmPreset, Map<String, String>> drafts = {};

  String _key(RpmPreset preset, String field) => '${preset.name}_$field';

  Future<void> load() async {
    // Preserve the original common settings as the 33.3 RPM profile.
    final first = <String, String>{};
    for (final field in fields) {
      first[field] =
          prefs.getString(_key(RpmPreset.rpm33, field)) ??
          prefs.getString(field) ??
          '';
    }
    drafts[RpmPreset.rpm33] = first;
    for (final preset in RpmPreset.values) {
      final values = <String, String>{};
      for (final field in fields) {
        final key = _key(preset, field);
        values[field] = prefs.getString(key) ?? first[field]!;
        if (!prefs.containsKey(key) && values[field]!.isNotEmpty) {
          await prefs.setString(key, values[field]!);
        }
      }
      drafts[preset] = values;
    }
  }

  Map<String, String> saved(RpmPreset preset) => {
    for (final field in fields)
      field: prefs.getString(_key(preset, field)) ?? '',
  };

  Future<void> save(RpmPreset preset, Iterable<String> fieldsToSave) async {
    for (final field in fieldsToSave) {
      await prefs.setString(_key(preset, field), drafts[preset]![field]!);
      if (preset == RpmPreset.rpm33) {
        final secondKey = _key(RpmPreset.rpm45, field);
        if ((prefs.getString(secondKey) ?? '').isEmpty) {
          final value = drafts[preset]![field]!;
          await prefs.setString(secondKey, value);
          if ((drafts[RpmPreset.rpm45]![field] ?? '').isEmpty) {
            drafts[RpmPreset.rpm45]![field] = value;
          }
        }
      }
    }
  }

  Future<void> fillMissingFromDevice(PidGains gains) async {
    final deviceValues = [
      gains.velP,
      gains.velI,
      gains.velD,
      gains.curP,
      gains.curI,
    ];
    for (var index = 0; index < fields.length; index++) {
      final field = fields[index];
      final firstKey = _key(RpmPreset.rpm33, field);
      if ((prefs.getString(firstKey) ?? '').isEmpty) {
        await prefs.setString(firstKey, deviceValues[index].toString());
      }
      final secondKey = _key(RpmPreset.rpm45, field);
      if ((prefs.getString(secondKey) ?? '').isEmpty) {
        await prefs.setString(secondKey, prefs.getString(firstKey)!);
      }
      for (final preset in RpmPreset.values) {
        if ((drafts[preset]![field] ?? '').isEmpty) {
          drafts[preset]![field] = prefs.getString(_key(preset, field))!;
        }
      }
    }
  }
}
