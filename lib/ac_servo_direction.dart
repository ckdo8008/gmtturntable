import 'ac_servo_protocol.dart';

/// Product default: platter CW viewed from above uses a negative BLE command.
/// The application owns this mapping; users do not select or confirm it.
const int kAcServoCwMotorSign = -1;

void _checkSign(int? sign) {
  if (sign != null && sign != 1 && sign != -1) {
    throw ArgumentError.value(sign, 'cwMotorSign', '미확정, +1 또는 -1이어야 합니다.');
  }
}

/// Relative STATUS position with a baseline inside one boot/session/ratio.
///
/// STATUS already supplies an unwrapped signed 64-bit count. No 32-bit 1005
/// position is used here, so this is independent of the high-rate graph stream.
class ServoRelativePosition {
  BigInt? _boot, _session, _baseline, _counts, _feedbackUs;
  int? _ratioN, _ratioD;
  bool _feedbackValid = false;

  bool get hasBaseline => _baseline != null;
  bool get feedbackValid => _feedbackValid;

  void ingestStatus(ServoStatus status) {
    if (_boot != status.boot ||
        _session != status.session ||
        _ratioN != status.ratioN ||
        _ratioD != status.ratioD) {
      reset();
      _boot = status.boot;
      _session = status.session;
      _ratioN = status.ratioN;
      _ratioD = status.ratioD;
    }
    _feedbackValid = false;
    if (!status.feedbackValid ||
        status.wkcSigned != 3 ||
        status.ratioN < 1 ||
        status.ratioN > 10000 ||
        status.ratioD < 1 ||
        status.ratioD > 10000 ||
        (_feedbackUs != null && status.feedbackUs < _feedbackUs!)) {
      return;
    }
    // Repeated snapshots are permitted only when their position is unchanged.
    // A timestamp collision with new position is not a new valid measurement.
    final counts = BigInt.from(status.unwrappedCounts);
    if (_feedbackUs == status.feedbackUs && _counts != counts) return;
    _baseline ??= counts;
    _counts = counts;
    _feedbackUs = status.feedbackUs;
    _feedbackValid = true;
  }

  /// A null sign keeps BLE coordinates for diagnostics; product callers pass the app default.
  double? outputRelativeTurns({int? cwMotorSign}) {
    _checkSign(cwMotorSign);
    if (!_feedbackValid || _baseline == null || _counts == null) return null;
    // Subtract integers before converting, preserving small movement even when
    // the absolute encoder count exceeds double's exact-integer range.
    return (_counts! - _baseline!).toDouble() /
        8388608 *
        _ratioD! /
        _ratioN! *
        (cwMotorSign ?? 1);
  }

  double? outputRelativeDegrees({int? cwMotorSign}) =>
      outputRelativeTurns(cwMotorSign: cwMotorSign) == null
      ? null
      : outputRelativeTurns(cwMotorSign: cwMotorSign)! * 360;

  void reset() {
    _boot = null;
    _session = null;
    _baseline = null;
    _counts = null;
    _feedbackUs = null;
    _ratioN = null;
    _ratioD = null;
    _feedbackValid = false;
  }
}
