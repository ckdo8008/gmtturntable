import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

/// Discovery state shared by the automatic and manual AC servo searches.
/// The page owns permission checks, native scanning and its cancellation.
class AcServoDiscovery extends ChangeNotifier {
  AcServoDiscovery({DateTime Function()? now}) : _now = now ?? DateTime.now;

  static const deviceName = 'ECAT_TURNTABL';
  static const reachableWindow = Duration(seconds: 10);

  final DateTime Function() _now;
  ScanResult? _result;
  DateTime? _lastSeen;

  ScanResult? get result => _result;
  BluetoothDevice? get device => _result?.device;
  bool get found => _result != null;
  int? get rssi => _result?.rssi;
  DateTime? get lastSeen => _lastSeen;

  bool get reachableNow {
    final seen = _lastSeen;
    if (seen == null) return false;
    final elapsed = _now().difference(seen);
    return elapsed >= Duration.zero && elapsed <= reachableWindow;
  }

  static String resolvedName(ScanResult result) =>
      result.advertisementData.advName.isNotEmpty
      ? result.advertisementData.advName
      : result.device.platformName;

  /// Selects the first matching device until a manual rescan resets selection.
  /// Returns true when the page should stop scanning and enable Connect.
  bool accept(Iterable<ScanResult> results) {
    for (final candidate in results) {
      if (resolvedName(candidate) != deviceName) continue;
      if (_result != null &&
          _result!.device.remoteId != candidate.device.remoteId) {
        continue;
      }
      _result = candidate;
      _lastSeen = _now();
      notifyListeners();
      return true;
    }
    return false;
  }

  void reset() {
    if (_result == null && _lastSeen == null) return;
    _result = null;
    _lastSeen = null;
    notifyListeners();
  }
}
