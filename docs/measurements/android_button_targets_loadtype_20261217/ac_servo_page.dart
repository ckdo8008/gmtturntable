import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'ac_servo_controller.dart';
import 'ac_servo_button_speeds.dart';
import 'ac_servo_direction.dart';
import 'ac_servo_discovery.dart';
import 'ac_servo_fault_panel.dart';
import 'ac_servo_protocol.dart';
import 'ac_servo_plot.dart';
import 'ac_servo_speed_profiles.dart';
import 'ac_servo_telemetry.dart';
import 'ac_servo_tuning_settings.dart';
import 'ble_adapter.dart';
import 'ble_permissions.dart';
import 'turntable_plot.dart';

const String kAcServoDeviceName = AcServoDiscovery.deviceName;

class AcServoPage extends StatefulWidget {
  const AcServoPage({
    super.key,
    this.controller,
    this.permissions,
    this.discovery,
    this.speedProfilesStore,
    this.buttonSpeedsStore,
  });

  final AcServoController? controller;
  final BlePermissions? permissions;
  final AcServoDiscovery? discovery;
  final ServoSpeedProfilesStore? speedProfilesStore;
  final ServoButtonSpeedsStore? buttonSpeedsStore;

  @override
  State<AcServoPage> createState() => _AcServoPageState();
}

class _AcServoPageState extends State<AcServoPage> with WidgetsBindingObserver {
  late final AcServoController _controller;
  late final BlePermissions _permissions;
  late final AcServoDiscovery _discovery;
  late final ServoSpeedProfilesStore _speedProfilesStore;
  late final ServoButtonSpeedsStore _buttonSpeedsStore;
  final _relativePosition = ServoRelativePosition();
  bool _observationConnected = false;
  String? _observationDeviceId;
  BlePermissionState? _permissionState;
  Future<BlePermissionState>? _permissionTask;
  String? _permissionError;
  bool _checkingPermissions = false;
  bool _preparingBluetooth = false;
  bool _initializingBluetooth = false;
  bool _foreground = true;
  Completer<void>? _resumeWaiter;
  final _rpm = TextEditingController(text: '5');
  final _ratioN = TextEditingController();
  final _ratioD = TextEditingController();
  StreamSubscription<List<ScanResult>>? _scanSubscription;
  Future<void>? _scanTask;
  Future<void>? _connectionTask;
  Timer? _clock;
  Timer? _autoScanTimer;
  final _plotModel = AcServoPlotModel();
  TurntablePlotBounds? _plotBounds;
  StreamSubscription<ServoTelemetrySample>? _telemetrySubscription;
  DateTime? _lastHistoryAt;
  bool _scanning = false;
  bool _leaving = false;
  bool _canPop = false;
  int _tab = 0;
  int _scanGeneration = 0;
  String? _scanError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller =
        widget.controller ??
        AcServoController(
          automaticFaultRecovery: false,
          automaticStopInitialization: false,
        );
    _permissions = widget.permissions ?? BlePermissions();
    _discovery = widget.discovery ?? AcServoDiscovery();
    _speedProfilesStore =
        widget.speedProfilesStore ?? SharedPreferencesServoSpeedProfilesStore();
    _buttonSpeedsStore =
        widget.buttonSpeedsStore ?? SharedPreferencesServoButtonSpeedsStore();
    _discovery.addListener(_discoveryChanged);
    _controller.addListener(_changed);
    _telemetrySubscription = _controller.telemetrySamples.listen(
      _ingestTelemetry,
    );
    _syncObservation();
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_initializeBluetooth());
    });
    _clock = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (mounted) setState(() {});
    });
    _autoScanTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!mounted ||
          !_foreground ||
          _leaving ||
          _checkingPermissions ||
          _preparingBluetooth ||
          _permissionState?.granted != true ||
          _controller.connected ||
          _controller.connecting ||
          _connectionTask != null ||
          _discovery.found ||
          _scanTask != null) {
        return;
      }
      unawaited(
        _scan(resetFound: false, timeoutSec: 4, requestPermissions: false),
      );
    });
  }

  void _discoveryChanged() {
    if (mounted && !_leaving) setState(() {});
  }

  Future<void> _initializeBluetooth() async {
    final generation = _scanGeneration;
    _initializingBluetooth = true;
    _preparingBluetooth = true;
    try {
      if (!await _ensurePermissions(request: true)) return;
      if (!await _readyToScan(generation)) return;
      if (Platform.isAndroid) {
        await _ensureAdapterReady(generation, requestEnable: true);
      }
    } catch (error) {
      if (mounted && !_leaving) {
        setState(() => _scanError = 'Bluetooth 준비 실패: $error');
      }
    } finally {
      _preparingBluetooth = false;
      _initializingBluetooth = false;
      if (mounted && !_leaving) setState(() {});
    }
  }

  Future<bool> _ensureAdapterReady(
    int generation, {
    required bool requestEnable,
  }) async {
    if (!await FlutterBluePlus.isSupported) {
      throw StateError('이 기기에서는 BLE를 사용할 수 없습니다.');
    }
    if (!await _readyToScan(generation)) return false;
    // adapterStateNow is only a cache. At a cold start it can be unknown even
    // when Android Bluetooth is already on; the stream queries that first state.
    var state = await readBleAdapterState();
    if (!await _readyToScan(generation)) return false;
    if (state == BluetoothAdapterState.off &&
        Platform.isAndroid &&
        requestEnable) {
      await FlutterBluePlus.turnOn();
      if (!await _readyToScan(generation)) return false;
      state = await readBleAdapterState();
      if (!await _readyToScan(generation)) return false;
    }
    if (state == BluetoothAdapterState.on) return true;
    if (state == BluetoothAdapterState.unauthorized) {
      throw StateError('Bluetooth 사용 권한을 확인하세요.');
    }
    if (state == BluetoothAdapterState.unavailable) {
      throw StateError('이 기기에서는 BLE를 사용할 수 없습니다.');
    }
    throw StateError('Bluetooth를 켠 뒤 상단 스캔 버튼을 누르세요.');
  }

  void _changed() {
    if (!mounted || _leaving) return;
    _syncObservation();
    final receivedAt = _controller.statusReceivedAt;
    if (receivedAt != null && receivedAt != _lastHistoryAt) {
      _lastHistoryAt = receivedAt;
      _plotModel.ingestStatus(
        _controller.status!,
        highRateExpected:
            _controller.telemetryArmed ||
            (_controller.telemetrySubscribed &&
                _controller.telemetrySession != null),
        cwMotorSign: _controller.cwMotorSign,
      );
      if (_controller.feedbackFresh) {
        _relativePosition.ingestStatus(_controller.status!);
      }
    }
    if (!_controller.connected) _plotModel.reset();
    setState(() {});
  }

  void _ingestTelemetry(ServoTelemetrySample sample) {
    if (!mounted || _leaving) return;
    final status = _controller.status;
    if (status == null || status.boot != sample.boot) return;
    _plotModel.ingestTelemetry(
      sample,
      ratioN: status.ratioN,
      ratioD: status.ratioD,
      cwMotorSign: _controller.cwMotorSign,
    );
  }

  void _syncObservation() {
    final c = _controller;
    if (_observationConnected != c.connected ||
        (c.connected && _observationDeviceId != c.deviceId)) {
      _relativePosition.reset();
      _plotModel.reset();
      _plotBounds = null;
      _lastHistoryAt = null;
    }
    _observationConnected = c.connected;
    _observationDeviceId = c.connected ? c.deviceId : null;
  }

  Future<void> _act(Future<void> Function() action) async {
    try {
      await action();
    } catch (error) {
      if (!mounted || _leaving) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }

  Future<bool> _ensurePermissions({bool request = false}) async {
    final pending = _permissionTask;
    if (pending != null) {
      try {
        await pending;
      } catch (_) {}
      if (!request) return _permissionState?.granted ?? false;
    }
    if (!mounted || _leaving) return false;
    setState(() {
      _checkingPermissions = true;
      _permissionError = null;
    });
    final task = _permissions.check(request: request);
    _permissionTask = task;
    try {
      final state = await task;
      if (!mounted || _leaving) return false;
      setState(() => _permissionState = state);
      return state.granted;
    } catch (error) {
      if (mounted && !_leaving) {
        setState(() {
          _permissionState = null;
          _permissionError = 'BLE 권한을 확인할 수 없습니다: $error';
        });
      }
      return false;
    } finally {
      if (identical(_permissionTask, task)) {
        _permissionTask = null;
        if (mounted) setState(() => _checkingPermissions = false);
      }
    }
  }

  Future<bool> _readyToScan(int generation) async {
    if (!_foreground && mounted && !_leaving) {
      await (_resumeWaiter ??= Completer<void>()).future;
    }
    return mounted && !_leaving && _foreground && generation == _scanGeneration;
  }

  void _releaseResumeWaiter() {
    final waiter = _resumeWaiter;
    _resumeWaiter = null;
    if (waiter != null && !waiter.isCompleted) waiter.complete();
  }

  Future<void> _openPermissionSettings({bool location = false}) async {
    try {
      final opened = location
          ? await _permissions.openLocationSettings()
          : await _permissions.openAppSettings();
      if (!opened) throw StateError('설정 화면을 열 수 없습니다.');
    } catch (error) {
      if (mounted && !_leaving) {
        setState(() => _permissionError = error.toString());
      }
    }
  }

  Future<void> _scan({
    bool resetFound = true,
    int timeoutSec = 6,
    bool requestPermissions = true,
  }) async {
    if (_scanTask != null ||
        _initializingBluetooth ||
        _controller.connected ||
        _controller.connecting ||
        _leaving) {
      return;
    }
    final task = _runScan(
      resetFound: resetFound,
      timeoutSec: timeoutSec,
      requestPermissions: requestPermissions,
    );
    _scanTask = task;
    try {
      await task;
    } finally {
      if (identical(_scanTask, task)) _scanTask = null;
    }
  }

  Future<void> _runScan({
    required bool resetFound,
    required int timeoutSec,
    required bool requestPermissions,
  }) async {
    final generation = ++_scanGeneration;
    _preparingBluetooth = true;
    setState(() {
      _scanError = null;
      _scanning = true;
    });
    if (resetFound) _discovery.reset();
    try {
      if (!await _ensurePermissions(request: requestPermissions)) return;
      if (!await _readyToScan(generation)) return;
      if (!await _ensureAdapterReady(
        generation,
        requestEnable: requestPermissions,
      )) {
        return;
      }
      await _scanSubscription?.cancel();
      if (!await _readyToScan(generation)) return;
      _scanSubscription = FlutterBluePlus.onScanResults.listen(
        (results) {
          if (!mounted || _leaving || generation != _scanGeneration) return;
          if (_discovery.accept(results)) unawaited(_stopScan());
        },
        onError: (Object error) {
          if (mounted && generation == _scanGeneration) {
            setState(() => _scanError = error.toString());
          }
        },
      );
      // Filter received names above so cached platform names can also match
      // when the advertisement does not contain a name or service UUID.
      _preparingBluetooth = false;
      await FlutterBluePlus.startScan(
        timeout: Duration(seconds: timeoutSec),
        androidCheckLocationServices:
            _permissionState?.requiresLocationService ?? false,
      );
      if (!mounted || _leaving || generation != _scanGeneration) {
        await FlutterBluePlus.stopScan();
        return;
      }
      await FlutterBluePlus.isScanning.where((scanning) => !scanning).first;
    } catch (error) {
      if (mounted && !_leaving && generation == _scanGeneration) {
        setState(() => _scanError = '검색 실패: $error');
      }
    } finally {
      _preparingBluetooth = false;
      if (mounted && generation == _scanGeneration) {
        setState(() => _scanning = false);
      }
    }
  }

  Future<void> _stopScan() async {
    ++_scanGeneration;
    _releaseResumeWaiter();
    await _scanSubscription?.cancel();
    _scanSubscription = null;
    if (_scanning) {
      try {
        await FlutterBluePlus.stopScan();
      } catch (_) {}
    }
    if (mounted) setState(() => _scanning = false);
  }

  Future<void> _connect() async {
    if (_connectionTask != null || _leaving) return;
    final device = _discovery.device;
    if (device == null) return;
    final task = _connectDevice(device);
    _connectionTask = task;
    try {
      await task;
    } finally {
      if (identical(_connectionTask, task)) _connectionTask = null;
    }
  }

  Future<void> _connectDevice(BluetoothDevice device) async {
    await _stopScan();
    await _scanTask;
    if (!mounted || _leaving) return;
    if (!await _ensurePermissions(request: true)) return;
    if (!mounted || _leaving) return;
    await _act(() => _controller.connect(device));
  }

  Future<void> _leave() async {
    if (_leaving) return;
    setState(() => _leaving = true);
    await _stopScan();
    try {
      await _controller.disconnect();
    } catch (_) {}
    try {
      await _scanTask;
    } catch (_) {}
    try {
      await _connectionTask;
    } catch (_) {}
    try {
      await _controller.disconnect();
    } catch (_) {}
    if (!mounted) return;
    setState(() => _canPop = true);
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      _releaseResumeWaiter();
      if (!_checkingPermissions) unawaited(_ensurePermissions());
    } else if (!_preparingBluetooth) {
      // Permission and Bluetooth-enable dialogs temporarily obscure this page.
      // Keep the pending user action, but start scanning only after resume.
      unawaited(_stopScan());
    }
    if (state == AppLifecycleState.resumed && _controller.connected) {
      unawaited(_act(_controller.refreshStatus));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clock?.cancel();
    _autoScanTimer?.cancel();
    ++_scanGeneration;
    _releaseResumeWaiter();
    if (_scanning) {
      unawaited(FlutterBluePlus.stopScan().catchError((Object _) {}));
    }
    _scanSubscription?.cancel();
    _controller.removeListener(_changed);
    _telemetrySubscription?.cancel();
    _plotModel.dispose();
    _discovery.removeListener(_discoveryChanged);
    if (widget.discovery == null) _discovery.dispose();
    if (widget.controller == null) _controller.dispose();
    _rpm.dispose();
    _ratioN.dispose();
    _ratioD.dispose();
    super.dispose();
  }

  bool get _canRun =>
      _controller.connected &&
      _controller.statusFresh &&
      !_controller.busy &&
      !_leaving &&
      (_controller.info?.supportsControl ?? false) &&
      _controller.unresolvedRequest == null;
  bool get _canStart =>
      [0, 2, 4, 5].contains(_controller.status?.state) &&
      (!_controller.preparedContextProtected ||
          _controller.preparedContextVerified);
  bool get _canChangeSpeed => [6, 7].contains(_controller.status?.state);

  Future<void> _playPreset(int preset) => _act(
    () => _controller.playProductPreset(
      preset,
      profilesStore: _speedProfilesStore,
      buttonSpeedsStore: _buttonSpeedsStore,
    ),
  );

  Future<void> _stop() => _act(() async {
    await _controller.stop();
    if (!mounted || _leaving) return;
    final note = _controller.stopRecoveryNote;
    if (_controller.stopInitializationRecovered && note != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(note)));
    }
  });

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    final pageTitle = _tab == 0 ? '기본화면' : '설정화면';
    final canPlay = _canRun && (_canStart || _canChangeSpeed);
    return PopScope(
      canPop: _canPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
      },
      child: AbsorbPointer(
        absorbing: _leaving,
        child: Scaffold(
          appBar: AppBar(
            leading: BackButton(onPressed: _leave),
            title: Text('AC Servo Turntable BLE - $pageTitle'),
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(56),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 0, label: Text('기본화면')),
                    ButtonSegment(value: 1, label: Text('설정화면')),
                  ],
                  selected: {_tab},
                  onSelectionChanged: (selection) =>
                      setState(() => _tab = selection.first),
                ),
              ),
            ),
            actions: [
              if (_leaving || c.connecting)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              IconButton(
                key: const ValueKey('servo-scan'),
                onPressed:
                    !c.connected &&
                        !c.connecting &&
                        !_checkingPermissions &&
                        !_initializingBluetooth
                    ? (_scanning ? _stopScan : () => _scan())
                    : null,
                icon: Icon(_scanning ? Icons.stop : Icons.search),
                tooltip: _scanning ? '스캔 중지' : '스캔',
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
                        key: const ValueKey('servo-preset-33'),
                        onPressed: canPlay ? () => _playPreset(0) : null,
                        child: const Text('33.3 RPM'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: ElevatedButton(
                        key: const ValueKey('servo-preset-45'),
                        onPressed: canPlay ? () => _playPreset(1) : null,
                        child: const Text('45 RPM'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: ElevatedButton(
                        key: const ValueKey('servo-stop'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.red,
                        ),
                        onPressed:
                            c.connected &&
                                !c.stopping &&
                                (c.info?.supportsControl ?? false)
                            ? _stop
                            : null,
                        child: Text(c.stopping ? '정지 중' : '정지'),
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
              index: _tab,
              children: [
                ListView(
                  children: [
                    AcServoFaultPanel(controller: c),
                    _statusCard(),
                    if (c.error != null) _notice(c.error!, error: true),
                    if (_hasCommunicationDiagnostic) _unknownResult(),
                    ..._operationWidgets(),
                  ],
                ),
                ListView(
                  children: [
                    AcServoFaultPanel(controller: c),
                    if (c.error != null) _notice(c.error!, error: true),
                    if (_hasCommunicationDiagnostic) _unknownResult(),
                    if (c.stopRecoveryNote != null)
                      _notice(
                        c.stopRecoveryNote!,
                        error: !c.stopInitializationRecovered,
                      ),
                    ..._settingsWidgets(),
                    _connectionDetailsCard(),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _card(String title, List<Widget> children, {Widget? trailing}) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                ?trailing,
              ],
            ),
            const SizedBox(height: 16),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _notice(String text, {bool error = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Text(
      text,
      style: TextStyle(
        color: error
            ? Theme.of(context).colorScheme.error
            : Theme.of(context).colorScheme.onSurfaceVariant,
        height: 1.6,
      ),
    ),
  );

  Widget _statusCard() {
    final c = _controller;
    final device = _discovery.device;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '장비 발견: ${_discovery.found ? "YES" : "NO"}'
              '${_discovery.rssi == null ? "" : "  (RSSI ${_discovery.rssi} dBm)"}',
            ),
            Text('연결 가능(최근 10초): ${_discovery.reachableNow ? "YES" : "NO"}'),
            if (_discovery.lastSeen != null)
              Text('마지막 발견: ${_discovery.lastSeen!.toLocal()}'),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '연결 상태: ${c.connected ? "CONNECTED" : "DISCONNECTED"}',
                  ),
                ),
                ElevatedButton(
                  key: const ValueKey('servo-connect'),
                  onPressed:
                      device != null &&
                          !c.connected &&
                          !c.connecting &&
                          _connectionTask == null &&
                          !_initializingBluetooth &&
                          !_checkingPermissions
                      ? _connect
                      : null,
                  child: Text(c.connecting ? '연결 중' : '연결'),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  key: const ValueKey('servo-disconnect'),
                  onPressed: c.connected || c.connecting
                      ? () => _act(c.disconnect)
                      : null,
                  child: const Text('끊기'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '대상 디바이스: ${device == null ? "(미지정)" : kAcServoDeviceName}  '
              '${device?.remoteId.str ?? ""}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 6),
            Text('스캔: ${_scanning ? "ON" : "OFF"}'),
            Text(c.phase),
            if (c.stopRecoveryNote != null)
              _notice(
                c.stopRecoveryNote!,
                error: !c.stopInitializationRecovered,
              ),
            if (c.connected)
              Text(
                '장치 상태: ${c.status?.stateLabel ?? "확인 중"} · 제어권: ${c.status?.ownerLabel ?? "확인 중"}',
              ),
            if (_permissionState?.granted != true ||
                _permissionError != null) ...[
              const SizedBox(height: 8),
              _permissionPanel(),
            ],
            if (_scanError != null) _notice(_scanError!, error: true),
            _notice(
              c.info == null || c.info!.supportsIndependentOperation
                  ? 'START 완료 후에는 앱 종료·연결 해제 후에도 회전이 계속됩니다. 정지는 별도로 완료를 확인하세요.'
                  : '연결 해제를 정지 완료로 판단하지 마세요.',
            ),
          ],
        ),
      ),
    );
  }

  bool get _hasCommunicationDiagnostic =>
      _controller.unresolvedRequest != null ||
      _controller.lastCommandWriteFailure != null ||
      _controller.lastQueryWriteFailure != null ||
      _controller.lastUnmatchedCommandError != null;

  Widget _unknownResult() {
    final c = _controller;
    final unresolved = c.unresolvedRequest;
    final failure = c.lastCommandWriteFailure;
    final queryFailure = c.lastQueryWriteFailure;
    final unmatched = c.lastUnmatchedCommandError;
    return _card(unresolved != null ? '명령 결과 미확정' : '통신 오류 기록', [
      Text(
        '장치 보고 상태: ${c.status?.stateLabel ?? "미확인"} (${c.status?.state ?? "?"}) · '
        '제어권: ${c.status?.ownerLabel ?? "미확인"}',
        key: const ValueKey('servo-unresolved-device-state'),
      ),
      if (unresolved != null) ...[
        Text(
          '미확정 요청: ${_opcode(unresolved.opcode)} · request ${unresolved.requestId}',
          key: const ValueKey('servo-unresolved-request'),
        ),
        Text('boot ${unresolved.boot} · token ${unresolved.token}'),
      ],
      if (failure != null) ...[
        const SizedBox(height: 8),
        Text(
          '패킷 쓰기 실패: ${failure.commandLabel} · request ${failure.requestId}',
          key: const ValueKey('servo-command-write-failure'),
        ),
        Text('기록 시각: ${failure.receivedAt.toIso8601String()}'),
        Text('boot ${failure.boot} · token ${failure.token}'),
        Text(
          '쓰기 시도 패킷 ${failure.packetIndex}/${failure.packetCount} · ${failure.packetLength}바이트 '
          '(상한 ${failure.maxPacketLength}) · offset ${failure.fragmentOffset}/${failure.fragmentTotal}',
        ),
        Text(failure.cause),
        Text(
          failure.finalResultAlreadyReceived
              ? '장치 최종 응답 수신 뒤 쓰기 확인 오류가 기록되었습니다. 실제 최종 결과와 함께 확인하세요.'
              : '장치의 실행·정지 완료를 이 쓰기 오류만으로 판정할 수 없습니다.',
        ),
        const Text(
          'Android ATT/GATT 오류 번호는 장치 명령 결과 코드와 별개입니다. GATT_UNLIKELY(14)를 STOP_UNKNOWN(14) 응답으로 취급하지 않습니다.',
        ),
      ],
      if (unmatched != null) ...[
        const SizedBox(height: 8),
        Text(
          '요청과 연결되지 않은 ERROR: ${_opcode(unmatched.opcode)} · request ${unmatched.requestId} · 장치 응답 코드 ${unmatched.status}',
          key: const ValueKey('servo-unmatched-command-error'),
        ),
        Text('기록 시각: ${unmatched.receivedAt.toIso8601String()}'),
        const Text('이 ERROR를 현재 요청의 완료나 성공으로 처리하지 않습니다.'),
      ],
      if (queryFailure != null) ...[
        const SizedBox(height: 8),
        Text(
          '결과 조회 패킷 쓰기 실패: ${queryFailure.commandLabel} · request ${queryFailure.requestId}',
          key: const ValueKey('servo-query-write-failure'),
        ),
        Text('기록 시각: ${queryFailure.receivedAt.toIso8601String()}'),
        Text(queryFailure.cause),
        const Text('이 조회 오류는 원래 명령의 실행·정지 결과를 확정하지 않습니다.'),
      ],
      if (unresolved != null)
        const Text('상태와 이전 요청의 결과를 조회해 확인하세요. 구동 명령을 자동 재전송하지 않습니다.'),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          if (unresolved != null)
            OutlinedButton.icon(
              key: const ValueKey('servo-unresolved-query'),
              onPressed: c.connected && !c.busy
                  ? () => _act(c.queryUnresolved)
                  : null,
              icon: const Icon(Icons.manage_search),
              label: const Text('이전 요청 결과 확인'),
            ),
          OutlinedButton.icon(
            key: const ValueKey('servo-unresolved-copy'),
            onPressed: () async {
              await Clipboard.setData(
                ClipboardData(text: servoFaultDiagnosticReport(c)),
              );
              if (!mounted || _leaving) return;
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('장치 진단 정보를 복사했습니다.')),
              );
            },
            icon: const Icon(Icons.copy),
            label: const Text('진단 정보 복사'),
          ),
        ],
      ),
    ]);
  }

  List<Widget> _operationWidgets({bool settings = false}) {
    final c = _controller;
    final s = c.status;
    final state = s?.state;
    final canStart = _canStart;
    final canChange = [6, 7].contains(state);
    final canRun = _canRun;
    return [
      if (!settings)
        AnimatedBuilder(
          animation: _plotModel,
          builder: (context, _) {
            final telemetry = c.lastTelemetry;
            final fresh = telemetry == null
                ? c.feedbackFresh
                : c.telemetryFresh;
            final rpm = telemetry == null
                ? s?.outputEstimatedRpm
                : telemetry.outputRpm(s?.ratioN ?? 1, s?.ratioD ?? 1);
            final productRpm = rpm == null ? null : rpm * c.cwMotorSign;
            final motorRpm = telemetry?.motorRpm ?? s?.motorRpm;
            return _card('출력축 속도', [
              Text(
                'RPM: ${fresh && productRpm != null ? productRpm.toStringAsFixed(6) : "—"}',
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const Text('RPM · Estimated (모터 엔코더 / 감속비)'),
              const Text('정상 재생 방향: 플래터 상면 시계방향(CW)'),
              const SizedBox(height: 16),
              Wrap(
                spacing: 24,
                runSpacing: 12,
                children: [
                  _metric(
                    '모터 RPM · BLE 부호',
                    fresh && motorRpm != null
                        ? motorRpm.toStringAsFixed(5)
                        : '—',
                  ),
                  _metric(
                    '관측 시작 후 출력축 회전 · Estimated',
                    c.feedbackFresh
                        ? _relativePosition
                                  .outputRelativeTurns(
                                    cwMotorSign: c.cwMotorSign,
                                  )
                                  ?.toStringAsFixed(3) ??
                              '—'
                        : '—',
                  ),
                  _metric(
                    '관측 시작 후 출력축 각도 · Estimated',
                    c.feedbackFresh
                        ? '${_relativePosition.outputRelativeDegrees(cwMotorSign: c.cwMotorSign)?.toStringAsFixed(2) ?? "—"}°'
                        : '—',
                  ),
                  _metric('감속비', s == null ? '—' : '${s.ratioN} : ${s.ratioD}'),
                ],
              ),
              _notice(
                fresh ? '최신 피드백 수신 중' : '현재 측정값 없음 · 피드백 유효성과 수신 경과 시간을 확인합니다.',
              ),
              const Text(
                '회전수·각도는 같은 운전 세션에서 관측을 시작한 시점 기준입니다. 출력축 추정값이며 플래터 실측값은 아닙니다.',
              ),
            ]);
          },
        ),
      if (!settings) _plotCard(),
      if (!settings) _telemetryCard(),
      if (settings)
        _card('속도 지령 및 피드백', [
          AnimatedBuilder(
            animation: _plotModel,
            builder: (context, _) {
              final telemetry = c.lastTelemetry;
              final fresh = telemetry == null
                  ? c.feedbackFresh
                  : c.telemetryFresh;
              final command = telemetry == null
                  ? s?.outputTargetRpm
                  : telemetry.outputTargetRpm(s?.ratioN ?? 1, s?.ratioD ?? 1);
              final actual = telemetry == null
                  ? s?.outputEstimatedRpm
                  : telemetry.outputRpm(s?.ratioN ?? 1, s?.ratioD ?? 1);
              final motorCommand =
                  telemetry?.targetMotorRpm ?? s?.targetMotorRpm;
              final motorActual = telemetry?.motorRpm ?? s?.motorRpm;
              String rpm(double? value, {bool product = false}) =>
                  fresh && value != null
                  ? (value * (product ? c.cwMotorSign : 1)).toStringAsFixed(6)
                  : '—';
              return Wrap(
                spacing: 20,
                runSpacing: 12,
                children: [
                  KeyedSubtree(
                    key: const ValueKey('servo-command-rpm'),
                    child: _metric(
                      '지령 속도 · 출력축 RPM',
                      rpm(command, product: true),
                    ),
                  ),
                  KeyedSubtree(
                    key: const ValueKey('servo-actual-rpm'),
                    child: _metric(
                      '실제 속도 · 출력축 RPM',
                      rpm(actual, product: true),
                    ),
                  ),
                  _metric('모터 지령 RPM · BLE 부호', rpm(motorCommand)),
                  _metric('모터 실제 RPM · BLE 부호', rpm(motorActual)),
                ],
              );
            },
          ),
          const SizedBox(height: 14),
          TextField(
            key: const ValueKey('servo-speed-request'),
            controller: _rpm,
            enabled: !c.busy,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: '사용자 지정 출력축 RPM',
              border: OutlineInputBorder(),
              helperText: '0보다 큰 속도 · 감속비 적용 후 모터 상한 검사',
            ),
          ),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const ValueKey('servo-start'),
              onPressed:
                  canRun &&
                      (canChange ||
                          (canStart && (c.info?.supportsCustomStart ?? false)))
                  ? () => _act(() async {
                      final value = double.tryParse(_rpm.text.trim());
                      if (value == null || !value.isFinite || value <= 0) {
                        throw const FormatException('0보다 큰 RPM을 입력하세요.');
                      }
                      final productRpm = value;
                      if (canChange) {
                        await c.setProductSpeed(productRpm);
                      } else {
                        await c.startProductRpm(productRpm);
                      }
                    })
                  : null,
              icon: Icon(canChange ? Icons.speed : Icons.play_arrow),
              label: Text(canChange ? '속도 변경' : '운전 시작'),
            ),
          ),
          if (c.info != null)
            _notice(
              '모터 속도 상한 ${(c.info!.motorLimitMrpm / 1000).toStringAsFixed(1)} RPM. 시작 시 게인·필터 설정을 변경하지 않습니다.',
            ),
        ]),
      if (!settings)
        _card('서보 상태', [
          Wrap(
            spacing: 24,
            runSpacing: 16,
            children: [
              _metric('Controlword', _hex(s?.controlword)),
              _metric('Statusword', _hex(s?.statusword)),
              _metric('드라이브 오류', _hex(s?.driveError)),
              _metric('WKC', s == null ? '—' : '${s.wkcSigned}'),
              _metric('OFF 확인', _evidence(s, 1)),
              _metric('INIT 확인', _evidence(s, 2)),
              _metric('종료 완료 확인', _evidence(s, 4)),
            ],
          ),
          _notice('정지 완료와 제어권 반납은 별도 동작입니다. 화면의 정지 명령은 하드웨어 비상정지를 대신하지 않습니다.'),
        ]),
    ];
  }

  void _togglePlotScale() {
    if (_plotBounds != null) {
      setState(() => _plotBounds = null);
      return;
    }
    final points = _plotModel.points;
    final bounds = TurntablePlotBounds.fromSeries(
      rpm: [for (final p in points) TurntablePlotPoint(p.timeSec, p.rpm)],
      deviation: [
        for (final p in points)
          TurntablePlotPoint(p.timeSec, p.weightedDeviationPct),
      ],
    );
    if (bounds == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('표본을 수신한 뒤 축을 고정하세요.')));
      return;
    }
    setState(() => _plotBounds = bounds);
  }

  Widget _plotCard() => TurntablePlotCard(
    plot: AcServoPlot(model: _plotModel, bounds: _plotBounds),
    scaleLocked: _plotBounds != null,
    onToggleScale: _togglePlotScale,
  );

  Widget _telemetryCard() {
    final c = _controller;
    return _card('계측 정보', [
      AnimatedBuilder(
        animation: _plotModel,
        builder: (context, _) {
          final rate = _plotModel.estimatedSampleHz;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${_plotModel.sourceLabel} · 수신 표본율: ${rate == null ? "—" : rate.toStringAsFixed(1)} Hz · 최근 20초 유효 ${_plotModel.sampleCount} / ${_plotModel.retainedCount} 표본',
              ),
              const Text('CW 정상 재생 + · 출력축 Estimated'),
              const SizedBox(height: 10),
              Wrap(
                spacing: 20,
                runSpacing: 10,
                children: [
                  _metric(
                    '평균 RPM',
                    _plotModel.meanRpm?.toStringAsFixed(6) ?? '—',
                  ),
                  _metric(
                    'Peak-to-peak RPM',
                    _plotModel.peakToPeakRpm?.toStringAsFixed(6) ?? '—',
                  ),
                  _metric(
                    '목표 편차 RMS · 비가중',
                    _plotModel.rmsDeviationPct == null
                        ? '—'
                        : '${_plotModel.rmsDeviationPct!.toStringAsFixed(5)} %',
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                '구간 누락 ${_plotModel.missingCount} · 중복 ${_plotModel.duplicateCount} · 역순 ${_plotModel.outOfOrderCount} · 무효 ${_plotModel.invalidCount} · 드라이브 오류 표본 ${_plotModel.faultCount}',
              ),
              if (_plotModel.firstCycle != null)
                Text(
                  '수집 구간 #${_plotModel.firstCycle}–#${_plotModel.lastCycle} · 수집 시작 전 미관측 ${_plotModel.initialUnobservedCount}주기',
                ),
            ],
          );
        },
      ),
      const Text(
        '그래프 주황색은 평균을 제거하고 필터 처리한 편차입니다. 목표 편차 RMS는 비가중 원시 편차이며 표준 W&F 수치가 아닙니다.',
      ),
      if (c.telemetryNote.isNotEmpty) _notice(c.telemetryNote),
      if (c.telemetrySummary != null) ...[
        const SizedBox(height: 8),
        Text(
          '장치 계측 요약: 시도 ${c.telemetrySummary!.attempts} / 수신 ${c.telemetrySummary!.received} / BLE 폐기 ${c.telemetrySummary!.bleDropped}',
        ),
      ],
      if (c.telemetrySummaryPending)
        TextButton(
          onPressed: c.connected && !c.busy
              ? () => _act(c.refreshTelemetrySummary)
              : null,
          child: const Text('계측 요약 다시 조회'),
        ),
    ]);
  }

  String _hex(int? value) => value == null
      ? '—'
      : '0x${value.toRadixString(16).padLeft(4, '0').toUpperCase()}';
  String _opcode(int value) =>
      '0x${value.toRadixString(16).padLeft(2, '0').toUpperCase()}';
  String _evidence(ServoStatus? status, int bit) =>
      !_controller.connected || status == null
      ? '—'
      : (status.evidence & bit) != 0
      ? '확인됨'
      : '미확인';
  Widget _metric(String label, String value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: TextStyle(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          fontSize: 12,
        ),
      ),
      const SizedBox(height: 6),
      Text(
        value,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w500),
      ),
    ],
  );

  List<Widget> _settingsWidgets() {
    final c = _controller;
    final canEdit = c.canConfigure && !c.busy && c.unresolvedRequest == null;
    final canSetRatio =
        c.connected &&
        !c.preparedContextProtected &&
        !c.busy &&
        c.unresolvedRequest == null &&
        (c.info?.supportsControl ?? false) &&
        [0, 2, 4].contains(c.status?.state) &&
        c.statusReceivedAt != null &&
        DateTime.now().difference(c.statusReceivedAt!).inMilliseconds <= 2000;
    return [
      _notice(
        '33.3RPM과 45RPM의 튜닝값을 각각 저장합니다. 해당 RPM을 누르면 필요한 초기화·준비와 저장값 적용을 자동 처리합니다. 튜닝값이 달라지면 정지 확인 후 적용하고 재생합니다.',
      ),
      AcServoTuningSettings(
        controller: c,
        active: _tab == 1,
        autoRead: false,
        speedProfilesStore: _speedProfilesStore,
        buttonSpeedsStore: _buttonSpeedsStore,
        onReadCurrent: c.prepareSettingsForRead,
        speedControl: Column(children: _operationWidgets(settings: true)),
      ),
      _card('감속비 · RAM', [
        Text(
          '장치 현재값: ${c.status == null ? '—' : '${c.status!.ratioN} : ${c.status!.ratioD}'}',
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _ratioN,
                enabled: canSetRatio,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: '모터 (분자)',
                  hintText: '10',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12),
              child: Text(':'),
            ),
            Expanded(
              child: TextField(
                controller: _ratioD,
                enabled: canSetRatio,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: '출력축 (분모)',
                  hintText: '1',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: canSetRatio
              ? () => _act(() async {
                  final n = int.tryParse(_ratioN.text.trim());
                  final d = int.tryParse(_ratioD.text.trim());
                  if (n == null ||
                      d == null ||
                      n < 1 ||
                      n > 10000 ||
                      d < 1 ||
                      d > 10000) {
                    throw const FormatException('분자와 분모는 1~10000 정수로 입력하세요.');
                  }
                  await c.setRatio(n, d);
                })
              : null,
          child: const Text('감속비 적용'),
        ),
        _notice('재부팅 후 장치값을 다시 확인하세요.'),
      ]),
      _card('RAM 변경 이력 / 원복', [
        const Text(
          '백업은 장치 RAM에 저장되며 재부팅하면 소실됩니다. 전원 후 유지나 EEPROM 저장을 의미하지 않습니다.',
        ),
        const SizedBox(height: 12),
        if (c.backups.isEmpty) const Text('이 연결에서 확인된 변경 이력이 없습니다.'),
        for (final backup in c.backups.reversed)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${_hex(backup.index)}  ${backup.before} → ${backup.after}',
                ),
                Text(
                  '백업 ${backup.id} · ${backup.verified ? '쓰기 결과 검증됨' : '변경 여부 미확정'}',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                TextButton(
                  onPressed: canEdit && (c.info?.supportsBackup ?? false)
                      ? () => _act(() => c.restoreBackup(backup))
                      : null,
                  child: const Text('확인 후 이전값으로 원복'),
                ),
              ],
            ),
          ),
      ]),
    ];
  }

  Widget _connectionDetailsCard() {
    final c = _controller;
    return _card('장치 정보 / 제어권', [
      _permissionPanel(),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton(
            onPressed: c.connected ? () => _act(c.refreshStatus) : null,
            child: const Text('상태 새로고침'),
          ),
          OutlinedButton(
            onPressed: c.connected && !c.busy && c.token != BigInt.zero
                ? () => _act(c.release)
                : null,
            child: const Text('제어권 반납'),
          ),
        ],
      ),
      if (c.info != null) ...[
        const SizedBox(height: 8),
        Text(
          '프로토콜 ${c.info!.major}.${c.info!.minor} · 최대 메시지 ${c.info!.maxMessage} bytes',
        ),
        const SizedBox(height: 8),
        Text(
          '파라미터 ${c.info!.supportsParameters ? "지원" : "미지원"} · RAM 원복 ${c.info!.supportsBackup ? "지원" : "미지원"} · 관성비 ${c.info!.supportsInertia ? "지원" : "미지원"}',
        ),
      ],
    ]);
  }

  Widget _permissionPanel() {
    final state = _permissionState;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('BLE 권한', style: const TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Text(
          _permissionError ??
              (_checkingPermissions
                  ? '권한 확인 중…'
                  : state?.message ?? 'BLE 권한 상태를 확인하세요.'),
        ),
        if (!_checkingPermissions && !(state?.granted ?? false)) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (state?.needsAppSettings ?? false)
                OutlinedButton.icon(
                  key: const ValueKey('ble-app-settings'),
                  onPressed: () => _openPermissionSettings(),
                  icon: const Icon(Icons.settings_outlined),
                  label: const Text('앱 설정 열기'),
                )
              else if (state?.needsLocationSettings ?? false)
                OutlinedButton.icon(
                  key: const ValueKey('ble-location-settings'),
                  onPressed: () => _openPermissionSettings(location: true),
                  icon: const Icon(Icons.location_on_outlined),
                  label: const Text('위치 기능 켜기'),
                )
              else
                FilledButton.tonalIcon(
                  key: const ValueKey('ble-request-permission'),
                  onPressed: () => _ensurePermissions(request: true),
                  icon: const Icon(Icons.bluetooth),
                  label: const Text('권한 허용'),
                ),
              TextButton(
                onPressed: () => _ensurePermissions(),
                child: const Text('권한 다시 확인'),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
