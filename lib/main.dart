import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
// import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'rpm_sequence.dart';
import 'rpm_settings.dart';
import 'controller_selection_page.dart';
import 'ac_servo_page.dart';
import 'ac_servo_controller.dart';
import 'turntable_plot.dart';
import 'wow_flutter_meter.dart';

// ================== Device / BLE ==================
const String kDeviceName = 'FOC_TURNTABLE';

final Guid kSvc = Guid("c0de0001-1d7a-4b2a-9d2f-000000000001");
final Guid kTarget = Guid(
  "c0de0002-1d7a-4b2a-9d2f-000000000001",
); // float rad/s (RW)
final Guid kVelPid = Guid(
  "c0de0003-1d7a-4b2a-9d2f-000000000001",
); // float[3] (RW)
final Guid kCurPi = Guid(
  "c0de0004-1d7a-4b2a-9d2f-000000000001",
); // float[2] (RW)
final Guid kTelem = Guid(
  "c0de0005-1d7a-4b2a-9d2f-000000000001",
); // notify Telemetry

// ================== App constants ==================
// 표시 RPM -> 실제 RPM = *10 -> rad/s
// const double kCmdRpmScale = 10.0;
// const double kRpmToRad = 2.0 * math.pi / 60.0;
const double kDefaultGearRatio = 10.0; // 출력축 1 : 모터축 10
const double kRpmToRad = 2.0 * math.pi / 60.0;

// ramp tick
const Duration kRampTick = Duration(milliseconds: 50);

// quick buttons (표시 RPM)
const double kBtnRpm1 = 33.3333333;
const double kBtnRpm2 = 45.0;

// UI/metrics update throttles (반응성 핵심)
const Duration kUiTick = Duration(milliseconds: 50); // 20 FPS
const Duration kMetricTick = Duration(milliseconds: 250); // 4 Hz

// Plot window
const double kPlotSeconds = 20.0;
const int kPlotMaxPoints = 1200;

// W&F window
const double kWfWindowSec = 20.0;

// stop condition
const double kStopEpsRpm = 1e-6;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    final license1 = await rootBundle.loadString(
      'google_fonts/Nanum_Gothic/OFL.txt',
    );
    final license2 = await rootBundle.loadString(
      'google_fonts/Nanum_Gothic_Coding/OFL.txt',
    );
    yield LicenseEntryWithLineBreaks(['google_fonts'], license1);
    yield LicenseEntryWithLineBreaks(['google_fonts'], license2);
  });
  GoogleFonts.config.allowRuntimeFetching = false;

  FlutterBluePlus.setLogLevel(LogLevel.info, color: false);

  runApp(const GmtTurntableApp());
}

class GmtTurntableApp extends StatefulWidget {
  const GmtTurntableApp({super.key});

  @override
  State<GmtTurntableApp> createState() => _GmtTurntableAppState();
}

class _GmtTurntableAppState extends State<GmtTurntableApp> {
  // Keep boot-bound RAM backup references while switching controller screens.
  final _servo = AcServoController();

  @override
  void dispose() {
    _servo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: Colors.blue,
        textTheme: GoogleFonts.nanumGothicTextTheme(),
      ),
      home: ControllerSelectionPage(
        pageBuilder: (type) => switch (type) {
          MotorControllerType.foc => const FocBlePage(),
          MotorControllerType.acServo => AcServoPage(controller: _servo),
        },
      ),
      debugShowCheckedModeBanner: false,
    );
  }
}

// ===============================
// Binary helpers (LE)
// ===============================
Uint8List _f32le(double v) {
  final bd = ByteData(4)..setFloat32(0, v.toDouble(), Endian.little);
  return bd.buffer.asUint8List();
}

double _readF32le(Uint8List b, int off) =>
    ByteData.sublistView(b, off, off + 4).getFloat32(0, Endian.little);

int _readU32le(Uint8List b, int off) =>
    ByteData.sublistView(b, off, off + 4).getUint32(0, Endian.little);

Uint8List _packF32List(List<double> v) {
  final bd = ByteData(4 * v.length);
  for (int i = 0; i < v.length; i++) {
    bd.setFloat32(i * 4, v[i].toDouble(), Endian.little);
  }
  return bd.buffer.asUint8List();
}

// ===============================
// Plot + Model
// ===============================
typedef _PlotPoint = TurntablePlotPoint;

class _TelemetryModel extends ChangeNotifier {
  // // Latest telemetry
  // double rpmDisp = 0.0; // already /10 adjusted in firmware
  // Latest telemetry (motor-side raw)
  double rpmMotor = 0.0;
  double rpmDisp = 0.0; // output/table rpm after gear ratio conversion
  double errRad = 0.0;
  int loopUs = 0;
  DateTime? lastTelemTime;

  // gear ratio: output 1 : motor gearRatio
  double gearRatio = kDefaultGearRatio;
  // Target (display RPM)
  double targetDispRpm = 0.0;

  // final requested display rpm
  double requestedDispRpm = 0.0;

  // PID/PI
  double? velP, velI, velD;
  double? curP, curI;

  // computed metrics
  double? wrmsPct;
  double? wow2sigmaPct;
  double? fsHz;
  String metricNote = '';

  // plot buffers
  final List<_PlotPoint> plotRpm = [];
  final List<_PlotPoint> plotDevW = [];

  // repaint notifier for plot only
  final ValueNotifier<int> plotRepaint = ValueNotifier<int>(0);

  // throttling flags
  bool _dirtyUi = false;
  bool _dirtyMetric = false;

  // wf meter
  final WowFlutterMeter wf = WowFlutterMeter(windowSec: kWfWindowSec);

  // fs estimator
  DateTime? _lastSampleTime;

  void setGearRatio(double v) {
    gearRatio = v <= 0 ? 1.0 : v;
    rpmDisp = rpmMotor / gearRatio;
    _dirtyUi = true;
  }

  void setRequestedDispRpm(double v) {
    requestedDispRpm = v;
    _dirtyUi = true;
  }

  void setCommandDispRpm(double v) {
    targetDispRpm = v;
    _dirtyUi = true;
  }

  void ingestTelemetry(Uint8List payload) {
    // payload: float rpm, float err, uint32 loop_us  (12 bytes)
    if (payload.length < 12) return;

    final now = DateTime.now();

    // rpmDisp = _readF32le(payload, 0);
    rpmMotor = _readF32le(payload, 0);
    // rpmDisp = rpmMotor/ (10.0 / gearRatio);
    rpmDisp = rpmMotor * (10.0 / gearRatio);
    // rpmDisp = rpmMotor;
    errRad = _readF32le(payload, 4);
    loopUs = _readU32le(payload, 8);
    lastTelemTime = now;

    // fs estimate (cheap)
    fsHz = _updateFs(now);

    // push plot
    _pushPlot(now, rpmDisp);

    // push wf sample (only store; actual compute on metric tick)
    if (targetDispRpm.abs() > kStopEpsRpm) {
      final devPct = 100.0 * (rpmDisp - targetDispRpm) / targetDispRpm;
      wf.pushSampleOnly(devPct);
      _dirtyMetric = true;
    } else {
      wf.reset();
      wrmsPct = null;
      wow2sigmaPct = null;
      metricNote = '';
    }

    _dirtyUi = true;
  }

  void setVelPid(double p, double i, double d) {
    velP = p;
    velI = i;
    velD = d;
    _dirtyUi = true;
  }

  void setCurPi(double p, double i) {
    curP = p;
    curI = i;
    _dirtyUi = true;
  }

  double? _updateFs(DateTime now) {
    if (_lastSampleTime == null) {
      _lastSampleTime = now;
      return fsHz;
    }
    final dt = now.difference(_lastSampleTime!).inMicroseconds / 1e6;
    _lastSampleTime = now;
    if (dt <= 0) return fsHz;

    final inst = 1.0 / dt;
    fsHz = (fsHz == null) ? inst : (fsHz! * 0.9 + inst * 0.1);
    wf.updateFs(fsHz!);
    return fsHz;
  }

  void _pushPlot(DateTime now, double rpm) {
    final t = now.millisecondsSinceEpoch / 1000.0;
    plotRpm.add(_PlotPoint(t, rpm));
    plotDevW.add(_PlotPoint(t, wf.lastWeightedDevPct));

    if (plotRpm.length > kPlotMaxPoints) {
      plotRpm.removeRange(0, plotRpm.length - kPlotMaxPoints);
    }
    if (plotDevW.length > kPlotMaxPoints) {
      plotDevW.removeRange(0, plotDevW.length - kPlotMaxPoints);
    }

    final cutoff = t - kPlotSeconds;
    while (plotRpm.isNotEmpty && plotRpm.first.t < cutoff) plotRpm.removeAt(0);
    while (plotDevW.isNotEmpty && plotDevW.first.t < cutoff)
      plotDevW.removeAt(0);

    plotRepaint.value++;
  }

  // called by UI timer
  void flushUiIfDirty() {
    if (!_dirtyUi) return;
    _dirtyUi = false;
    notifyListeners();
  }

  // called by metric timer
  void computeMetricsIfDirty() {
    if (!_dirtyMetric) return;
    _dirtyMetric = false;

    if (targetDispRpm.abs() <= kStopEpsRpm) {
      wrmsPct = null;
      wow2sigmaPct = null;
      metricNote = '';
      return;
    }

    final r = wf.computeNow();
    if (r == null) {
      wrmsPct = null;
      wow2sigmaPct = null;
      metricNote = '샘플 부족';
      _dirtyUi = true;
      return;
    }

    wrmsPct = r.wrmsPct;
    wow2sigmaPct = r.twoSigmaPct;

    final fs = fsHz ?? 0.0;
    if (fs < 20.0) {
      metricNote = '경고: fs=${fs.toStringAsFixed(1)}Hz (표준 W&F 불리)';
    } else {
      metricNote = 'fs=${fs.toStringAsFixed(1)}Hz';
    }

    _dirtyUi = true;
  }
}

// ===============================
// UI Page
// ===============================
class FocBlePage extends StatefulWidget {
  const FocBlePage({super.key});
  @override
  State<FocBlePage> createState() => _FocBlePageState();
}

class _FocBlePageState extends State<FocBlePage> with WidgetsBindingObserver {
  int _currentPageIndex = 0;
  bool _closing = false;
  bool _allowPop = false;
  bool _connecting = false;
  int _generation = 0;
  int _scanGeneration = 0;
  Future<void>? _scanTask;
  Future<void>? _connectionTask;

  bool get _active => mounted && !_closing;
  bool _isCurrent(int generation) => _active && generation == _generation;

  // BLE
  BluetoothDevice? _device;
  BluetoothCharacteristic? _chTarget;
  BluetoothCharacteristic? _chVelPid;
  BluetoothCharacteristic? _chCurPi;
  BluetoothCharacteristic? _chTelem;

  StreamSubscription<List<ScanResult>>? _scanSub;
  StreamSubscription<BluetoothConnectionState>? _connSub;
  StreamSubscription<List<int>>? _notifySub;

  final _gearRatioCtl = TextEditingController();
  final _accelSecCtl = TextEditingController();
  final _decelSecCtl = TextEditingController();

  Timer? _cmdLoopTimer;
  bool _cmdWriteBusy = false;

  double _profileStartDispRpm = 0.0;
  double _profileTargetDispRpm = 0.0;
  double _profileDurationSec = 0.0;
  DateTime? _profileStartTime;

  double _currentCmdDispRpm = 0.0;

  Timer? _autoScanTimer;
  Timer? _uiTimer;
  Timer? _metricTimer;

  bool _scanning = false;
  bool _found = false;
  int? _lastRssi;
  DateTime? _lastSeen;

  bool get _connected => _active && _device != null && _device!.isConnected;
  bool get _reachableNow =>
      _found &&
      _lastSeen != null &&
      DateTime.now().difference(_lastSeen!).inSeconds <= 10;

  // prefs
  SharedPreferences? _prefs;

  // controllers
  late TextEditingController _p1;
  late TextEditingController _p2;

  final _velP = TextEditingController();
  final _velI = TextEditingController();
  final _velD = TextEditingController();
  final _curP = TextEditingController();
  final _curI = TextEditingController();

  bool _pidBusy = false;
  PidProfiles? _profiles;
  RpmPreset _editingPreset = RpmPreset.rpm33;
  late final RpmSequence _rpmSequence;
  DateTime? _zeroCommandTime;

  Map<String, TextEditingController> get _gainControllers => {
    'velP': _velP,
    'velI': _velI,
    'velD': _velD,
    'curP': _curP,
    'curI': _curI,
  };

  void _captureGainDraft() {
    final profiles = _profiles;
    if (profiles == null) return;
    for (final entry in _gainControllers.entries) {
      profiles.drafts[_editingPreset]![entry.key] = entry.value.text.trim();
    }
  }

  void _showGainDraft() {
    for (final entry in _gainControllers.entries) {
      entry.value.text = _profiles?.drafts[_editingPreset]?[entry.key] ?? '';
    }
  }

  void _selectGainPreset(RpmPreset preset) {
    _captureGainDraft();
    setState(() {
      _editingPreset = preset;
      _showGainDraft();
    });
  }

  void _showError(Object error) {
    if (!_active) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('명령 실패: $error')));
  }

  Future<void> _stopAndWait() async {
    // Finish an in-flight target write before beginning deceleration.
    _profileStartTime = null;
    while (_cmdWriteBusy) {
      if (_rpmSequence.cancelled) return;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    if (_rpmSequence.cancelled) return;
    if (!_connected) throw StateError('장치 연결이 끊어졌습니다.');
    _setRpmProfile(0);
    final deadline = DateTime.now().add(
      Duration(milliseconds: (_decelSec * 1000).ceil() + 15000),
    );
    while (_connected) {
      if (_rpmSequence.cancelled) return;
      // A new zero command and fresh telemetry are required even after reconnect.
      if (hasStopped(
        commandRpm: _currentCmdDispRpm,
        measuredRpm: m.rpmDisp,
        zeroCommandTime: _zeroCommandTime,
        sampleTime: m.lastTelemTime,
        now: DateTime.now(),
      )) {
        _profileStartTime = null;
        return;
      }
      if (DateTime.now().isAfter(deadline)) {
        throw TimeoutException('정지 확인 시간 초과. 속도와 게인을 확인하세요.');
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    throw StateError('장치 연결이 끊어졌습니다.');
  }

  // model
  final _TelemetryModel m = _TelemetryModel();
  TurntablePlotBounds? _plotBounds;

  double get _gearRatio {
    final v = double.tryParse(_gearRatioCtl.text.trim());
    if (v == null || v <= 0) return kDefaultGearRatio;
    return v;
  }

  double get _accelSec {
    final v = double.tryParse(_accelSecCtl.text.trim());
    if (v == null || v < 0) return 0.0;
    return v;
  }

  double get _decelSec {
    final v = double.tryParse(_decelSecCtl.text.trim());
    if (v == null || v < 0) return 0.0;
    return v;
  }

  double _displayRpmToMotorRad(double displayRpm) {
    final motorRpm = displayRpm * m.gearRatio;
    return motorRpm * kRpmToRad;
  }

  Future<void> _applyDriveSettings() async {
    final gearText = _gearRatioCtl.text.trim();
    final accelText = _accelSecCtl.text.trim();
    final decelText = _decelSecCtl.text.trim();
    final gear = double.tryParse(gearText);
    final acc = double.tryParse(accelText);
    final dec = double.tryParse(decelText);

    if (gear == null || gear <= 0) return;
    if (acc == null || acc < 0) return;
    if (dec == null || dec < 0) return;

    await _prefs?.setString('gearRatio', gearText);
    await _prefs?.setString('accelSec', accelText);
    await _prefs?.setString('decelSec', decelText);
    if (!_active) return;

    m.setGearRatio(gear);

    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('구동 설정 저장 완료')));
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _p1 = TextEditingController(text: kBtnRpm1.toStringAsFixed(7));
    _p2 = TextEditingController(text: kBtnRpm2.toStringAsFixed(1));

    _gearRatioCtl.text = kDefaultGearRatio.toStringAsFixed(3);
    _accelSecCtl.text = '0.5';
    _decelSecCtl.text = '0.5';

    _rpmSequence = RpmSequence(
      stopAndWait: _stopAndWait,
      writeVelocity: (g) => _writeVelPid(g.velP, g.velI, g.velD),
      writeCurrent: (g) => _writeCurPi(g.curP, g.curI),
      start: _setRpmProfile,
    );
    unawaited(_init().catchError(_showError));
  }

  Future<void> _init() async {
    final generation = _generation;
    _prefs = await SharedPreferences.getInstance();
    if (!_isCurrent(generation)) return;

    _p1.text = _prefs?.getString('preset1') ?? _p1.text;
    _p2.text = _prefs?.getString('preset2') ?? _p2.text;

    _gearRatioCtl.text = _prefs?.getString('gearRatio') ?? _gearRatioCtl.text;
    _accelSecCtl.text = _prefs?.getString('accelSec') ?? _accelSecCtl.text;
    _decelSecCtl.text = _prefs?.getString('decelSec') ?? _decelSecCtl.text;

    final gr = double.tryParse(_gearRatioCtl.text.trim()) ?? kDefaultGearRatio;
    m.setGearRatio(gr);
    _profiles = PidProfiles(_prefs!);
    await _profiles!.load();
    if (!_isCurrent(generation)) return;
    _showGainDraft();

    setState(() {});

    await _ensurePermissions();
    if (!_isCurrent(generation)) return;
    if (!Platform.isIOS) {
      await FlutterBluePlus.turnOn();
    }
    if (!_isCurrent(generation)) return;

    // UI tick: only place where setState is triggered
    m.addListener(() {
      if (_active) setState(() {});
    });

    _uiTimer?.cancel();
    _uiTimer = Timer.periodic(kUiTick, (_) {
      if (!_active) return;
      m.flushUiIfDirty();
    });

    _metricTimer?.cancel();
    _metricTimer = Timer.periodic(kMetricTick, (_) {
      if (!_active) return;
      m.computeMetricsIfDirty();
      m.flushUiIfDirty();
    });

    // Auto scan
    _autoScanTimer?.cancel();
    _autoScanTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      if (!_active) return;
      if (_connected) return;
      if (_found) return;
      if (_scanning) return;
      try {
        await _startScan(resetFound: false, timeoutSec: 4);
      } catch (error) {
        _showError(error);
      }
    });

    _cmdLoopTimer?.cancel();
    _cmdLoopTimer = Timer.periodic(kRampTick, (_) async {
      await _commandLoopTick();
    });
  }

  Future<void> _ensurePermissions() async {
    if (!Platform.isAndroid) return;
    final req = <Permission>[
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.locationWhenInUse,
    ];
    await req.request();
  }

  Future<void> _startScan({bool resetFound = true, int timeoutSec = 6}) async {
    if (!_active || _scanning || _connecting || _connected) return;
    final generation = _generation;
    final scanGeneration = ++_scanGeneration;
    final operation = _runScan(
      generation,
      scanGeneration,
      resetFound: resetFound,
      timeoutSec: timeoutSec,
    );
    _scanTask = operation;
    try {
      await operation;
    } finally {
      if (identical(_scanTask, operation)) _scanTask = null;
    }
  }

  Future<void> _runScan(
    int generation,
    int scanGeneration, {
    required bool resetFound,
    required int timeoutSec,
  }) async {
    bool isCurrentScan() =>
        _isCurrent(generation) && scanGeneration == _scanGeneration;

    if (resetFound) {
      _found = false;
      _lastRssi = null;
      _lastSeen = null;
      _device = null;
    }
    setState(() => _scanning = true);

    await _scanSub?.cancel();
    if (!isCurrentScan()) return;
    _scanSub = FlutterBluePlus.onScanResults.listen((results) async {
      if (!isCurrentScan()) return;
      for (final r in results) {
        final name = r.advertisementData.advName.isNotEmpty
            ? r.advertisementData.advName
            : r.device.platformName;

        if (name == kDeviceName) {
          _found = true;
          _lastRssi = r.rssi;
          _lastSeen = DateTime.now();
          _device = r.device;

          if (_active) setState(() {});
          try {
            await FlutterBluePlus.stopScan();
          } catch (_) {}
          break;
        }
      }
    }, onError: (_) {});

    try {
      await FlutterBluePlus.startScan(
        withNames: [kDeviceName],
        timeout: Duration(seconds: timeoutSec),
      );
      if (!isCurrentScan()) {
        await FlutterBluePlus.stopScan();
        return;
      }
      await FlutterBluePlus.isScanning.where((v) => v == false).first;
    } finally {
      if (scanGeneration == _scanGeneration) {
        _scanning = false;
        if (_active) setState(() {});
      }
    }
  }

  Future<void> _stopScan() async {
    ++_scanGeneration;
    final subscription = _scanSub;
    _scanSub = null;
    await subscription?.cancel();
    try {
      await FlutterBluePlus.stopScan();
    } catch (_) {}
    _scanning = false;
    if (_active) setState(() {});
  }

  Future<void> _connect() async {
    final device = _device;
    if (!_active || device == null || _connecting || _connected) return;
    final generation = _generation;
    setState(() => _connecting = true);
    final operation = _connectDevice(device, generation);
    _connectionTask = operation;
    try {
      await operation;
    } finally {
      if (identical(_connectionTask, operation)) _connectionTask = null;
      _connecting = false;
      if (_active) setState(() {});
    }
  }

  Future<void> _connectDevice(BluetoothDevice device, int generation) async {
    _plotBounds = null;
    await _stopScan();
    if (!_isCurrent(generation)) return;

    await _connSub?.cancel();
    if (!_isCurrent(generation)) return;
    _connSub = device.connectionState.listen((state) async {
      if (!_isCurrent(generation)) return;
      setState(() {});
      if (state == BluetoothConnectionState.disconnected) {
        await _cleanupGatt();
      }
    });

    try {
      await device.connect(license: License.free, autoConnect: false);
      if (!_isCurrent(generation)) {
        await device.disconnect();
        return;
      }
      await _discover(device, generation);
      if (!_isCurrent(generation)) {
        await device.disconnect();
        return;
      }

      // subscribe telemetry
      await _chTelem!.setNotifyValue(true);
      if (!_isCurrent(generation)) {
        await device.disconnect();
        return;
      }
      await _notifySub?.cancel();
      if (!_isCurrent(generation)) return;
      _notifySub = _chTelem!.onValueReceived.listen((data) {
        // IMPORTANT: no setState here
        if (!_isCurrent(generation)) return;
        m.ingestTelemetry(Uint8List.fromList(data));
      });

      // auto read PID/PI
      await _autoReadPid();
    } catch (_) {
      await _cleanupGatt();
      try {
        await device.disconnect();
      } catch (_) {}
      if (_isCurrent(generation)) rethrow;
    }

    if (_isCurrent(generation)) setState(() {});
  }

  Future<void> _disconnect() async {
    ++_generation;
    final device = _device;
    final subscription = _connSub;
    _connSub = null;
    await subscription?.cancel();
    try {
      await device?.disconnect();
    } catch (_) {}
    await _cleanupGatt();
    if (_active) setState(() {});
  }

  Future<void> _cleanupGatt() async {
    _plotBounds = null;
    _rpmSequence.cancel();
    _profileStartTime = null;
    _zeroCommandTime = null;
    _currentCmdDispRpm = 0;
    if (_active) {
      m.setCommandDispRpm(0);
      m.setRequestedDispRpm(0);
    }
    final subscription = _notifySub;
    _notifySub = null;

    _chTarget = null;
    _chVelPid = null;
    _chCurPi = null;
    _chTelem = null;
    await subscription?.cancel();
  }

  Future<void> _discover(BluetoothDevice device, int generation) async {
    final services = await device.discoverServices();
    if (!_isCurrent(generation)) return;
    BluetoothService? svc;
    for (final s in services) {
      if (s.uuid == kSvc) {
        svc = s;
        break;
      }
    }
    if (svc == null) throw Exception("Service not found: $kSvc");

    for (final c in svc.characteristics) {
      if (c.uuid == kTarget) _chTarget = c;
      if (c.uuid == kVelPid) _chVelPid = c;
      if (c.uuid == kCurPi) _chCurPi = c;
      if (c.uuid == kTelem) _chTelem = c;
    }
    if (_chTarget == null ||
        _chVelPid == null ||
        _chCurPi == null ||
        _chTelem == null) {
      throw Exception("Characteristics missing");
    }
  }

  // ---------- GATT R/W ----------
  Future<void> _writeTargetRad(double radPerSec) async {
    final characteristic = _chTarget;
    if (!_connected || characteristic == null) {
      throw StateError('속도 제어 연결이 준비되지 않았습니다.');
    }
    await characteristic.write(_f32le(radPerSec), withoutResponse: false);
  }

  Future<void> _writeVelPid(double p, double i, double d) async {
    final characteristic = _chVelPid;
    if (!_connected || characteristic == null) {
      throw StateError('속도 PID 연결이 준비되지 않았습니다.');
    }
    await characteristic.write(_packF32List([p, i, d]), withoutResponse: false);
    if (_active) m.setVelPid(p, i, d);
  }

  Future<void> _writeCurPi(double p, double i) async {
    final characteristic = _chCurPi;
    if (!_connected || characteristic == null) {
      throw StateError('전류 PI 연결이 준비되지 않았습니다.');
    }
    await characteristic.write(_packF32List([p, i]), withoutResponse: false);
    if (_active) m.setCurPi(p, i);
  }

  Future<(double, double, double)?> _readVelPid() async {
    if (_chVelPid == null) return null;
    final v = await _chVelPid!.read();
    final b = Uint8List.fromList(v);
    if (b.length < 12) return null;
    return (_readF32le(b, 0), _readF32le(b, 4), _readF32le(b, 8));
  }

  Future<(double, double)?> _readCurPi() async {
    if (_chCurPi == null) return null;
    final v = await _chCurPi!.read();
    final b = Uint8List.fromList(v);
    if (b.length < 8) return null;
    return (_readF32le(b, 0), _readF32le(b, 4));
  }

  // ---------- UI actions ----------
  Future<void> _sendDisplayRpm(String text, {RpmPreset? preset}) async {
    if (!_active) return;
    final target = double.tryParse(text.trim());
    if (target == null || !target.isFinite) return;
    if (target.abs() <= kStopEpsRpm) {
      _rpmSequence.cancel();
      _setRpmProfile(0);
      return;
    }
    if (_rpmSequence.busy || _pidBusy || preset == null) return;
    final gains = _profiles == null
        ? null
        : PidGains.parse(_profiles!.saved(preset));
    if (gains == null) {
      _showError('해당 RPM의 속도 PID와 전류 PI를 먼저 저장하세요.');
      return;
    }
    try {
      final operation = _rpmSequence.run(target, gains);
      if (mounted) setState(() {});
      await operation;
    } catch (error) {
      _rpmSequence.cancel();
      _setRpmProfile(0);
      _showError(error);
    } finally {
      if (mounted) setState(() {});
    }
  }

  void _setRpmProfile(double target) {
    if (!_active) return;
    final start = _currentCmdDispRpm;
    m.setRequestedDispRpm(target);
    _profileStartDispRpm = start;
    _profileTargetDispRpm = target;
    _profileDurationSec = target.abs() > start.abs() ? _accelSec : _decelSec;
    _profileStartTime = DateTime.now();
    _zeroCommandTime = null;
  }

  Future<void> _commandLoopTick() async {
    if (!_connected) return;
    if (_cmdWriteBusy) return;

    final target = _profileTargetDispRpm;
    final start = _profileStartDispRpm;
    final sec = _profileDurationSec;
    final startTime = _profileStartTime;

    if (startTime == null) return;

    double next;
    if (sec <= 0) {
      next = target;
    } else {
      final elapsed = DateTime.now().difference(startTime).inMicroseconds / 1e6;
      final a = (elapsed / sec).clamp(0.0, 1.0);
      next = start + (target - start) * a;
    }

    // if ((next - _currentCmdDispRpm).abs() <= 1e-9) return;

    _cmdWriteBusy = true;
    try {
      await _writeTargetRad(_displayRpmToMotorRad(next));
      if (!_active) return;
      _currentCmdDispRpm = next;
      m.setCommandDispRpm(next);
      if (next.abs() <= kStopEpsRpm) {
        _zeroCommandTime ??= DateTime.now();
        m.wf.reset();
        m.wrmsPct = null;
        m.wow2sigmaPct = null;
      }
    } catch (error) {
      _rpmSequence.cancel();
      _profileStartTime = null;
      _showError(error);
    } finally {
      _cmdWriteBusy = false;
    }
  }

  Future<void> _autoReadPid() async {
    if (!_connected || _pidBusy) return;
    final generation = _generation;
    _pidBusy = true;
    if (mounted) setState(() {});

    try {
      final vp = await _readVelPid();
      if (!_isCurrent(generation)) return;
      final cp = await _readCurPi();
      if (!_isCurrent(generation)) return;
      if (vp != null) m.setVelPid(vp.$1, vp.$2, vp.$3);
      if (cp != null) m.setCurPi(cp.$1, cp.$2);
      if (vp != null && cp != null && _profiles != null && mounted) {
        _captureGainDraft();
        await _profiles!.fillMissingFromDevice(
          PidGains(vp.$1, vp.$2, vp.$3, cp.$1, cp.$2),
        );
        if (_isCurrent(generation)) _showGainDraft();
      }
    } catch (error) {
      _showError(error);
    } finally {
      _pidBusy = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _applyVelPid() => _saveGainFields(['velP', 'velI', 'velD']);

  Future<void> _applyCurPi() => _saveGainFields(['curP', 'curI']);

  Future<void> _saveGainFields(List<String> fields) async {
    if (_profiles == null || _rpmSequence.busy || _pidBusy) return;
    _captureGainDraft();
    final preset = _editingPreset;
    final values = _profiles!.drafts[preset]!;
    if (fields.any((key) {
      final value = double.tryParse(values[key] ?? '');
      return value == null || !value.isFinite;
    })) {
      _showError('유효한 게인 값을 입력하세요.');
      return;
    }
    await _profiles!.save(preset, fields);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('게인 저장 완료. RPM 버튼을 누르면 적용됩니다.')),
      );
    }
  }

  Future<void> _savePresets() async {
    final first = _p1.text.trim();
    final second = _p2.text.trim();
    await _prefs?.setString('preset1', first);
    await _prefs?.setString('preset2', second);
  }

  void _cancelTimers() {
    _autoScanTimer?.cancel();
    _uiTimer?.cancel();
    _metricTimer?.cancel();
    _cmdLoopTimer?.cancel();
    _rpmSequence.cancel();
    _profileStartTime = null;
  }

  Future<void> _leave() async {
    if (_closing) return;
    setState(() => _closing = true);
    ++_generation;
    _cancelTimers();
    await _stopScan();
    await _disconnect();
    // A native scan/connect already in progress must finish before another
    // controller page starts using the shared Bluetooth adapter.
    try {
      await _scanTask;
    } catch (_) {}
    try {
      await _connectionTask;
    } catch (_) {}
    await _disconnect();
    if (!mounted) return;
    setState(() => _allowPop = true);
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _closing = true;
    ++_generation;
    _cancelTimers();

    if (_scanning || _scanTask != null) unawaited(_stopScan());
    final device = _device;
    if (device != null && device.isConnected) {
      unawaited(device.disconnect().catchError((Object _) {}));
    }

    _scanSub?.cancel();
    _connSub?.cancel();
    _notifySub?.cancel();

    _gearRatioCtl.dispose();
    _accelSecCtl.dispose();
    _decelSecCtl.dispose();

    _p1.dispose();
    _p2.dispose();

    _velP.dispose();
    _velI.dispose();
    _velD.dispose();
    _curP.dispose();
    _curI.dispose();

    m.plotRepaint.dispose();
    m.dispose();

    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      unawaited(_stopScan());
      // unawaited(_disconnect());
    }
  }

  // ================= UI =================
  @override
  Widget build(BuildContext context) {
    final pageTitle = _currentPageIndex == 0 ? "기본화면" : "설정화면";
    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) unawaited(_leave());
      },
      child: AbsorbPointer(
        absorbing: _closing,
        child: Scaffold(
          appBar: AppBar(
            leading: BackButton(onPressed: _leave),
            title: Text("FOC Turntable BLE - $pageTitle"),
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(56),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: SegmentedButton<int>(
                  segments: const [
                    ButtonSegment<int>(value: 0, label: Text("기본화면")),
                    ButtonSegment<int>(value: 1, label: Text("설정화면")),
                  ],
                  selected: {_currentPageIndex},
                  onSelectionChanged: (selection) {
                    setState(() {
                      _currentPageIndex = selection.first;
                    });
                  },
                ),
              ),
            ),
            actions: [
              if (_closing)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              IconButton(
                onPressed: _scanning
                    ? _stopScan
                    : () => _startScan(resetFound: true, timeoutSec: 6),
                icon: Icon(_scanning ? Icons.stop : Icons.search),
                tooltip: _scanning ? "스캔 중지" : "스캔",
              ),
            ],
          ),

          bottomNavigationBar: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: ElevatedButton(
                        onPressed:
                            (_connected && !_rpmSequence.busy && !_pidBusy)
                            ? () => _sendDisplayRpm(
                                _p1.text,
                                preset: RpmPreset.rpm33,
                              )
                            : null,
                        child: const Text("33.3 RPM"),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: ElevatedButton(
                        onPressed:
                            (_connected && !_rpmSequence.busy && !_pidBusy)
                            ? () => _sendDisplayRpm(
                                _p2.text,
                                preset: RpmPreset.rpm45,
                              )
                            : null,
                        child: const Text("45 RPM"),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.red,
                        ),
                        onPressed: _connected
                            ? () => _sendDisplayRpm("0")
                            : null,
                        child: const Text("정지"),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          body: Padding(
            padding: const EdgeInsets.all(14),
            child: IndexedStack(
              index: _currentPageIndex,
              children: [_buildHomePage(), _buildSettingsPage()],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHomePage() {
    return ListView(
      children: [
        _statusCard(),
        const SizedBox(height: 12),
        _telemetryCard(),
        const SizedBox(height: 12),
        _plotCard(),
      ],
    );
  }

  Widget _buildSettingsPage() {
    return ListView(
      children: [_pidCard(), const SizedBox(height: 12), _controlCard()],
    );
  }

  Widget _statusCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "장비 발견: ${_found ? "YES" : "NO"}"
              "${_lastRssi != null ? "  (RSSI $_lastRssi dBm)" : ""}",
            ),
            Text("연결 가능(최근 10초): ${_reachableNow ? "YES" : "NO"}"),
            if (_lastSeen != null) Text("마지막 발견: ${_lastSeen!.toLocal()}"),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    "연결 상태: ${_connected ? "CONNECTED" : "DISCONNECTED"}",
                  ),
                ),
                ElevatedButton(
                  onPressed: (_device != null && !_connected && !_connecting)
                      ? () async {
                          try {
                            await _connect();
                          } catch (_) {}
                        }
                      : null,
                  child: const Text("연결"),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: _connected ? _disconnect : null,
                  child: const Text("끊기"),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              "대상 디바이스: ${_device == null ? "(미지정)" : _device!.platformName}  "
              "${_device == null ? "" : _device!.remoteId.str}",
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _telemetryCard() {
    final hasWf =
        (m.targetDispRpm.abs() > kStopEpsRpm) &&
        (m.wrmsPct != null) &&
        (m.wow2sigmaPct != null);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "RPM: ${m.rpmDisp.toStringAsFixed(4)}",
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            ),
            // Text("Target RPM: ${m.targetDispRpm.toStringAsFixed(4)}"),
            Text(
              "ERR(rad/s): ${m.errRad.toStringAsFixed(4)}   loop(us): ${m.loopUs}",
            ),
            Text(
              "fs(est): ${m.fsHz == null ? "-" : m.fsHz!.toStringAsFixed(1)} Hz   ${m.metricNote}",
            ),

            // const SizedBox(height: 10),
            // Text("WRMS: ${hasWf ? "${m.wrmsPct!.toStringAsFixed(4)} %" : "--"}",
            //     style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            // Text("Wow 2σ: ${hasWf ? "${m.wow2sigmaPct!.toStringAsFixed(4)} %" : "--"}",
            //     style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }

  Widget _plotCard() => TurntablePlotCard(
    scaleLocked: _plotBounds != null,
    onToggleScale: () => setState(() {
      _plotBounds = _plotBounds == null
          ? TurntablePlotBounds.fromSeries(
              rpm: m.plotRpm,
              deviation: m.plotDevW,
            )
          : null;
    }),
    plot: TurntablePlot(
      repaint: m.plotRepaint,
      rpm: () => m.plotRpm,
      deviation: () => m.plotDevW,
      bounds: _plotBounds,
    ),
  );

  Widget _pidCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(child: Text("PID / PI 설정")),
                OutlinedButton(
                  onPressed: (_connected && !_pidBusy && !_rpmSequence.busy)
                      ? _autoReadPid
                      : null,
                  child: Text(_pidBusy ? "읽는 중..." : "자동 읽기"),
                ),
              ],
            ),
            const SizedBox(height: 10),

            SegmentedButton<RpmPreset>(
              segments: const [
                ButtonSegment(value: RpmPreset.rpm33, label: Text('33.3 RPM')),
                ButtonSegment(value: RpmPreset.rpm45, label: Text('45 RPM')),
              ],
              selected: {_editingPreset},
              onSelectionChanged: (selected) =>
                  _selectGainPreset(selected.first),
            ),
            const SizedBox(height: 8),
            const Text('속도별 게인을 저장한 뒤 RPM 버튼을 누르면 적용됩니다.'),
            const SizedBox(height: 10),
            const Text("Velocity PID (float[3])"),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(child: _numField(_velP, "P")),
                const SizedBox(width: 8),
                Expanded(child: _numField(_velI, "I")),
                const SizedBox(width: 8),
                Expanded(child: _numField(_velD, "D")),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed:
                      (_profiles != null && !_rpmSequence.busy && !_pidBusy)
                      ? _applyVelPid
                      : null,
                  child: const Text("저장"),
                ),
              ],
            ),

            const SizedBox(height: 14),
            const Text("Current PI (float[2])"),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(child: _numField(_curP, "P")),
                const SizedBox(width: 8),
                Expanded(child: _numField(_curI, "I")),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed:
                      (_profiles != null && !_rpmSequence.busy && !_pidBusy)
                      ? _applyCurPi
                      : null,
                  child: const Text("저장"),
                ),
              ],
            ),

            const SizedBox(height: 10),
            Text(
              "VelPID (read): ${m.velP == null ? "-" : "${m.velP!.toStringAsFixed(4)}, ${m.velI!.toStringAsFixed(4)}, ${m.velD!.toStringAsFixed(4)}"}\n"
              "CurPI  (read): ${m.curP == null ? "-" : "${m.curP!.toStringAsFixed(4)}, ${m.curI!.toStringAsFixed(4)}"}",
              style: const TextStyle(color: Colors.black54),
            ),
          ],
        ),
      ),
    );
  }

  Widget _controlCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text("구동 설정"),
            const SizedBox(height: 10),

            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _gearRatioCtl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(labelText: "기어비(기본: 10)"),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _accelSecCtl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(labelText: "가속 시간 (s)"),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _decelSecCtl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(labelText: "감속 시간 (s)"),
                  ),
                ),
              ],
            ),

            const SizedBox(height: 10),

            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton(
                onPressed: _applyDriveSettings,
                child: const Text("구동 설정 적용"),
              ),
            ),

            const Divider(height: 24),

            const Text("속도 지령 2개 (표시 RPM)"),
            const SizedBox(height: 10),

            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _p1,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                      signed: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: "Preset #1 (표시 RPM)",
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: (_connected && !_rpmSequence.busy && !_pidBusy)
                      ? () async {
                          await _savePresets();
                          await _sendDisplayRpm(
                            _p1.text,
                            preset: RpmPreset.rpm33,
                          );
                        }
                      : null,
                  child: const Text("전송1"),
                ),
              ],
            ),

            const SizedBox(height: 10),

            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _p2,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                      signed: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: "Preset #2 (표시 RPM)",
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: (_connected && !_rpmSequence.busy && !_pidBusy)
                      ? () async {
                          await _savePresets();
                          await _sendDisplayRpm(
                            _p2.text,
                            preset: RpmPreset.rpm45,
                          );
                        }
                      : null,
                  child: const Text("전송2"),
                ),
              ],
            ),

            const SizedBox(height: 12),

            Row(
              children: [
                OutlinedButton(
                  onPressed: () async {
                    await _savePresets();
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text("Preset 저장 완료")),
                      );
                    }
                  },
                  child: const Text("값 저장"),
                ),
                const SizedBox(width: 12),
                Text("스캔: ${_scanning ? "ON" : "OFF"}"),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _numField(TextEditingController c, String label) {
    return TextField(
      controller: c,
      keyboardType: const TextInputType.numberWithOptions(
        decimal: true,
        signed: true,
      ),
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        border: const OutlineInputBorder(),
      ),
    );
  }
}
