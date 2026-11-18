import 'rpm_settings.dart';

bool hasStopped({
  required double commandRpm,
  required double measuredRpm,
  required DateTime? zeroCommandTime,
  required DateTime? sampleTime,
  required DateTime now,
}) {
  return commandRpm.abs() <= 1e-6 &&
      zeroCommandTime != null &&
      sampleTime != null &&
      sampleTime.isAfter(zeroCommandTime) &&
      now.difference(sampleTime).inMilliseconds < 1000 &&
      measuredRpm.abs() <= 0.1;
}

/// Serializes stop, gain writes and restart. A stop/disconnect cancels restart.
class RpmSequence {
  RpmSequence({
    required this.stopAndWait,
    required this.writeVelocity,
    required this.writeCurrent,
    required this.start,
  });

  final Future<void> Function() stopAndWait;
  final Future<void> Function(PidGains) writeVelocity;
  final Future<void> Function(PidGains) writeCurrent;
  final void Function(double) start;
  int _generation = 0;
  int _activeGeneration = 0;
  bool busy = false;
  bool get cancelled => _activeGeneration != _generation;

  void cancel() => _generation++;

  Future<void> run(double rpm, PidGains gains) async {
    if (busy) return;
    busy = true;
    final generation = ++_generation;
    _activeGeneration = generation;
    try {
      await stopAndWait();
      if (generation != _generation) return;
      await writeVelocity(gains);
      if (generation != _generation) return;
      await writeCurrent(gains);
      if (generation != _generation) return;
      start(rpm);
    } finally {
      busy = false;
    }
  }
}
