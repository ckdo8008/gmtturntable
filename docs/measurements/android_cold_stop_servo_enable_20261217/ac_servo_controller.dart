import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'ac_servo_direction.dart';
import 'ac_servo_button_speeds.dart';
import 'ac_servo_fault_recovery_store.dart';
import 'ac_servo_initialization_store.dart';
import 'ac_servo_preparation.dart';
import 'ac_servo_protocol.dart';
import 'ac_servo_sameboot.dart';
import 'ac_servo_sameboot_store.dart';
import 'ac_servo_speed_profiles.dart';
import 'ac_servo_telemetry.dart';
import 'ac_servo_tuning.dart';

/// The GATT boundary is injectable so protocol behavior can be tested offline.
abstract class ServoTransport {
  String get deviceName;
  String get deviceId;
  Stream<List<int>> get results;
  Stream<void> get disconnections;
  Future<void> open();
  Future<List<int>> readInfo();
  Future<List<int>> readStatus();
  Future<void> subscribeResults();
  Future<void> prepareStatusReads();
  Future<void> writeCommand(List<int> packet);
  Future<void> close();
}

/// Optional ATT value capacity. Legacy/offline transports keep 20-byte values.
abstract interface class ServoCommandPacketTransport {
  int get maxCommandPacketLength;
}

/// Optional capability: legacy transports can continue to provide STATUS only.
abstract interface class ServoTelemetryTransport {
  Stream<List<int>> get telemetry;
  int get telemetryMtu;
  bool get telemetryAvailable;
  Future<void> subscribeTelemetry(bool enabled);
}

class BluetoothServoTransport
    implements
        ServoTransport,
        ServoTelemetryTransport,
        ServoCommandPacketTransport {
  BluetoothServoTransport(this.device, {this.statusReadTimeoutSeconds = 15});

  static final serviceUuid = Guid('c0de1000-1d7a-4b2a-9d2f-000000000002');
  static Guid _uuid(int suffix) =>
      Guid('c0de${suffix.toRadixString(16)}-1d7a-4b2a-9d2f-000000000002');
  final BluetoothDevice device;
  final int statusReadTimeoutSeconds;
  BluetoothCharacteristic? _info, _command, _result, _status, _telemetry;
  StreamSubscription<BluetoothConnectionState>? _connection;
  StreamSubscription<void>? _servicesReset;
  final _disconnects = StreamController<void>.broadcast();
  bool _closed = false;
  Future<void>? _closeFuture;

  @override
  String get deviceName =>
      device.platformName.isEmpty ? 'AC Servo Controller' : device.platformName;
  @override
  String get deviceId => device.remoteId.str;
  @override
  int get maxCommandPacketLength {
    final available = device.mtuNow - 3;
    // ATT's value capacity excludes its 3-byte header. The complete logical
    // message is at most 220 bytes, plus the 12-byte fragment header.
    return available < 20
        ? 20
        : available > 232
        ? 232
        : available;
  }

  @override
  Stream<List<int>> get results => _result!.onValueReceived;
  @override
  Stream<void> get disconnections => _disconnects.stream;
  @override
  Stream<List<int>> get telemetry =>
      _telemetry?.onValueReceived ?? const Stream.empty();
  @override
  int get telemetryMtu => device.mtuNow;
  @override
  bool get telemetryAvailable => _telemetry?.properties.notify == true;

  @override
  Future<void> open() async {
    if (_closed) throw StateError('이미 해제된 BLE 연결입니다.');
    await device.connect(license: License.free, autoConnect: false);
    if (_closed) throw StateError('BLE 연결이 취소되었습니다.');
    _connection = device.connectionState.listen((state) {
      if (state == BluetoothConnectionState.disconnected &&
          !_disconnects.isClosed) {
        _disconnects.add(null);
      }
    });
    _servicesReset = device.onServicesReset.listen((_) {
      if (!_disconnects.isClosed) _disconnects.add(null);
    });
    final services = await device.discoverServices();
    if (_closed) throw StateError('BLE 연결이 취소되었습니다.');
    final service = services.where((s) => s.uuid == serviceUuid).firstOrNull;
    if (service == null) {
      throw StateError('AC서보 BLE 서비스를 찾을 수 없습니다. 제어기 종류를 확인하세요.');
    }
    for (final characteristic in service.characteristics) {
      if (characteristic.uuid == _uuid(0x1001)) _info = characteristic;
      if (characteristic.uuid == _uuid(0x1002)) _command = characteristic;
      if (characteristic.uuid == _uuid(0x1003)) _result = characteristic;
      if (characteristic.uuid == _uuid(0x1004)) _status = characteristic;
      if (characteristic.uuid == _uuid(0x1005)) _telemetry = characteristic;
    }
    if (_info?.properties.read != true ||
        _command?.properties.write != true ||
        _result?.properties.indicate != true ||
        _status?.properties.read != true) {
      throw StateError('AC서보 GATT 특성 또는 필수 읽기/쓰기/indication 속성이 없습니다.');
    }
  }

  @override
  Future<List<int>> readInfo() => _info!.read();
  @override
  Future<List<int>> readStatus() =>
      _status!.read(timeout: statusReadTimeoutSeconds);
  @override
  Future<void> subscribeResults() async {
    await _result!.setNotifyValue(true, forceIndications: Platform.isAndroid);
  }

  @override
  Future<void> prepareStatusReads() async {
    // FBP 2.1 read() and onValueReceived share the same native event stream.
    // A STATUS notification can therefore satisfy a pending read(), return a
    // 104-byte fragment instead of raw STATUS92, and release ATT serialization
    // before the actual read completes. Disable remote CCCD before any STATUS
    // read and use serialized reads exclusively; RESULT indications stay on.
    if (_status!.properties.notify || _status!.properties.indicate) {
      await _status!.setNotifyValue(false);
    }
  }

  @override
  Future<void> subscribeTelemetry(bool enabled) async {
    if (!telemetryAvailable) throw StateError('1005 계측 Notify가 없습니다.');
    if (enabled && telemetryMtu < 185) {
      throw StateError('고속 계측에는 협상 MTU 185 이상이 필요합니다.');
    }
    await _telemetry!.setNotifyValue(enabled);
  }

  @override
  Future<void> writeCommand(List<int> packet) =>
      _command!.write(packet, withoutResponse: false);

  @override
  Future<void> close() {
    _closed = true;
    return _closeFuture ??= _closeOnce();
  }

  Future<void> _closeOnce() async {
    await _connection?.cancel();
    await _servicesReset?.cancel();
    try {
      // queue:false also cancels a native connect that has not completed yet.
      await device.disconnect(queue: false);
    } finally {
      if (!_disconnects.isClosed) await _disconnects.close();
    }
  }
}

class ServoCommunicationException implements Exception {
  const ServoCommunicationException(this.stage, this.cause, {this.details});
  final String stage;
  final Object cause;
  final String? details;

  @override
  String toString() =>
      '$stage 실패${details == null ? "" : " ($details)"}: $cause';
}

class ServoCommandException implements Exception {
  const ServoCommandException(this.response);
  final ServoMessage response;
  int get code => response.status;
  @override
  String toString() =>
      '명령 0x${response.opcode.toRadixString(16)}: '
      '${servoErrorLabel(code)} ($code)';
}

/// A diagnostic snapshot of the exact ATT write that failed. The underlying
/// exception is still returned unchanged to callers; its text is copied here.
@immutable
class ServoCommandWriteFailure {
  const ServoCommandWriteFailure({
    required this.opcode,
    required this.requestId,
    required this.boot,
    required this.token,
    required this.receivedAt,
    required this.packetIndex,
    required this.packetCount,
    required this.packetLength,
    required this.maxPacketLength,
    required this.fragmentOffset,
    required this.fragmentTotal,
    required this.cause,
    this.finalResultAlreadyReceived = false,
  });

  final int opcode, requestId;
  final BigInt boot, token;
  final DateTime receivedAt;

  /// One-based index of the attempted ATT value, not an acknowledged count.
  final int packetIndex, packetCount, packetLength, maxPacketLength;
  final int fragmentOffset, fragmentTotal;
  final String cause;
  final bool finalResultAlreadyReceived;

  String get commandLabel => switch (opcode) {
    0x01 => 'CLAIM (0x01)',
    0x02 => 'RELEASE (0x02)',
    0x05 => 'QUERY_RESULT (0x05)',
    0x10 => 'INITIALIZE (0x10)',
    0x22 => 'START (0x22)',
    0x23 => 'STOP (0x23)',
    _ => '명령 0x${opcode.toRadixString(16).toUpperCase().padLeft(2, '0')}',
  };
  String get summary =>
      '$commandLabel · request $requestId · ATT $packetLength바이트 · '
      '조각 $packetIndex/$packetCount · offset $fragmentOffset/$fragmentTotal · $cause';
}

/// A structurally decoded ERROR that did not match a pending request. It is
/// evidence only and cannot complete, fail, or resolve a command.
@immutable
class ServoUnmatchedCommandError {
  const ServoUnmatchedCommandError({
    required this.opcode,
    required this.requestId,
    required this.boot,
    required this.token,
    required this.status,
    required this.payloadLength,
    required this.receivedAt,
    required this.rawHex,
  });

  final int opcode, requestId, status, payloadLength;
  final BigInt boot, token;
  final DateTime receivedAt;
  final String rawHex;
  String get summary =>
      '미매칭 ERROR · opcode 0x${opcode.toRadixString(16).toUpperCase().padLeft(2, '0')} · '
      'request $requestId · 장치 응답 ${servoErrorLabel(status)} ($status)';
}

class ServoBackup {
  ServoBackup({
    required this.id,
    required this.index,
    required this.before,
    required this.after,
    required this.boot,
    required this.deviceId,
    this.verified = false,
  });
  final BigInt id, boot;
  final int index, before, after;
  final String deviceId;
  bool verified;
}

class ServoUnresolvedRequest {
  const ServoUnresolvedRequest({
    required this.requestId,
    required this.opcode,
    required this.boot,
    required this.token,
  });
  final int requestId, opcode;
  final BigInt boot, token;
}

class ServoStartCancelled implements Exception {
  const ServoStartCancelled();
  @override
  String toString() => '정지 요청으로 아직 전송하지 않은 START를 취소했습니다.';
}

enum ServoFaultRecoveryState {
  idle,
  recovering,
  succeeded,
  failed,
  unresolved,
  alreadyAttempted,
  blocked,
}

class _FaultRecoveryInterrupted implements Exception {
  const _FaultRecoveryInterrupted(this.reason);
  final String reason;
  @override
  String toString() => reason;
}

class _PendingRequest {
  _PendingRequest(
    this.request, {
    this.motionGeneration,
    this.internalPreparation = false,
    this.internalSameBoot = false,
    this.internalFaultRecovery = false,
    this.internalProfileStop = false,
  });
  final ServoMessage request;
  final int? motionGeneration;
  final bool internalPreparation;
  final bool internalSameBoot;
  final bool internalFaultRecovery;
  final bool internalProfileStop;
  final completer = Completer<ServoMessage>();
  Timer? timer;
  ServoMessage? finalResponse;
}

typedef _ManualContext = ({
  int generation,
  int motionGeneration,
  BigInt boot,
  String device,
  bool stopPreparation,
});

/// A logical command waits independently of the serial ATT queue, allowing STOP
/// to cancel an accepted START without interleaving either command's fragments.
class AcServoController extends ChangeNotifier {
  AcServoController({
    Duration Function(int opcode)? timeoutFor,
    ServoFaultRecoveryStore? faultRecoveryStore,
    ServoSameBootRecoveryStore? sameBootRecoveryStore,
    ServoInitializationStore? initializationStore,
    this.automaticFaultRecovery = false,
    this.automaticStopInitialization = false,
    this.pollStatus = true,
  }) : _timeoutFor = timeoutFor ?? _defaultTimeout,
       _faultRecoveryStore =
           faultRecoveryStore ?? SharedPreferencesServoFaultRecoveryStore(),
       _sameBootRecoveryStore =
           sameBootRecoveryStore ??
           SharedPreferencesServoSameBootRecoveryStore(),
       _initializationStore =
           initializationStore ?? SharedPreferencesServoInitializationStore();

  final Duration Function(int) _timeoutFor;
  final ServoFaultRecoveryStore _faultRecoveryStore;
  final ServoSameBootRecoveryStore _sameBootRecoveryStore;
  final ServoInitializationStore _initializationStore;
  final bool automaticFaultRecovery;
  final bool automaticStopInitialization;
  final bool pollStatus;
  ServoPreparationResult? modeStatus, pdoStatus, preparationResult;
  ServoMessage? initializationResult;
  ServoPreparationResult? initializationRecoveryDetail;
  String? initializationDiagnosticError, preparationDiagnosticError;
  ServoCommandWriteFailure? _lastCommandWriteFailure;
  ServoCommandWriteFailure? _lastQueryWriteFailure;
  ServoUnmatchedCommandError? _lastUnmatchedCommandError;
  ServoCommandWriteFailure? get lastCommandWriteFailure =>
      _lastCommandWriteFailure;
  ServoCommandWriteFailure? get lastQueryWriteFailure => _lastQueryWriteFailure;
  ServoUnmatchedCommandError? get lastUnmatchedCommandError =>
      _lastUnmatchedCommandError;
  bool _preparedContextProtected = false,
      _preparedContextVerified = false,
      _verificationRequest = false;
  bool _stoppedReadyVerified = false;
  _ManualContext? _profileOperationContext;
  String? _appliedSpeedProfileSignature, _appliedSpeedProfileDevice;
  BigInt? _appliedSpeedProfileBoot, _appliedSpeedProfileSession;
  bool _appliedSpeedProfileAutomatic = false;
  String? _preparedSpeedProfileSignature, _preparedSpeedProfileDevice;
  BigInt? _preparedSpeedProfileBoot;
  bool _preparedSpeedProfileAutomatic = false;
  String? speedProfileNote;
  final _prepareAttemptedKeys = <String>{};
  bool get preparedContextProtected => connected && _preparedContextProtected;
  bool get preparedContextVerified =>
      preparedContextProtected && _preparedContextVerified;
  bool get canReadSettings => canConfigure;
  ServoFaultRecoveryState _faultRecoveryState = ServoFaultRecoveryState.idle;
  String? _faultRecoveryNote, _activeFaultRecoveryKey;
  ServoMessage? _faultRecoveryResult;
  int? _faultRecoveryScheduledGeneration;
  final _handledFaultRecoveryKeys = <String>{};
  final _reservedFaultRecoveryKeys = <String>{};
  final _succeededFaultRecoveryKeys = <String>{};
  ServoFaultRecoveryState get faultRecoveryState => _faultRecoveryState;
  bool get faultRecoveryInProgress =>
      _faultRecoveryState == ServoFaultRecoveryState.recovering;
  bool get faultRecoverySucceeded =>
      _faultRecoveryState == ServoFaultRecoveryState.succeeded;
  bool get faultRecoveryAttempted =>
      info != null &&
      _reservedFaultRecoveryKeys.contains(
        _faultRecoveryKey(deviceId, info!.boot),
      );
  String? get faultRecoveryNote => _faultRecoveryNote;
  ServoMessage? get faultRecoveryResult => _faultRecoveryResult;
  ServoPreparationResult? _preparationStatus;
  String? _preparationStatusError;
  DateTime? _preparationStatusReceivedAt;
  ServoPreparationResult? get preparationStatus => _preparationStatus;
  String? get preparationStatusError => _preparationStatusError;
  DateTime? get preparationStatusReceivedAt => _preparationStatusReceivedAt;
  bool _preparationBusy = false;
  bool get preparationBusy => _preparationBusy;
  int? _preparationReadGeneration;
  bool _preparationAllowsAutomaticRecovery = false;
  ServoSameBootResult? _sameBootStatus;
  String? _sameBootStatusError;
  DateTime? _sameBootStatusReceivedAt;
  bool _sameBootBusy = false, _sameBootReleaseVerified = false;
  int? _sameBootReadGeneration;
  bool _sameBootAllowsLegacyRecovery = false;
  final _sameBootUnknownKeys = <String>{};
  final _sameBootKnownObservations = <String, ServoSameBootResult>{};
  ServoSameBootResult? get sameBootStatus => _sameBootStatus;
  bool get sameBootBusy => _sameBootBusy;
  String? get sameBootStatusError => _sameBootStatusError;
  DateTime? get sameBootStatusReceivedAt => _sameBootStatusReceivedAt;
  ServoTransport? _transport;
  ServoInfo? info;
  ServoStatus? status;
  DateTime? statusReceivedAt;
  ServoMessage? lastResult;
  ServoMessage? _lastConfirmedStop;
  String deviceName = '', deviceId = '';

  /// Normal platter playback is CW viewed from above, using BLE negative sign.
  int get cwMotorSign => kAcServoCwMotorSign;
  bool connected = false, connecting = false, stopping = false;
  bool _normalBusy = false, _disposed = false;
  String phase = '연결 대기';
  String? error;
  bool _stopInitializationRecovered = false;
  String? _stopRecoveryNote;
  ServoCommandException? _stopRecoveryStopError;
  bool get stopInitializationRecovered => _stopInitializationRecovered;
  String? get stopRecoveryNote => _stopRecoveryNote;
  ServoCommandException? get stopRecoveryStopError => _stopRecoveryStopError;
  ServoTelemetrySample? lastTelemetry;
  DateTime? telemetryReceivedAt;
  ServoTelemetrySummary? telemetrySummary;
  BigInt? telemetrySession;
  bool telemetrySubscribed = false, telemetryArmed = false;
  bool telemetrySummaryPending = false;
  String telemetryNote = '상태 조회 기반 그래프';
  final _telemetrySamples = StreamController<ServoTelemetrySample>.broadcast(
    sync: true,
  );
  Stream<ServoTelemetrySample> get telemetrySamples => _telemetrySamples.stream;
  bool get highRateAvailable =>
      connected && telemetrySubscribed && info?.supportsTelemetry == true;
  bool get telemetryFresh =>
      connected &&
      lastTelemetry?.feedbackValid == true &&
      telemetryReceivedAt != null &&
      DateTime.now().difference(telemetryReceivedAt!).inMilliseconds <= 400;
  BigInt token = BigInt.zero;
  final parameters = <int, ServoParameterValue>{};
  final backups = <ServoBackup>[];
  ServoUnresolvedRequest? unresolvedRequest;
  bool get busy =>
      _normalBusy ||
      stopping ||
      _summaryBusy ||
      _preparationBusy ||
      _sameBootBusy ||
      faultRecoveryInProgress;
  bool get statusFresh =>
      connected &&
      statusReceivedAt != null &&
      DateTime.now().difference(statusReceivedAt!).inMilliseconds <= 2000;
  bool get feedbackFresh =>
      connected &&
      status?.feedbackValid == true &&
      statusReceivedAt != null &&
      DateTime.now().difference(statusReceivedAt!).inMicroseconds +
              status!.ageUs <=
          400000;
  bool get canConfigure =>
      connected &&
      !busy &&
      info?.supportsParameters == true &&
      !preparedContextProtected &&
      statusFresh &&
      (status?.state == 2 || status?.state == 4);
  int? get lastResultState =>
      lastResult?.payload.isNotEmpty == true ? lastResult!.payload[0] : null;
  int? get lastResultEvidence => (lastResult?.payload.length ?? 0) >= 12
      ? _data(lastResult!.payload).getUint16(2, Endian.little)
      : null;
  bool get stopConfirmed =>
      lastResult?.opcode == 0x23 &&
      lastResult?.kind == 2 &&
      lastResult?.status == 0 &&
      lastResult!.payload.length >= 12 &&
      (_data(lastResult!.payload).getUint16(2, Endian.little) & 7) == 7;
  int _generation = 0, _nextRequestId = 0, _motionGeneration = 0;
  Future<void> _gattTail = Future<void>.value();
  final _pending = <int, _PendingRequest>{};
  var _resultsAssembly = ServoReassembler();
  StreamSubscription<List<int>>? _resultsSub;
  StreamSubscription<void>? _disconnectSub;
  Timer? _poll;
  Future<ServoMessage>? _claimFuture;
  Future<ServoMessage>? _releaseFuture;
  bool _reconciling = false;
  String? _statusReadError;
  StreamSubscription<List<int>>? _telemetrySub;
  bool _summaryBusy = false;
  int? _lastTelemetryCycle;
  BigInt? _lastTelemetryBeginUs;
  BigInt? _lastTelemetrySampleUs;
  bool _startingWithTelemetry = false;
  final _startingTelemetry = <(ServoTelemetrySample, DateTime)>[];

  static Duration _defaultTimeout(int opcode) => Duration(
    seconds: switch (opcode) {
      0x01 || 0x02 || 0x03 || 0x04 || 0x05 || 0x51 || 0x56 => 5,
      0x57 => 35,
      0x55 => 90,
      0x22 || 0x10 || 0x11 || 0x50 || 0x54 => 60,
      0x23 ||
      0x24 ||
      0x25 ||
      0x40 ||
      0x41 ||
      0x43 ||
      0x44 ||
      0x52 ||
      0x53 => 30,
      _ => 20,
    },
  );
  static ByteData _data(List<int> bytes) =>
      ByteData.sublistView(Uint8List.fromList(bytes));
  static Uint8List _u32(int value) =>
      (ByteData(4)..setUint32(0, value, Endian.little)).buffer.asUint8List();
  static Uint8List _i32(int value) =>
      (ByteData(4)..setInt32(0, value, Endian.little)).buffer.asUint8List();
  static Uint8List _u64(BigInt value) => Uint8List.fromList(
    List<int>.generate(
      8,
      (i) => ((value >> (8 * i)) & BigInt.from(255)).toInt(),
    ),
  );
  static BigInt _readU64(ByteData data, int offset) =>
      BigInt.from(data.getUint32(offset, Endian.little)) |
      (BigInt.from(data.getUint32(offset + 4, Endian.little)) << 32);

  void _changed() {
    if (!_disposed) {
      _scheduleFaultRecovery();
      notifyListeners();
    }
  }

  static String _faultRecoveryKey(String device, BigInt boot) =>
      '${Uri.encodeComponent(device.trim().toLowerCase())}|$boot';

  void _clearFaultRecoveryDisplay({bool clearResult = true}) {
    _faultRecoveryState = ServoFaultRecoveryState.idle;
    _faultRecoveryNote = null;
    if (clearResult) _faultRecoveryResult = null;
    _activeFaultRecoveryKey = null;
    _faultRecoveryScheduledGeneration = null;
    _sameBootReleaseVerified = false;
  }

  bool get _supportsPreparation => info?.supportsPreparation == true;

  String? get _preparationAuthorityBlock {
    if (info?.supportsControl != true || !_supportsPreparation) {
      return '연결한 펌웨어가 P4 복구 상태 조회를 지원하지 않습니다.';
    }
    if (!statusFresh) return '최신 STATUS를 먼저 확인해야 합니다.';
    final snapshot = status!;
    if (!const [0, 2, 4, 10].contains(snapshot.state)) {
      return '운전 중에는 P4 복구 상태를 조회할 수 없습니다.';
    }
    if (snapshot.owner == 0 && snapshot.token == BigInt.zero) return null;
    if (snapshot.owner == 1 &&
        token != BigInt.zero &&
        snapshot.token == token) {
      return null;
    }
    return snapshot.owner == 2
        ? 'USB 제어권을 사용 중이므로 P4 복구 상태를 조회하지 않습니다.'
        : 'BLE 제어권을 확인할 수 없어 P4 복구 상태를 조회하지 않습니다.';
  }

  String? get _preparationRecoveryBlock {
    final preparation = _preparationStatus;
    if (_preparationReadGeneration != _generation || preparation == null) {
      return _preparationStatusError == null
          ? 'P4 미완료 세션·보호 상태를 먼저 확인해야 합니다.'
          : 'P4 복구 상태 조회 미완료: $_preparationStatusError';
    }
    if (_preparationStatusError != null) {
      return 'P4 복구 상태 조회 미완료: $_preparationStatusError';
    }
    if (preparation.quarantine ||
        preparation.frameFault ||
        preparation.bootJournalLocked ||
        preparation.siiFault) {
      return 'P4 보호 잠금이 유지되어 자동 복구하지 않습니다 '
          '(quarantine=${preparation.quarantine ? 1 : 0}, '
          'frame_fault=${preparation.frameFault ? 1 : 0}, '
          'boot_lock=${preparation.bootJournalLocked ? 1 : 0}, '
          'SII=${preparation.siiFault ? 1 : 0}).';
    }
    final transport = preparation.transport;
    if ((info!.features & 0x200) != 0) {
      if (transport?.valid != true) {
        return 'P4 전송 진단이 미확인되어 자동 복구하지 않습니다.';
      }
      if (transport!.soemPresent != true || transport.owner != 0) {
        return 'P4 SOEM 복구 전제조건이 충족되지 않아 자동 복구하지 않습니다 '
            '(SOEM=${transport.soemPresent == true ? 1 : 0}, '
            'SOEM owner=${transport.owner}).';
      }
      if (transport.seedReady != false ||
          transport.usedSlotCount != 0 ||
          transport.slotBitmap != 0 ||
          transport.frameFaultLatched != false ||
          transport.effectiveFrameFault != false) {
        return 'P4 전송 세션 정리가 필요하여 자동 복구하지 않습니다 '
            '(seed=${transport.seedReady == true ? 1 : 0}, '
            'slots=${transport.usedSlotCount}, '
            'bitmap=0x${transport.slotBitmap?.toRadixString(16)}).';
      }
    }
    if (preparation.journal == 2 || preparation.doneNoOp) {
      return 'P4 거래는 이미 DONE입니다. RECOVER를 반복하지 않고 최신 장치 상태를 확인해야 합니다.';
    }
    if (preparation.journal != 1) {
      return '복구 가능한 ACTIVE P4 거래가 확인되지 않아 자동 복구하지 않습니다.';
    }
    if (preparation.phase == 17 && info!.supportsPreparationDiagnostics) {
      return 'P4 phase17 복구 전제조건 확인이 필요하여 자동 복구하지 않습니다.';
    }
    if (preparation.phase != 28 &&
        !(preparation.phase == 17 && preparation.generation == 33489)) {
      return 'P4 phase ${preparation.phase} / generation ${preparation.generation}의 자동 복구 적격 조건이 확인되지 않았습니다.';
    }
    if (!_preparationAllowsAutomaticRecovery) {
      return 'P4 복구 상태를 조회했습니다. 이 조회에서는 복구 명령을 실행하지 않습니다.';
    }
    return null;
  }

  void _checkPreparationFence({
    required int generation,
    required int motionGeneration,
    required BigInt boot,
    required String device,
  }) {
    _checkFaultRecoveryFence(
      generation: generation,
      motionGeneration: motionGeneration,
      boot: boot,
      device: device,
    );
    final block = _preparationAuthorityBlock;
    if (block != null) throw _FaultRecoveryInterrupted(block);
  }

  Future<void> refreshPreparationStatus() async {
    _checkConnected();
    if (busy || _faultRecoveryWorkPending) {
      throw StateError('다른 요청의 결과를 먼저 확인하세요.');
    }
    final block = _preparationAuthorityBlock;
    if (block != null) throw StateError(block);
    await _runPreparationStatus(automatic: false);
  }

  Future<void> _runPreparationStatus({required bool automatic}) async {
    final generation = _generation;
    final motionGeneration = _motionGeneration;
    final boot = info!.boot;
    final device = deviceId;
    _preparationReadGeneration = generation;
    _preparationAllowsAutomaticRecovery = automatic;
    _preparationBusy = true;
    _preparationStatusError = null;
    _preparationStatus = null;
    _preparationStatusReceivedAt = null;
    _changed();
    void fence() => _checkPreparationFence(
      generation: generation,
      motionGeneration: motionGeneration,
      boot: boot,
      device: device,
    );
    try {
      await _readStatus();
      fence();
      if (status!.owner == 0) token = BigInt.zero;
      await _ensureClaim();
      fence();
      await _readStatus();
      fence();
      if (status!.owner != 1 ||
          status!.token != token ||
          token == BigInt.zero) {
        throw StateError('P4 복구 상태 조회를 위한 BLE 제어권을 확인하지 못했습니다.');
      }
      final response = await _send(0x51);
      final responseReceivedAt = DateTime.now();
      _checkFaultRecoveryFence(
        generation: generation,
        motionGeneration: motionGeneration,
        boot: boot,
        device: device,
      );
      // PREP_STATUS can legitimately take longer than STATUS's freshness
      // window. Re-read authority/state after the reply instead of rejecting
      // that reply merely because the pre-command snapshot has aged.
      await _readStatus();
      fence();
      _preparationStatus = ServoPreparationResult.parse(response, info: info!);
      _preparationStatusReceivedAt = responseReceivedAt;
    } catch (failure) {
      if (generation == _generation) {
        _preparationStatusError = failure.toString();
        if (failure is ServoCommandException &&
            failure.response.opcode == 0x51) {
          try {
            _preparationStatus = ServoPreparationResult.parse(
              failure.response,
              info: info!,
            );
            _preparationStatusReceivedAt = DateTime.now();
          } on FormatException {
            // Pre-execution rejections can contain only the common prefix.
          }
        }
      }
      if (!automatic) rethrow;
    } finally {
      if (generation == _generation) {
        _preparationBusy = false;
        if (status?.state == 10 && !stopping) {
          final block = _preparationRecoveryBlock;
          if (block != null) {
            _faultRecoveryState = ServoFaultRecoveryState.blocked;
            _faultRecoveryNote = block;
            _activeFaultRecoveryKey = _faultRecoveryKey(device, boot);
          }
        }
        _changed();
      }
    }
  }

  void _checkSameBootFence({
    required int generation,
    required int motionGeneration,
    required BigInt boot,
    required String device,
    bool requireAuthority = false,
  }) {
    final capabilityBlock = _sameBootCapabilityBlock;
    if (capabilityBlock != null) throw StateError(capabilityBlock);
    _checkFaultRecoveryFence(
      generation: generation,
      motionGeneration: motionGeneration,
      boot: boot,
      device: device,
    );
    final block = _preparationAuthorityBlock;
    if (block != null) throw _FaultRecoveryInterrupted(block);
    if (requireAuthority &&
        (status!.owner != 1 ||
            token == BigInt.zero ||
            status!.token != token)) {
      throw const _FaultRecoveryInterrupted('동일 boot 복구를 위한 BLE 제어권이 변경되었습니다.');
    }
  }

  Future<void> refreshSameBootStatus() async {
    _checkConnected();
    final capabilityBlock = _sameBootCapabilityBlock;
    if (capabilityBlock != null) throw StateError(capabilityBlock);
    if (busy || _faultRecoveryWorkPending) {
      throw StateError('다른 요청의 결과를 먼저 확인하세요.');
    }
    await _runSameBootRecovery(automatic: false);
  }

  String? get _sameBootCapabilityBlock {
    if (info?.supportsSameBootResynchronization != true) {
      return '연결한 펌웨어가 동일 boot 재동기화를 지원하지 않습니다.';
    }
    if (info!.maxMessage < 208) {
      return '동일 boot 응답에 필요한 최대 메시지 길이 208바이트를 지원하지 않습니다.';
    }
    return null;
  }

  String? _sameBootBindingBlock(ServoSameBootResult binding) {
    final preparation = preparationStatus;
    if (preparationStatusError != null || preparation == null) {
      return '동일 boot 복구 전 최신 P4 저널 상태 확인이 필요합니다.';
    }
    if (!binding.terminationValid || !binding.previousOwnerReleased) {
      return 'UNOBSERVED · 이 펌웨어가 같은 boot에서 확인한 운전 종료·owner 반환 근거가 없습니다.';
    }
    if (preparation.journal != 1 ||
        preparation.phase != 28 ||
        preparation.generation != binding.generation ||
        binding.failedSession == BigInt.zero ||
        status?.session != binding.failedSession ||
        _readU64(_data(preparation.message.payload), 4) !=
            binding.failedSession ||
        binding.epoch == 0 ||
        binding.epoch != binding.nicEpoch) {
      return '동일 boot 복구의 session / ACTIVE generation / transport epoch 결속이 일치하지 않습니다.';
    }
    if (preparation.bootJournalLocked || preparation.siiFault) {
      return 'P4 boot 저널 또는 SII 보호 상태 때문에 동일 boot 복구를 실행하지 않습니다.';
    }
    return null;
  }

  String? get _sameBootMotionBlock {
    final snapshot = status!;
    if (snapshot.controlword != 0 || snapshot.targetRaw != 0) {
      return '마지막으로 보고된 Controlword 또는 목표속도가 0이 아니어서 동일 boot 복구를 실행하지 않습니다.';
    }
    if (feedbackFresh &&
        snapshot.wkcSigned == 3 &&
        (snapshot.driveError != 0 || (snapshot.statusword & 0x0c) != 0)) {
      return '최신 피드백에 드라이브 알람 또는 Enabled 상태가 있어 동일 boot 복구를 실행하지 않습니다.';
    }
    return null;
  }

  String? _sameBootObservationBlock(ServoSameBootResult result) {
    final observations = result.observations;
    final al = observations[0];
    bool usable(ServoSameBootObservation value) =>
        value.valid &&
        value.error == 0 &&
        value.observedUs != null &&
        value.observedUs! > BigInt.zero;
    if (!usable(al) || !const [1, 2].contains(al.value)) {
      return '동일 boot 관찰에서 유효한 INIT / PRE-OP AL 상태를 확인하지 못했습니다.';
    }
    for (final index in [1, 2, 3, 4]) {
      final sample = observations[index];
      if (al.value == 2 && !usable(sample)) {
        return 'PRE-OP의 새 603F / 6041 / 6040 / 60FF 관찰이 불완전하여 복원하지 않습니다.';
      }
      if (sample.valid && !usable(sample)) {
        return '새 드라이브 관찰의 유효성 또는 시각을 확인하지 못해 복원하지 않습니다.';
      }
      if (!sample.valid) continue; // INIT has no mailbox/SDO observations.
      if ((index == 1 && sample.value != 0) ||
          (index == 2 && (sample.value! & 0x0c) != 0) ||
          ((index == 3 || index == 4) && sample.value != 0)) {
        return '새 드라이브 관찰에 알람 / Enabled / 비영 Controlword·목표속도가 있어 복원하지 않습니다.';
      }
    }
    // Standstill dwell and its existing limits are rechecked by the firmware.
    // Sequential SDO observations are not a simultaneous PDO sample.
    return null;
  }

  void _acceptSameBootResult(ServoMessage message, DateTime receivedAt) {
    _sameBootStatus = ServoSameBootResult.parse(message, info: info!);
    _sameBootStatusReceivedAt = receivedAt;
    _sameBootStatusError = null;
  }

  void _checkSameBootCompletionStatus({bool released = false}) {
    _checkFreshStatus();
    final snapshot = status!;
    final authorityMatches = released
        ? token == BigInt.zero &&
              snapshot.owner == 0 &&
              snapshot.token == BigInt.zero
        : token != BigInt.zero &&
              snapshot.owner == 1 &&
              snapshot.token == token;
    if (snapshot.state != 2 ||
        (snapshot.evidence & 7) != 7 ||
        !authorityMatches) {
      throw StateError(
        '동일 boot 복구 후 새 STATUS의 IDLE / OFF / INIT / DONE 및 제어권을 확인하지 못했습니다.',
      );
    }
    // INIT may stop PDO production while STATUS retains its previous image.
    // That raw image is diagnostic history, not a fresh contradictory alarm.
    if (feedbackFresh &&
        snapshot.wkcSigned == 3 &&
        (snapshot.driveError != 0 ||
            (snapshot.statusword & 0x0c) != 0 ||
            snapshot.controlword != 0 ||
            snapshot.targetRaw != 0)) {
      throw StateError('동일 boot 복구 후 최신 유효 피드백에 알람 / Enabled / 비영 지령이 있습니다.');
    }
  }

  Future<void> _runSameBootRecovery({required bool automatic}) async {
    final generation = _generation;
    final motionGeneration = _motionGeneration;
    final boot = info!.boot;
    final device = deviceId;
    final key = _faultRecoveryKey(device, boot);
    _sameBootReadGeneration = generation;
    _sameBootAllowsLegacyRecovery = false;
    _sameBootBusy = true;
    _sameBootStatusError = null;
    _sameBootReleaseVerified = false;
    _activeFaultRecoveryKey = key;
    void fence({bool authority = false}) => _checkSameBootFence(
      generation: generation,
      motionGeneration: motionGeneration,
      boot: boot,
      device: device,
      requireAuthority: authority,
    );
    void outcome(ServoFaultRecoveryState state, String note) =>
        _setFaultRecoveryOutcome(
          state,
          note,
          generation: generation,
          motionGeneration: motionGeneration,
        );
    Future<void> fresh() async {
      await _readStatus();
      fence(authority: true);
    }

    _changed();
    try {
      await _readStatus();
      fence();
      if (status!.owner == 0) token = BigInt.zero;
      await _ensureClaim();
      await fresh();
      if (automatic) {
        await _runPreparationStatus(automatic: true);
        fence(authority: true);
        if (preparationStatusError != null) {
          throw StateError('동일 boot 복구 전 P4 저널 조회 실패: $preparationStatusError');
        }
      }
      final response = await _send(0x56);
      final receivedAt = DateTime.now();
      _checkFaultRecoveryFence(
        generation: generation,
        motionGeneration: motionGeneration,
        boot: boot,
        device: device,
      );
      await fresh();
      _acceptSameBootResult(response, receivedAt);
      if (!automatic) {
        outcome(
          ServoFaultRecoveryState.blocked,
          '동일 boot 저장 상태를 조회했습니다. 이 조회에서는 인수·복원을 실행하지 않습니다.',
        );
        return;
      }
      var binding = _sameBootStatus!;
      final legacyCandidate =
          binding.stage == 0 &&
          !binding.terminationValid &&
          !binding.attempted &&
          binding.failedSession == BigInt.zero;
      if (legacyCandidate && _preparationRecoveryBlock == null) {
        _sameBootAllowsLegacyRecovery = true;
        return;
      }
      final bindingBlock = _sameBootBindingBlock(binding);
      if (bindingBlock != null) throw _FaultRecoveryInterrupted(bindingBlock);
      if (_sameBootUnknownKeys.contains(key)) {
        outcome(
          ServoFaultRecoveryState.unresolved,
          '이 boot의 동일 boot 실행 결과가 미확정입니다. 저장 상태·결과만 확인하고 단계를 다시 실행하지 않습니다.',
        );
        return;
      }
      final motionBlock = _sameBootMotionBlock;
      if (motionBlock != null) throw _FaultRecoveryInterrupted(motionBlock);
      _activeFaultRecoveryKey = key;
      _faultRecoveryState = ServoFaultRecoveryState.recovering;
      if (binding.stage == 0 && !binding.attempted) {
        _faultRecoveryNote = '동일 boot 종료·인수 및 새 장치 관찰 준비 중';
        _changed();
        final reserved = await _sameBootRecoveryStore.reserveStep(
          deviceId: device,
          boot: boot,
          action: 0,
        );
        await fresh();
        if (!reserved) {
          outcome(
            ServoFaultRecoveryState.alreadyAttempted,
            '이 장치·boot의 동일 boot 인수를 이미 예약·시도했습니다. 다시 실행하지 않습니다.',
          );
          return;
        }
        final block = _sameBootBindingBlock(binding) ?? _sameBootMotionBlock;
        if (block != null) throw _FaultRecoveryInterrupted(block);
        _faultRecoveryNote = '동일 boot 종료·인수 및 새 장치 관찰 중 · 완료 응답 대기';
        _changed();
        final observedMessage = await _send(0x57, binding.stepPayload(0));
        final observedAt = DateTime.now();
        _checkFaultRecoveryFence(
          generation: generation,
          motionGeneration: motionGeneration,
          boot: boot,
          device: device,
        );
        await fresh();
        _acceptSameBootResult(observedMessage, observedAt);
        final observed = _sameBootStatus!;
        if (observed.stage != 3 ||
            observed.reason != 0 ||
            observed.storedFailureReason != 0 ||
            !observed.attempted ||
            observed.failedSession != binding.failedSession ||
            observed.generation != binding.generation ||
            observed.epoch <= binding.epoch ||
            observed.epoch != observed.nicEpoch ||
            !observed.terminationValid ||
            !observed.previousOwnerReleased) {
          throw StateError(
            '동일 boot 인수 완료의 OBSERVED / 새 epoch / 원래 결속을 확인하지 못했습니다.',
          );
        }
        _sameBootKnownObservations[key] = observed;
        binding = observed;
      } else {
        final known = _sameBootKnownObservations[key];
        if (binding.stage != 3 ||
            !binding.attempted ||
            known == null ||
            binding.failedSession != known.failedSession ||
            binding.generation != known.generation ||
            binding.epoch != known.epoch) {
          throw const _FaultRecoveryInterrupted(
            '동일 boot 인수가 이미 사용되었거나 이 앱에서 성공한 관찰 결속을 확인하지 못했습니다. 저장 상태만 표시합니다.',
          );
        }
      }
      final observationBlock = _sameBootObservationBlock(binding);
      if (observationBlock != null) {
        throw _FaultRecoveryInterrupted(observationBlock);
      }
      final restoreReserved = await _sameBootRecoveryStore.reserveStep(
        deviceId: device,
        boot: boot,
        action: 1,
      );
      await fresh();
      if (!restoreReserved) {
        outcome(
          ServoFaultRecoveryState.alreadyAttempted,
          '이 장치·boot의 동일 boot 복원을 이미 예약·시도했습니다. 다시 실행하지 않습니다.',
        );
        return;
      }
      final restoreBlock =
          _sameBootBindingBlock(binding) ?? _sameBootMotionBlock;
      if (restoreBlock != null) throw _FaultRecoveryInterrupted(restoreBlock);
      _faultRecoveryNote = '동일 boot phase28 설정·상태 원복 및 종료 중 · 완료 응답 대기';
      _changed();
      final completedMessage = await _send(0x57, binding.stepPayload(1));
      final completedAt = DateTime.now();
      _checkFaultRecoveryFence(
        generation: generation,
        motionGeneration: motionGeneration,
        boot: boot,
        device: device,
      );
      await fresh();
      _acceptSameBootResult(completedMessage, completedAt);
      final completed = _sameBootStatus!;
      if (completed.stage != 5 ||
          completed.reason != 0 ||
          completed.storedFailureReason != 0 ||
          completed.proof != 7 ||
          completed.quarantine ||
          completed.frameFault ||
          completed.failedSession != binding.failedSession ||
          completed.generation != binding.generation ||
          completed.epoch != binding.epoch ||
          completed.nicEpoch != binding.epoch ||
          completedMessage.payload[0] != 2 ||
          completedMessage.payload[1] != 1 ||
          (_data(completedMessage.payload).getUint16(2, Endian.little) & 7) !=
              7) {
        throw StateError(
          '동일 boot 복원 완료의 DONE / proof7 / 보호 해제 / 결속 증거가 올바르지 않습니다.',
        );
      }
      _checkSameBootCompletionStatus();
      await _runPreparationStatus(automatic: false);
      fence(authority: true);
      final finalJournal = preparationStatus;
      if (preparationStatusError != null ||
          finalJournal == null ||
          finalJournal.journal != 2 ||
          finalJournal.generation <= binding.generation ||
          finalJournal.quarantine ||
          finalJournal.frameFault ||
          finalJournal.bootJournalLocked ||
          finalJournal.siiFault) {
        throw StateError('동일 boot 복원 후 새 0x51의 DONE / 저널 세대 증가를 확인하지 못했습니다.');
      }
      _checkSameBootCompletionStatus();
      _faultRecoveryNote = '동일 boot 복구 증거 확인 · BLE 제어권 반환 중';
      _changed();
      fence(authority: true);
      final releasing = _send(2);
      _releaseFuture = releasing;
      try {
        await releasing;
      } finally {
        if (identical(_releaseFuture, releasing)) _releaseFuture = null;
      }
      _checkFaultRecoveryFence(
        generation: generation,
        motionGeneration: motionGeneration,
        boot: boot,
        device: device,
      );
      await _readStatus();
      fence();
      _checkSameBootCompletionStatus(released: true);
      _sameBootReleaseVerified = true;
      _succeededFaultRecoveryKeys.add(key);
      _stopInitializationRecovered = false;
      _stopRecoveryNote = null;
      error = null;
      outcome(
        ServoFaultRecoveryState.succeeded,
        '동일 boot 자동 복구 완료 · OFF / INIT / DONE 및 저널 세대 증가·제어권 반환 확인 · 재생은 사용자 요청 대기',
      );
    } catch (failure) {
      if (generation == _generation) {
        _sameBootStatusError = failure.toString();
        if (failure is ServoCommandException &&
            const [0x56, 0x57].contains(failure.response.opcode)) {
          try {
            _acceptSameBootResult(failure.response, DateTime.now());
          } on FormatException {
            /* Common validation can reject with prefix12. */
          }
          _sameBootStatusError = failure.toString();
        }
        final unknown = unresolvedRequest?.opcode == 0x57;
        if (unknown) _sameBootUnknownKeys.add(key);
        outcome(
          unknown
              ? ServoFaultRecoveryState.unresolved
              : failure is _FaultRecoveryInterrupted
              ? ServoFaultRecoveryState.blocked
              : ServoFaultRecoveryState.failed,
          '동일 boot 자동 복구 미완료: $failure',
        );
      }
      if (!automatic) rethrow;
    } finally {
      if (generation == _generation) {
        _sameBootBusy = false;
        _changed();
      }
    }
  }

  String? get _faultRecoveryBlock {
    if (info?.supportsControl != true || info?.supportsRecovery != true) {
      return '연결한 펌웨어가 제한된 FAULT 자동 복구를 지원하지 않습니다.';
    }
    final snapshot = status!;
    if (_supportsPreparation) {
      final preparationBlock = _preparationRecoveryBlock;
      if (preparationBlock != null) return preparationBlock;
    }
    if (snapshot.driveError != 0 || (snapshot.statusword & 8) != 0) {
      if (!feedbackFresh || snapshot.wkcSigned != 3) {
        return '최신 피드백이 없어 현재 드라이브 알람 여부를 확인할 수 없습니다. P4의 미완료 세션·보호 상태 확인이 필요합니다.';
      }
      return '드라이브 알람이 보고되어 미완료 거래 복구를 자동 실행하지 않습니다.';
    }
    if (snapshot.owner == 0 && snapshot.token == BigInt.zero) return null;
    if (snapshot.owner == 1 &&
        token != BigInt.zero &&
        snapshot.token == token) {
      return null;
    }
    return snapshot.owner == 2
        ? 'USB 제어권을 사용 중이므로 자동 복구를 기다립니다.'
        : '현재 BLE 제어권을 확인할 수 없어 자동 복구를 기다립니다.';
  }

  bool get _faultRecoveryWorkPending =>
      _normalBusy ||
      stopping ||
      _summaryBusy ||
      _preparationBusy ||
      _sameBootBusy ||
      _pending.isNotEmpty ||
      unresolvedRequest != null ||
      _claimFuture != null ||
      _releaseFuture != null;

  void _scheduleFaultRecovery() {
    if (!automaticFaultRecovery ||
        !connected ||
        connecting ||
        info == null ||
        status?.state != 10 ||
        !statusFresh ||
        _preparationBusy ||
        _sameBootBusy ||
        faultRecoveryInProgress ||
        _faultRecoveryScheduledGeneration == _generation) {
      return;
    }
    final boot = info!.boot;
    final device = deviceId;
    final key = _faultRecoveryKey(device, boot);
    if (_faultRecoveryWorkPending) return;
    if (info!.supportsSameBootResynchronization) {
      if (_sameBootReadGeneration != _generation) {
        final block = _sameBootCapabilityBlock ?? _preparationAuthorityBlock;
        if (block != null) {
          _faultRecoveryState = ServoFaultRecoveryState.blocked;
          _faultRecoveryNote = block;
          _activeFaultRecoveryKey = key;
          return;
        }
        unawaited(_runSameBootRecovery(automatic: true));
        return;
      }
      if (!_sameBootAllowsLegacyRecovery) return;
    }
    if (_supportsPreparation && _preparationReadGeneration != _generation) {
      final block = _preparationAuthorityBlock;
      if (block != null) {
        _faultRecoveryState = ServoFaultRecoveryState.blocked;
        _faultRecoveryNote = block;
        _activeFaultRecoveryKey = key;
        return;
      }
      unawaited(_runPreparationStatus(automatic: true));
      return;
    }
    if (_activeFaultRecoveryKey == key &&
        _handledFaultRecoveryKeys.contains(key) &&
        _faultRecoveryState != ServoFaultRecoveryState.idle) {
      return;
    }
    final block = _faultRecoveryBlock;
    if (block != null) {
      _faultRecoveryState = ServoFaultRecoveryState.blocked;
      _faultRecoveryNote = block;
      _activeFaultRecoveryKey = key;
      return;
    }
    if (_handledFaultRecoveryKeys.contains(key)) {
      final recurring = _succeededFaultRecoveryKeys.contains(key);
      _faultRecoveryState = recurring
          ? ServoFaultRecoveryState.failed
          : ServoFaultRecoveryState.alreadyAttempted;
      _faultRecoveryNote = recurring
          ? '복구 이후 FAULT 재발 · 같은 부팅에서 추가 자동 복구는 실행하지 않습니다.'
          : '같은 장치·boot의 자동 복구 절차를 이미 처리했습니다. 진단 결과를 확인하세요.';
      _activeFaultRecoveryKey = key;
      return;
    }
    final generation = _generation;
    _faultRecoveryScheduledGeneration = generation;
    unawaited(
      Future<void>.microtask(() async {
        if (_disposed ||
            generation != _generation ||
            _faultRecoveryScheduledGeneration != generation) {
          return;
        }
        _faultRecoveryScheduledGeneration = null;
        if (!connected ||
            connecting ||
            info?.boot != boot ||
            deviceId != device ||
            !statusFresh ||
            status?.state != 10 ||
            _faultRecoveryWorkPending ||
            faultRecoveryInProgress ||
            _faultRecoveryBlock != null) {
          return;
        }
        if (!_handledFaultRecoveryKeys.add(key)) return;
        _activeFaultRecoveryKey = key;
        _faultRecoveryState = ServoFaultRecoveryState.recovering;
        _faultRecoveryNote = 'FAULT 자동 복구를 위한 장치 상태 확인 중';
        _faultRecoveryResult = null;
        _changed();
        await _runFaultRecovery(
          generation: generation,
          motionGeneration: _motionGeneration,
          boot: boot,
          device: device,
          key: key,
        );
      }),
    );
  }

  void _checkFaultRecoveryFence({
    required int generation,
    required int motionGeneration,
    required BigInt boot,
    required String device,
  }) {
    if (!connected ||
        generation != _generation ||
        info?.boot != boot ||
        deviceId != device) {
      throw const _FaultRecoveryInterrupted(
        '연결 또는 장치 boot가 변경되어 자동 복구를 중단했습니다.',
      );
    }
    if (motionGeneration != _motionGeneration || stopping) {
      throw const _FaultRecoveryInterrupted('사용자 정지 요청으로 자동 복구 절차를 중단했습니다.');
    }
    if (_normalBusy ||
        _summaryBusy ||
        _pending.isNotEmpty ||
        unresolvedRequest != null) {
      throw const _FaultRecoveryInterrupted(
        '다른 요청의 결과를 확인하기 위해 자동 복구를 중단했습니다.',
      );
    }
  }

  void _checkFaultRecoveryStatus({bool completed = false}) {
    _checkFreshStatus();
    if (completed) {
      final snapshot = status!;
      if (snapshot.state != 2 ||
          snapshot.owner != 1 ||
          snapshot.token != token ||
          (snapshot.evidence & 7) != 7 ||
          snapshot.driveError != 0 ||
          (snapshot.statusword & 8) != 0) {
        throw StateError(
          'RECOVER 후 새 STATUS에서 IDLE / OFF / INIT / DONE 및 BLE 제어권을 확인하지 못했습니다.',
        );
      }
    } else {
      if (status?.state != 10) {
        throw const _FaultRecoveryInterrupted(
          '장치가 FAULT 상태를 벗어나 자동 복구 명령을 보내지 않았습니다.',
        );
      }
      final block = _faultRecoveryBlock;
      if (block != null) throw _FaultRecoveryInterrupted(block);
    }
  }

  void _setFaultRecoveryOutcome(
    ServoFaultRecoveryState state,
    String note, {
    required int generation,
    required int motionGeneration,
  }) {
    if (generation != _generation || _disposed) return;
    _faultRecoveryState = state;
    _faultRecoveryNote = note;
    if (motionGeneration == _motionGeneration && !stopping) phase = note;
    _changed();
  }

  Future<void> _runFaultRecovery({
    required int generation,
    required int motionGeneration,
    required BigInt boot,
    required String device,
    required String key,
  }) async {
    void fence() => _checkFaultRecoveryFence(
      generation: generation,
      motionGeneration: motionGeneration,
      boot: boot,
      device: device,
    );
    try {
      fence();
      await _readStatus();
      fence();
      _checkFaultRecoveryStatus();
      final reserved = await _faultRecoveryStore.reserveAttempt(
        deviceId: device,
        boot: boot,
      );
      // An existing reservation also consumes this boot's workflow locally.
      _reservedFaultRecoveryKeys.add(key);
      fence();
      if (!reserved) {
        _setFaultRecoveryOutcome(
          ServoFaultRecoveryState.alreadyAttempted,
          '같은 장치·boot에서 자동 복구를 이미 시도했습니다. 다시 실행하지 않고 상태를 확인합니다.',
          generation: generation,
          motionGeneration: motionGeneration,
        );
        return;
      }
      // Storage can be asynchronous. Revalidate the exact device and owner
      // before obtaining authority, rather than trusting a pre-storage snapshot.
      await _readStatus();
      fence();
      _checkFaultRecoveryStatus();
      if (status!.owner == 0) token = BigInt.zero;
      await _ensureClaim();
      fence();
      await _readStatus();
      fence();
      _checkFaultRecoveryStatus();
      if (status!.owner != 1 ||
          token == BigInt.zero ||
          status!.token != token) {
        throw StateError('자동 복구를 위한 BLE 제어권을 확인하지 못했습니다.');
      }
      _faultRecoveryNote = '미완료 거래 자동 복구 중 · 완료 응답 대기';
      _changed();
      final response = await _send(0x50);
      fence();
      if (response.kind != 2 ||
          response.status != 0 ||
          response.payload.length < 12 ||
          response.payload[0] != 2 ||
          response.payload[1] != 1 ||
          (_data(response.payload).getUint16(2, Endian.little) & 7) != 7) {
        throw StateError(
          'RECOVER 완료 응답의 IDLE / OFF / INIT / DONE 증거가 올바르지 않습니다.',
        );
      }
      if (_supportsPreparation) {
        final preparation = ServoPreparationResult.parse(response, info: info!);
        if (!preparation.initClosed ||
            preparation.doneNoOp ||
            preparation.quarantine ||
            preparation.frameFault ||
            preparation.bootJournalLocked ||
            preparation.siiFault) {
          throw StateError('RECOVER 확장 응답에서 정상 세션 종료와 보호 해제를 확인하지 못했습니다.');
        }
      } else if (response.payload.length != 12) {
        throw const FormatException('기존 RECOVER 완료 응답 길이 오류');
      }
      await _readStatus();
      fence();
      _checkFaultRecoveryStatus(completed: true);
      _succeededFaultRecoveryKeys.add(key);
      _stopInitializationRecovered = false;
      _stopRecoveryNote = null;
      error = null;
      _setFaultRecoveryOutcome(
        ServoFaultRecoveryState.succeeded,
        'FAULT 자동 복구 완료 · IDLE / OFF / INIT / DONE 확인 · 재생은 사용자 요청 대기',
        generation: generation,
        motionGeneration: motionGeneration,
      );
    } catch (failure) {
      final state =
          failure is TimeoutException || unresolvedRequest?.opcode == 0x50
          ? ServoFaultRecoveryState.unresolved
          : failure is _FaultRecoveryInterrupted
          ? ServoFaultRecoveryState.blocked
          : ServoFaultRecoveryState.failed;
      _setFaultRecoveryOutcome(
        state,
        '${state == ServoFaultRecoveryState.unresolved ? "FAULT 자동 복구 결과 미확정" : "FAULT 자동 복구 미완료"}: $failure',
        generation: generation,
        motionGeneration: motionGeneration,
      );
    }
  }

  void _clearStopRecovery() {
    _stopInitializationRecovered = false;
    _stopRecoveryNote = null;
    _stopRecoveryStopError = null;
  }

  void _checkConnected() {
    if (!connected || info == null || _transport == null) {
      throw StateError('AC서보 제어기에 먼저 연결하세요.');
    }
  }

  Future<T> _gatt<T>(Future<T> Function() action) {
    final generation = _generation;
    final done = Completer<T>();
    _gattTail = _gattTail.then((_) async {
      try {
        if (generation != _generation) throw StateError('연결이 변경되었습니다.');
        final value = await action();
        if (generation != _generation) throw StateError('연결이 변경되었습니다.');
        done.complete(value);
      } catch (e, stack) {
        done.completeError(e, stack);
      }
    });
    return done.future;
  }

  Future<void> connect(BluetoothDevice device) =>
      connectTransport(BluetoothServoTransport(device));

  Future<void> connectTransport(ServoTransport transport) async {
    if (connected || connecting) throw StateError('기존 연결을 먼저 해제하세요.');
    connecting = true;
    phase = '연결 및 서비스 확인 중';
    error = null;
    _transport = transport;
    deviceName = transport.deviceName;
    deviceId = transport.deviceId;
    final generation = ++_generation;
    var stage = 'BLE 연결 / 서비스 탐색';
    _changed();
    try {
      await transport.open();
      if (generation != _generation) throw StateError('연결이 취소되었습니다.');
      _disconnectSub = transport.disconnections.listen((_) {
        if (generation != _generation) return;
        _invalidate('연결 끊김 · 운전 상태를 확인하려면 다시 연결하세요.');
        unawaited(transport.close().catchError((_) {}));
      });
      stage = 'INFO 읽기';
      phase = stage;
      _changed();
      final infoBytes = await _gatt(transport.readInfo);
      stage = 'INFO 해석';
      info = ServoInfo.parse(infoBytes);
      backups.removeWhere(
        (b) => b.boot != info!.boot || b.deviceId != deviceId,
      );
      // The firmware's one-second whole-command assembly deadline does not
      // apply to inbound results, which can span many acknowledged fragments.
      _resultsAssembly = ServoReassembler(
        maxMessageLength: info!.maxMessage,
        timeout: const Duration(seconds: 30),
        idleTimeout: const Duration(seconds: 2),
      );
      _resultsSub = transport.results.listen(
        (bytes) {
          if (generation == _generation) _receiveResult(bytes);
        },
        onError: (Object e) {
          error = '결과 수신 오류: $e';
          _changed();
        },
      );
      // Subscribe to final results before any operation that can issue commands.
      stage = 'RESULT indication 구독';
      phase = stage;
      _changed();
      await _gatt(transport.subscribeResults);
      stage = 'STATUS 읽기 준비';
      phase = stage;
      _changed();
      await _gatt(transport.prepareStatusReads);
      stage = 'STATUS 초기 조회';
      phase = stage;
      _changed();
      await _readStatus();
      if (generation != _generation) throw StateError('연결이 취소되었습니다.');
      connected = true;
      phase = status!.stateLabel;
      await _prepareTelemetry(generation);
      if (generation != _generation) throw StateError('연결이 취소되었습니다.');
      // STATUS uses serialized reads only. FBP cannot distinguish a read reply
      // from a notification on the same characteristic; mixing them races ATT.
      if (pollStatus) {
        _poll = Timer.periodic(const Duration(milliseconds: 250), (_) {
          if (connected && !_pollReading) {
            unawaited(refreshStatus().catchError((_) {}));
          }
        });
      }
    } catch (e) {
      final failure = ServoCommunicationException(stage, e);
      if (generation == _generation) {
        _invalidate('연결 실패');
        error = failure.toString();
      }
      await transport.close().catchError((_) {});
      throw failure;
    } finally {
      if (generation == _generation) connecting = false;
      _changed();
    }
  }

  void _invalidate(String reason) {
    ++_generation;
    ++_motionGeneration;
    connected = false;
    connecting = false;
    _normalBusy = false;
    stopping = false;
    _clearStopRecovery();
    _clearFaultRecoveryDisplay();
    _preparationBusy = false;
    _preparationReadGeneration = null;
    _preparationAllowsAutomaticRecovery = false;
    _preparationStatus = null;
    _preparationStatusError = null;
    _preparationStatusReceivedAt = null;
    _sameBootBusy = false;
    _sameBootReadGeneration = null;
    _sameBootAllowsLegacyRecovery = false;
    _sameBootStatus = null;
    _sameBootStatusError = null;
    _sameBootStatusReceivedAt = null;
    _preparedContextProtected = false;
    _preparedContextVerified = false;
    _stoppedReadyVerified = false;
    _profileOperationContext = null;
    _appliedSpeedProfileSignature = null;
    _appliedSpeedProfileDevice = null;
    _appliedSpeedProfileBoot = null;
    _appliedSpeedProfileSession = null;
    _appliedSpeedProfileAutomatic = false;
    _preparedSpeedProfileSignature = null;
    _preparedSpeedProfileDevice = null;
    _preparedSpeedProfileBoot = null;
    _preparedSpeedProfileAutomatic = false;
    speedProfileNote = null;
    modeStatus = null;
    pdoStatus = null;
    preparationResult = null;
    initializationResult = null;
    initializationRecoveryDetail = null;
    initializationDiagnosticError = null;
    preparationDiagnosticError = null;
    _lastCommandWriteFailure = null;
    _lastQueryWriteFailure = null;
    _lastUnmatchedCommandError = null;
    token = BigInt.zero;
    _claimFuture = null;
    _releaseFuture = null;
    unresolvedRequest = null;
    _writeIndices.clear();
    _writeExpectations.clear();
    lastResult = null;
    _lastConfirmedStop = null;
    parameters.clear();
    _nextRequestId = 0;
    _poll?.cancel();
    _poll = null;
    _pollReadingGeneration = null;
    _statusReadError = null;
    telemetrySubscribed = false;
    telemetryArmed = false;
    telemetrySummaryPending = false;
    telemetrySession = null;
    lastTelemetry = null;
    telemetryReceivedAt = null;
    telemetrySummary = null;
    telemetryNote = '상태 조회 기반 그래프';
    _lastTelemetryCycle = null;
    _lastTelemetryBeginUs = null;
    _lastTelemetrySampleUs = null;
    _startingWithTelemetry = false;
    _startingTelemetry.clear();
    _summaryBusy = false;
    for (final pending in _pending.values) {
      pending.timer?.cancel();
      if (!pending.completer.isCompleted) {
        pending.completer.completeError(StateError(reason));
      }
    }
    _pending.clear();
    _resultsAssembly.reset();
    unawaited(_resultsSub?.cancel());
    unawaited(_disconnectSub?.cancel());
    unawaited(_telemetrySub?.cancel());
    _resultsSub = null;
    _disconnectSub = null;
    _telemetrySub = null;
    _transport = null;
    _gattTail = Future<void>.value();
    phase = reason;
    _changed();
  }

  Future<void> disconnect() async {
    final transport = _transport;
    _invalidate('연결 해제 · AC서보의 독립 운전은 계속될 수 있습니다.');
    await transport?.close();
  }

  int? _pollReadingGeneration;
  bool get _pollReading => _pollReadingGeneration == _generation;
  Future<void> refreshStatus() async {
    _checkConnected();
    if (_pollReading) return;
    final generation = _generation;
    _pollReadingGeneration = generation;
    try {
      await _readStatus();
    } catch (e) {
      if (generation == _generation) {
        _statusReadError = '상태 조회 실패: $e';
        error = _statusReadError;
        _changed();
      }
      rethrow;
    } finally {
      if (_pollReadingGeneration == generation) _pollReadingGeneration = null;
    }
  }

  Future<void> _readStatus() async {
    final bytes = await _gatt(_transport!.readStatus);
    try {
      _acceptStatus(bytes);
    } catch (e) {
      final header = bytes
          .take(12)
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join(' ');
      throw ServoCommunicationException(
        'STATUS 해석',
        e,
        details: '수신 ${bytes.length} bytes / 기대 92 bytes · 헤더 $header',
      );
    }
  }

  void _reconcileHealthyFaultStatus(ServoStatus snapshot) {
    if (!connected ||
        connecting ||
        faultRecoveryInProgress ||
        faultRecoverySucceeded ||
        _faultRecoveryWorkPending ||
        _faultRecoveryState == ServoFaultRecoveryState.idle ||
        info?.boot != snapshot.boot ||
        _activeFaultRecoveryKey != _faultRecoveryKey(deviceId, snapshot.boot)) {
      return;
    }
    if (!const [2, 4].contains(snapshot.state) ||
        (snapshot.evidence & 7) != 7 ||
        snapshot.controlword != 0 ||
        snapshot.targetRaw != 0 ||
        snapshot.driveError != 0 ||
        (snapshot.statusword & 8) != 0) {
      return;
    }
    // A fresh externally restored IDLE/READY state clears obsolete warnings.
    // It does not turn a failed RECOVER into success or replenish its budget.
    _clearFaultRecoveryDisplay(clearResult: false);
    if (!_stopInitializationRecovered) _stopRecoveryNote = null;
  }

  void _acceptStatus(List<int> bytes) {
    if (info == null) return;
    final parsed = ServoStatus.parse(bytes, expectedBoot: info!.boot);
    status = parsed;
    statusReceivedAt = DateTime.now();
    _reconcileHealthyFaultStatus(parsed);
    final recoveredAuthorityMatches = _sameBootReleaseVerified
        ? parsed.owner == 0 &&
              parsed.token == BigInt.zero &&
              token == BigInt.zero
        : parsed.owner == 1 && parsed.token == token;
    final recoveredFeedbackContradiction = _sameBootReleaseVerified
        ? feedbackFresh &&
              parsed.wkcSigned == 3 &&
              (parsed.driveError != 0 ||
                  (parsed.statusword & 0x0c) != 0 ||
                  parsed.controlword != 0 ||
                  parsed.targetRaw != 0)
        : parsed.driveError != 0 || (parsed.statusword & 8) != 0;
    if (faultRecoverySucceeded &&
        (parsed.state != 2 ||
            (parsed.evidence & 7) != 7 ||
            !recoveredAuthorityMatches ||
            recoveredFeedbackContradiction)) {
      _faultRecoveryState = parsed.state == 10
          ? ServoFaultRecoveryState.failed
          : ServoFaultRecoveryState.blocked;
      _faultRecoveryNote = parsed.state == 10
          ? '복구 이후 FAULT 재발 · 같은 부팅에서 추가 자동 복구는 실행하지 않습니다.'
          : '복구 이후 장치 상태 또는 제어권이 변경되었습니다. 최신 상태를 확인하세요.';
    }
    if (_stopInitializationRecovered &&
        (parsed.state != 2 ||
            (parsed.evidence & 7) != 7 ||
            parsed.owner != 1 ||
            parsed.token != token ||
            parsed.driveError != 0 ||
            (parsed.statusword & 8) != 0)) {
      _stopInitializationRecovered = false;
      _stopRecoveryNote = '초기화 이후 장치 상태가 변경되었습니다. 최신 상태를 확인하세요.';
    }
    if (_startingWithTelemetry &&
        telemetrySession == null &&
        const [5, 6, 7, 8, 9].contains(parsed.state) &&
        parsed.session != BigInt.zero) {
      telemetrySession = parsed.session;
      _flushStartingTelemetry();
    }
    if (error == _statusReadError) error = null;
    _statusReadError = null;
    if (!busy && unresolvedRequest == null) phase = parsed.stateLabel;
    _changed();
  }

  Future<void> _prepareTelemetry(int generation) async {
    final transport = _transport;
    if (info?.supportsTelemetry != true) {
      telemetryNote = '고속 계측 미지원 · 상태 조회 기반 그래프';
      return;
    }
    if (transport is! ServoTelemetryTransport) {
      telemetryNote = '1005 계측 특성 없음 · 상태 조회 기반 그래프';
      return;
    }
    final telemetryTransport = transport as ServoTelemetryTransport;
    if (!telemetryTransport.telemetryAvailable) {
      telemetryNote = '1005 계측 특성 없음 · 상태 조회 기반 그래프';
      return;
    }
    if (telemetryTransport.telemetryMtu < 185) {
      telemetryNote =
          '협상 MTU ${telemetryTransport.telemetryMtu} · 고속 계측에는 185 이상 필요';
      return;
    }
    final subscription = telemetryTransport.telemetry.listen(
      (packet) {
        if (generation == _generation) _receiveTelemetry(packet);
      },
      onError: (Object error) {
        if (generation != _generation) return;
        telemetryNote = '고속 계측 수신 오류: $error';
        _changed();
      },
    );
    _telemetrySub = subscription;
    try {
      await _gatt(() => telemetryTransport.subscribeTelemetry(true));
      if (generation != _generation) return;
      telemetrySubscribed = true;
      telemetryNote =
          status?.state == 7 || status?.state == 6 || status?.state == 5
          ? '운전 중 계측이 준비되지 않았다면 다음 운전 시작부터 50Hz 계측됩니다.'
          : '다음 운전 시작 시 50Hz 고속 계측';
    } catch (error) {
      await subscription.cancel();
      if (identical(_telemetrySub, subscription)) _telemetrySub = null;
      if (generation == _generation) {
        telemetryNote = '고속 계측 구독 실패 · 상태 조회 사용: $error';
      }
    }
  }

  void _receiveTelemetry(List<int> packet) {
    try {
      final sample = ServoTelemetrySample.parse(
        packet,
        expectedBoot: info!.boot,
      );
      final receivedAt = DateTime.now();
      if (_startingWithTelemetry && telemetrySession == null) {
        // START can take longer than the first notifications. Keep them until
        // its result or STATUS confirms their session, rather than guessing.
        if (_startingTelemetry.length == 1000) _startingTelemetry.removeAt(0);
        _startingTelemetry.add((sample, receivedAt));
        return;
      }
      _acceptTelemetrySample(sample, receivedAt);
    } catch (error) {
      telemetryNote = '계측 프레임 오류: $error';
    }
  }

  void _flushStartingTelemetry() {
    final samples = List.of(_startingTelemetry);
    _startingTelemetry.clear();
    for (final (sample, receivedAt) in samples) {
      _acceptTelemetrySample(sample, receivedAt);
    }
  }

  void _acceptTelemetrySample(
    ServoTelemetrySample sample,
    DateTime receivedAt,
  ) {
    // A confirmed START result is authoritative while the STATUS poll still
    // reports the preceding session. Reconnects use the active STATUS session.
    final activeSession = const [5, 6, 7, 8, 9].contains(status?.state);
    final confirmedSession =
        telemetrySession == sample.session &&
        (telemetryArmed || telemetrySummaryPending || activeSession);
    final statusSession =
        telemetrySession == null &&
        activeSession &&
        status?.session == sample.session;
    if (!confirmedSession && !statusSession) return;
    if (telemetrySession != sample.session) {
      telemetrySession = sample.session;
      _lastTelemetryCycle = null;
      _lastTelemetryBeginUs = null;
      _lastTelemetrySampleUs = null;
    }
    // Preserve duplicate/reverse packets for graph loss diagnostics, but do
    // not let them refresh the current readout or its freshness timestamp.
    _telemetrySamples.add(sample);
    final sampleUs = sample.rxUs >= sample.beginUs
        ? sample.rxUs
        : sample.beginUs;
    if ((_lastTelemetryCycle != null && sample.cycle <= _lastTelemetryCycle!) ||
        (_lastTelemetryBeginUs != null &&
            sample.beginUs <= _lastTelemetryBeginUs!) ||
        (_lastTelemetrySampleUs != null &&
            sampleUs <= _lastTelemetrySampleUs!)) {
      return;
    }
    _lastTelemetryCycle = sample.cycle;
    _lastTelemetryBeginUs = sample.beginUs;
    _lastTelemetrySampleUs = sampleUs;
    lastTelemetry = sample;
    telemetryReceivedAt = receivedAt;
    if (!telemetrySummaryPending) telemetryArmed = true;
    telemetryNote = sample.feedbackValid
        ? (sample.driveError == 0
              ? '50Hz 고속 계측 수신 중'
              : '50Hz 계측 · 드라이브 오류 표본은 정상 통계에서 제외')
        : '계측 피드백 무효 · 그래프에 공백으로 표시';
    if (sample.terminalCycle) telemetryNote = '계측 cycle 한도 도달 · 다음 세션에서 다시 준비';
    // Rendering is throttled by the page; do not rebuild widgets per packet.
  }

  Future<void> _armTelemetry(int motionGeneration) async {
    if (motionGeneration != _motionGeneration) {
      throw const ServoStartCancelled();
    }
    if (!highRateAvailable) return;
    if (!const [0, 2, 4].contains(status?.state)) {
      telemetryNote = '열린 OP 세션에서는 기존 ARM을 사용할 수 없습니다. 상태 조회 그래프를 사용합니다.';
      return;
    }
    if (telemetrySummaryPending) {
      throw StateError('이전 계측 요약을 먼저 조회하세요. 새 ARM은 이전 요약을 초기화합니다.');
    }
    if (telemetryArmed && telemetrySession == null) return;
    try {
      await _send(0x60, [1]);
    } catch (error) {
      if (motionGeneration != _motionGeneration) {
        telemetryNote = '정지 요청으로 START 취소됨 · 계측 준비 응답: $error';
        throw const ServoStartCancelled();
      }
      rethrow;
    }
    telemetryArmed = true;
    telemetrySummary = null;
    telemetrySession = null;
    _startingTelemetry.clear();
    _lastTelemetryCycle = null;
    _lastTelemetryBeginUs = null;
    _lastTelemetrySampleUs = null;
    lastTelemetry = null;
    telemetryReceivedAt = null;
    telemetryNote = '50Hz 계측 준비됨 · START 결과 확인 중';
    if (motionGeneration != _motionGeneration) {
      telemetryNote = '계측 준비 확인 · 정지 요청으로 START 취소됨';
      throw const ServoStartCancelled();
    }
  }

  Future<void> refreshTelemetrySummary() async {
    _checkConnected();
    if (busy) throw StateError('다른 작업의 결과를 기다리는 중입니다.');
    await _collectTelemetrySummary();
  }

  Future<void> _collectTelemetrySummary({_ManualContext? context}) async {
    _checkConnected();
    if (context != null) {
      _manualFence(context);
      if (_profileOperationContext != context || !_normalBusy) {
        throw StateError('현재 속도별 튜닝 작업의 계측 종료 요청이 아닙니다.');
      }
    }
    if (_summaryBusy) throw StateError('계측 요약을 이미 조회 중입니다.');
    final session = telemetrySession;
    if (session == null || !telemetrySummaryPending) return;
    final generation = _generation;
    _summaryBusy = true;
    _changed();
    try {
      if (context != null) _manualFence(context);
      await _ensureClaim();
      if (context != null) _manualFence(context);
      for (var attempt = 0; attempt < 3; attempt++) {
        if (context != null) _manualFence(context);
        if (generation != _generation || telemetrySession != session) {
          throw StateError('계측 연결 또는 세션이 변경되었습니다.');
        }
        if (!const [0, 2, 4].contains(status?.state)) {
          throw StateError('계측 종료 상태를 먼저 확인하세요.');
        }
        try {
          final result = await _send(0x61, _u64(session));
          if (generation != _generation || telemetrySession != session) {
            throw StateError('계측 연결 또는 세션이 변경되었습니다.');
          }
          telemetrySummary = ServoTelemetrySummary.parse(result);
          telemetrySummaryPending = false;
          telemetryNote = '계측 종료 · 요약 수신 완료';
          if (context != null) _manualFence(context);
          return;
        } on ServoCommandException catch (error) {
          if (error.code != 6 || attempt == 2) rethrow;
          if (context != null) _manualFence(context);
          await Future<void>.delayed(const Duration(milliseconds: 100));
          if (context != null) _manualFence(context);
        }
      }
    } catch (error) {
      if (generation == _generation && telemetrySummaryPending) {
        telemetryNote = '정지 완료 · 계측 요약 미확인: $error';
      }
      rethrow;
    } finally {
      if (generation == _generation) {
        _summaryBusy = false;
        _changed();
      }
    }
  }

  void _rememberUnmatchedError(ServoMessage response) {
    if (info == null ||
        response.boot != info!.boot ||
        response.kind != 3 ||
        response.status == 0 ||
        response.payload.length < 12) {
      return;
    }
    _lastUnmatchedCommandError = ServoUnmatchedCommandError(
      opcode: response.opcode,
      requestId: response.requestId,
      boot: response.boot,
      token: response.token,
      status: response.status,
      payloadLength: response.payload.length,
      receivedAt: DateTime.now(),
      rawHex: response
          .encode()
          .map((v) => v.toRadixString(16).padLeft(2, '0'))
          .join(),
    );
    _changed();
  }

  void _receiveResult(List<int> bytes) {
    try {
      final raw = _resultsAssembly.add(bytes);
      if (raw == null) return;
      final response = ServoMessage.decode(raw);
      final pending = _pending[response.requestId];
      if (info == null) return;
      if (pending == null) {
        _rememberUnmatchedError(response);
        return;
      }
      final request = pending.request;
      if (response.boot != request.boot ||
          response.opcode != request.opcode ||
          !const [1, 2, 3].contains(response.kind)) {
        _rememberUnmatchedError(response);
        return;
      }
      final success = response.kind == 2 && response.status == 0;
      final tokenMatches =
          response.token == request.token ||
          (request.opcode == 1 && success && response.token != BigInt.zero) ||
          (request.opcode == 2 && success && response.token == BigInt.zero);
      if (!tokenMatches || response.payload.length < 12) {
        _rememberUnmatchedError(response);
        return;
      }
      if (response.kind == 1) {
        if (response.status != 0) return;
        if (pending.internalPreparation ||
            pending.internalSameBoot ||
            pending.internalProfileStop) {
          return;
        }
        if (request.opcode == 0x50 && pending.motionGeneration != null) {
          if (pending.motionGeneration == _motionGeneration && !stopping) {
            _faultRecoveryNote = '미완료 거래 자동 복구 접수 · 완료 응답 대기';
            _changed();
          }
          return;
        }
        if (request.opcode != 0x60 &&
            request.opcode != 0x61 &&
            (!stopping || request.opcode == 0x23)) {
          phase = request.opcode == 0x22
              ? '준비 중 · START 접수됨'
              : request.opcode == 0x23
              ? '정지 중 · 완료 확인 대기'
              : '요청 접수 · 완료 확인 대기';
          _changed();
        }
        return;
      }
      if (response.kind == 2 && response.status != 0) return;
      if (response.kind == 3 && response.status == 0) return;
      pending.finalResponse = response;
      if (request.opcode == 0x23 &&
          success &&
          (_data(response.payload).getUint16(2, Endian.little) & 7) == 7 &&
          (_lastConfirmedStop?.boot != response.boot ||
              _lastConfirmedStop!.requestId < response.requestId)) {
        _lastConfirmedStop = response;
      }
      _pending.remove(response.requestId);
      pending.timer?.cancel();
      // Internal telemetry setup/completion must not replace the confirmed
      // result of the user's STOP when a delayed ARM acknowledgement arrives.
      if (request.opcode == 0x10) initializationResult = response;
      final cancelledManualResult =
          pending.motionGeneration != null &&
          pending.motionGeneration != _motionGeneration &&
          const [
            0x10,
            0x21,
            0x22,
            0x23,
            0x31,
            0x40,
            0x41,
            0x43,
            0x44,
            0x50,
            0x52,
            0x53,
            0x54,
            0x55,
          ].contains(request.opcode);
      if (request.opcode == 0x50 && pending.internalFaultRecovery) {
        _faultRecoveryResult = response;
      } else if (cancelledManualResult) {
        // Keep the actual user's STOP result when a cancelled setup returns.
      } else if (pending.internalPreparation || pending.internalSameBoot) {
        // Read-only P4 diagnostics must not replace a user's STOP or other
        // command result, including a late internal CLAIM completion.
      } else if (request.opcode != 0x60 && request.opcode != 0x61) {
        lastResult = response;
      }
      if (success) {
        if (request.opcode == 1) token = response.token;
        if (request.opcode == 2) token = BigInt.zero;
        pending.completer.complete(response);
      } else {
        _preserveWriteBackup(response);
        _writeIndices.remove(response.requestId);
        _writeExpectations.remove(response.requestId);
        pending.completer.completeError(ServoCommandException(response));
      }
      _changed();
    } catch (e) {
      _resultsAssembly.reset();
      error = '결과 프레임 오류: $e';
      _changed();
    }
  }

  Future<ServoMessage> _send(int opcode, [List<int> payload = const []]) async {
    _checkConnected();
    if (const [
      0x10,
      0x30,
      0x40,
      0x41,
      0x43,
      0x44,
      0x52,
      0x53,
      0x54,
      0x55,
    ].contains(opcode)) {
      _stoppedReadyVerified = false;
    }
    if (_nextRequestId >= 0xffffffff) {
      throw StateError('요청 ID 범위를 소진했습니다. 다시 연결하세요.');
    }
    final request = ServoMessage(
      kind: 0,
      opcode: opcode,
      requestId: ++_nextRequestId,
      boot: info!.boot,
      token: opcode == 1 ? BigInt.zero : token,
      payload: payload,
    );
    final encoded = request.encode();
    if (encoded.length > info!.maxMessage) throw StateError('장치 최대 메시지 길이 초과');
    if (opcode == 0x41 && payload.length == 11) {
      _writeIndices[request.requestId] = _data(
        payload,
      ).getUint16(0, Endian.little);
      _writeExpectations[request.requestId] = (
        _data(payload).getUint32(3, Endian.little),
        _data(payload).getUint32(7, Endian.little),
      );
    }
    final profileMotionGeneration =
        _profileOperationContext != null &&
            (const [0x21, 0x40, 0x41, 0x43, 0x44, 0x61].contains(opcode) ||
                (opcode == 0x23 && !stopping))
        ? _profileOperationContext!.motionGeneration
        : null;
    final pending = _PendingRequest(
      request,
      motionGeneration:
          opcode == 0x22 ||
              opcode == 0x60 ||
              (opcode == 0x50 && faultRecoveryInProgress) ||
              (opcode == 0x51 && _preparationBusy) ||
              (_normalBusy &&
                  const [
                    0x10,
                    0x31,
                    0x50,
                    0x52,
                    0x53,
                    0x54,
                    0x55,
                  ].contains(opcode)) ||
              (_sameBootBusy && (opcode == 0x56 || opcode == 0x57))
          ? _motionGeneration
          : profileMotionGeneration,
      internalPreparation:
          (_preparationBusy && (opcode == 1 || opcode == 0x51)) ||
          (_verificationRequest &&
              const [1, 0x51, 0x52, 0x54].contains(opcode)),
      internalSameBoot:
          _sameBootBusy && const [1, 2, 0x56, 0x57].contains(opcode),
      internalFaultRecovery: opcode == 0x50 && faultRecoveryInProgress,
      internalProfileStop: opcode == 0x23 && profileMotionGeneration != null,
    );
    final generation = _generation;
    _pending[request.requestId] = pending;
    // Attach the waiter before writing: an immediate indication may arrive
    // before write-with-response completes.
    final result = pending.completer.future;
    unawaited(result.then<void>((_) {}, onError: (Object _, StackTrace _) {}));
    final configuredTimeout = _timeoutFor(opcode);
    final requestTimeout =
        opcode == 0x61 && configuredTimeout > const Duration(seconds: 2)
        ? const Duration(seconds: 2)
        : configuredTimeout;
    var attemptedPackets = 0;
    bool armCoveredByStop() =>
        opcode == 0x60 &&
        pending.motionGeneration != _motionGeneration &&
        _lastConfirmedStop?.boot == request.boot &&
        _lastConfirmedStop!.requestId > request.requestId;
    pending.timer = Timer(requestTimeout, () {
      if (generation != _generation ||
          !identical(_pending[request.requestId], pending)) {
        return;
      }
      _pending.remove(request.requestId);
      final cancelledUnsentMotion =
          const [0x22, 0x60].contains(opcode) &&
          pending.motionGeneration != _motionGeneration &&
          attemptedPackets == 0;
      final cancelledRecovery =
          const [
            0x10,
            0x21,
            0x22,
            0x23,
            0x31,
            0x40,
            0x41,
            0x43,
            0x44,
            0x50,
            0x51,
            0x52,
            0x53,
            0x54,
            0x55,
            0x56,
            0x57,
            0x60,
          ].contains(opcode) &&
          pending.motionGeneration != null &&
          pending.motionGeneration != _motionGeneration;
      if (opcode != 0x61 &&
          !cancelledUnsentMotion &&
          !armCoveredByStop() &&
          !((opcode == 0x51 || opcode == 0x56) && cancelledRecovery) &&
          ((!_reconciling && opcode != 5) || unresolvedRequest == null)) {
        unresolvedRequest = ServoUnresolvedRequest(
          requestId: request.requestId,
          opcode: opcode,
          boot: request.boot,
          token: request.token,
        );
      }
      if (opcode != 0x61 && !cancelledUnsentMotion && !cancelledRecovery) {
        phase = '결과 미확정 · 상태/결과 조회 필요';
      }
      pending.completer.completeError(
        TimeoutException('요청 ${request.requestId} 결과 미확정'),
      );
      _changed();
    });
    final transport = _transport!;
    final maxPacketLength = transport is ServoCommandPacketTransport
        ? (transport as ServoCommandPacketTransport).maxCommandPacketLength
        : 20;
    unawaited(
      _gatt(() async {
        final packets = ServoFragmenter.fragment(
          encoded,
          messageId: request.requestId,
          maxPacketLength: maxPacketLength,
        );
        for (var packetIndex = 0; packetIndex < packets.length; packetIndex++) {
          final packet = packets[packetIndex];
          if (generation != _generation) throw StateError('연결이 변경되었습니다.');
          if (const [0x22, 0x60].contains(opcode) &&
              !identical(_pending[request.requestId], pending)) {
            throw const _FaultRecoveryInterrupted('명령 대기가 끝나 추가 전송을 중단했습니다.');
          }
          if (const [
                0x10,
                0x21,
                0x22,
                0x23,
                0x31,
                0x40,
                0x41,
                0x43,
                0x44,
                0x50,
                0x51,
                0x52,
                0x53,
                0x54,
                0x55,
                0x56,
                0x57,
                0x60,
                0x61,
              ].contains(opcode) &&
              pending.motionGeneration != null &&
              pending.motionGeneration != _motionGeneration) {
            if (const [0x22, 0x60].contains(opcode) && attemptedPackets == 0) {
              throw const ServoStartCancelled();
            }
            throw const _FaultRecoveryInterrupted(
              '사용자 정지 요청으로 추가 명령 전송을 취소했습니다. 일부 전송된 요청은 결과 확인이 필요합니다.',
            );
          }
          // An ATT write may reach the peripheral before its Future resolves.
          ++attemptedPackets;
          try {
            await transport.writeCommand(packet);
          } catch (failure) {
            if (generation == _generation) {
              final fragment = _data(packet);
              final snapshot = ServoCommandWriteFailure(
                opcode: request.opcode,
                requestId: request.requestId,
                boot: request.boot,
                token: request.token,
                receivedAt: DateTime.now(),
                packetIndex: packetIndex + 1,
                packetCount: packets.length,
                packetLength: packet.length,
                maxPacketLength: maxPacketLength,
                fragmentOffset: fragment.getUint16(8, Endian.little),
                fragmentTotal: fragment.getUint16(10, Endian.little),
                cause: failure.toString(),
                finalResultAlreadyReceived: pending.finalResponse != null,
              );
              final original = unresolvedRequest;
              final primary = _lastCommandWriteFailure;
              if (request.opcode == 5 &&
                  primary != null &&
                  original != null &&
                  primary.opcode == original.opcode &&
                  primary.requestId == original.requestId &&
                  primary.boot == original.boot &&
                  primary.token == original.token) {
                // A failed lookup cannot replace the original command's ATT
                // evidence. Keep its own packet/exception context separately.
                _lastQueryWriteFailure = snapshot;
              } else {
                _lastCommandWriteFailure = snapshot;
                _lastQueryWriteFailure = null;
              }
              _changed();
            }
            rethrow;
          }
        }
      }).catchError((Object e, StackTrace stack) {
        if (generation == _generation &&
            identical(_pending[request.requestId], pending)) {
          _pending.remove(request.requestId);
          pending.timer?.cancel();
          final unsentRecovery =
              const [
                0x10,
                0x21,
                0x22,
                0x23,
                0x31,
                0x40,
                0x41,
                0x43,
                0x44,
                0x50,
                0x51,
                0x52,
                0x53,
                0x54,
                0x55,
                0x56,
                0x57,
                0x60,
                0x61,
              ].contains(opcode) &&
              pending.motionGeneration != null &&
              pending.motionGeneration != _motionGeneration &&
              attemptedPackets == 0;
          if (opcode != 0x61 &&
              !unsentRecovery &&
              !armCoveredByStop() &&
              ((!_reconciling && opcode != 5) || unresolvedRequest == null)) {
            unresolvedRequest = ServoUnresolvedRequest(
              requestId: request.requestId,
              opcode: opcode,
              boot: request.boot,
              token: request.token,
            );
          }
          pending.completer.completeError(e, stack);
        }
      }),
    );
    return result;
  }

  Future<T> _operate<T>(
    String label,
    Future<T> Function() action, {
    bool priority = false,
    bool allowUnresolved = false,
  }) async {
    _checkConnected();
    if ((!priority && busy) || (priority && stopping)) {
      throw StateError('다른 작업의 결과를 기다리는 중입니다.');
    }
    if (!allowUnresolved && unresolvedRequest != null) {
      throw StateError('이전 요청 결과가 미확정입니다. 상태와 결과를 먼저 조회하세요.');
    }
    final generation = _generation;
    if (priority) {
      stopping = true;
    } else {
      _normalBusy = true;
    }
    phase = label;
    error = null;
    _changed();
    try {
      return await action();
    } catch (e) {
      if (generation == _generation &&
          e is! ServoStartCancelled &&
          e is! _FaultRecoveryInterrupted &&
          !(stopping && e is ServoCommandException && e.code == 22)) {
        error = e.toString();
        phase = unresolvedRequest != null ? '결과 미확정 · 상태/결과 조회 필요' : '명령 실패';
      }
      rethrow;
    } finally {
      if (generation == _generation) {
        if (priority) {
          stopping = false;
        } else {
          _normalBusy = false;
        }
        _changed();
      }
    }
  }

  Future<void> _ensureClaim() async {
    // An accepted RELEASE still carries the old token until its final result.
    // STOP must wait for that transition before deciding whether to CLAIM.
    final releasing = _releaseFuture;
    if (releasing != null) await releasing;
    if (token != BigInt.zero) return;
    final existing = _claimFuture;
    if (existing != null) {
      await existing;
      return;
    }
    final claim = _send(1);
    _claimFuture = claim;
    try {
      await claim;
    } finally {
      if (identical(_claimFuture, claim)) _claimFuture = null;
    }
  }

  Future<void> claim() => _operate('제어권 요청 중', () async {
    await _ensureClaim();
    phase = 'BLE 제어권 확보';
  });

  Future<void> release() => _operate('제어권 반납 중', () async {
    if (token == BigInt.zero) return;
    final release = _send(2);
    _releaseFuture = release;
    try {
      await release;
    } finally {
      if (identical(_releaseFuture, release)) _releaseFuture = null;
    }
    phase = '제어권 반납 완료 · 모터 운전은 유지될 수 있습니다.';
  });

  Future<void> initialize() => _operate('초기화 중', () async {
    _checkControl();
    if (info?.supportsConditionalInitialization == true) {
      await _initializeExplicit(_manualContext());
      return;
    }
    await _ensureClaim();
    await _initializeVerified(
      generation: _generation,
      boot: info!.boot,
      authority: token,
    );
    phase = '초기화 완료 · 설정 조회 가능';
  });

  _ManualContext _manualContext({bool stopPreparation = false}) => (
    generation: _generation,
    motionGeneration: _motionGeneration,
    boot: info!.boot,
    device: deviceId,
    stopPreparation: stopPreparation,
  );

  void _manualFence(_ManualContext context, {bool allowStopping = false}) {
    if (!connected ||
        context.generation != _generation ||
        context.boot != info?.boot ||
        context.device != deviceId ||
        context.motionGeneration != _motionGeneration ||
        (stopping && !allowStopping && !context.stopPreparation)) {
      throw const _FaultRecoveryInterrupted(
        '연결·boot 또는 정지 요청이 변경되어 아직 전송하지 않은 준비 단계를 취소했습니다.',
      );
    }
  }

  Future<ServoMessage> _sendVerification(
    int opcode, [
    List<int> payload = const [],
  ]) async {
    final previous = _verificationRequest;
    _verificationRequest = true;
    try {
      return await _send(opcode, payload);
    } finally {
      _verificationRequest = previous;
    }
  }

  Future<void> _manualAuthority(
    _ManualContext context, {
    bool allowStopping = false,
  }) async {
    _manualFence(context, allowStopping: allowStopping);
    await _readStatus();
    _manualFence(context, allowStopping: allowStopping);
    _checkFreshStatus();
    if (!const [0, 2, 4, 10].contains(status!.state)) {
      throw StateError('진행 중인 운전·준비가 끝난 뒤 명시적 초기화·복구·준비를 요청하세요.');
    }
    if (status!.owner == 0 && status!.token == BigInt.zero) {
      token = BigInt.zero;
    } else if (status!.owner != 1 ||
        token == BigInt.zero ||
        status!.token != token) {
      throw StateError('USB 또는 다른 BLE 제어권을 사용 중이어서 요청하지 않았습니다.');
    }
    final previous = _verificationRequest;
    _verificationRequest = true;
    try {
      await _ensureClaim();
    } finally {
      _verificationRequest = previous;
    }
    _manualFence(context, allowStopping: allowStopping);
    await _readStatus();
    _manualFence(context, allowStopping: allowStopping);
    if (!statusFresh ||
        status!.owner != 1 ||
        token == BigInt.zero ||
        status!.token != token) {
      throw StateError('새 STATUS의 BLE 제어권을 확인하지 못했습니다.');
    }
  }

  void _checkManualProtection(
    ServoPreparationResult snapshot, {
    bool allowUnpreparedSeed = false,
    bool requireDone = true,
  }) {
    if (snapshot.quarantine ||
        snapshot.bootJournalLocked ||
        snapshot.siiFault) {
      throw StateError('P4 보호 잠금이 유지되어 요청을 중단했습니다.');
    }
    if (requireDone && snapshot.journal != 2) {
      throw StateError('새 PREP_STATUS에서 DONE을 확인해야 합니다.');
    }
    if (info!.supportsPreparationDiagnostics) {
      final transport = snapshot.transport;
      if (transport?.valid != true ||
          transport!.owner != 0 ||
          transport.usedSlotCount != 0 ||
          transport.slotBitmap != 0 ||
          transport.frameFaultLatched != false) {
        throw StateError('P4 내부 소유권·슬롯·raw frame fault의 안전한 상태를 확인하지 못했습니다.');
      }
      if (!allowUnpreparedSeed &&
          (transport.soemPresent != true ||
              transport.seedReady != true ||
              transport.effectiveFrameFault != false ||
              snapshot.frameFault)) {
        throw StateError('P4 정상 종료 후 SOEM·effective frame fault를 확인하지 못했습니다.');
      }
      // Before explicit INITIALIZE/RECOVER, an unprepared seed is observed,
      // not cleared or treated as proof of a raw frame fault. Firmware checks
      // its exact phase-specific entry conditions. Completion is stricter.
      if (allowUnpreparedSeed &&
          snapshot.frameFault &&
          transport.effectiveFrameFault == false) {
        throw StateError('P4 frame fault 진단이 서로 일치하지 않습니다.');
      }
    } else if (snapshot.frameFault) {
      throw StateError('P4 frame fault가 보고되어 요청하지 않았습니다.');
    }
  }

  Future<ServoPreparationResult> _manualPreparation(
    _ManualContext context, {
    bool allowStopping = false,
  }) async {
    if (info?.supportsPreparation != true) {
      throw StateError('복구·준비 API를 지원하지 않습니다.');
    }
    await _manualAuthority(context, allowStopping: allowStopping);
    final response = await _sendVerification(0x51);
    final receivedAt = DateTime.now();
    _manualFence(context, allowStopping: allowStopping);
    final result = ServoPreparationResult.parse(response, info: info!);
    _preparationStatus = result;
    _preparationStatusReceivedAt = receivedAt;
    _preparationStatusError = null;
    await _manualAuthority(context, allowStopping: allowStopping);
    return result;
  }

  void _checkManualCompletion(int expectedState, {int evidence = 7}) {
    _checkFreshStatus();
    if ((expectedState == -1
            ? !const [2, 4].contains(status!.state)
            : status!.state != expectedState) ||
        (status!.evidence & evidence) != evidence) {
      throw StateError('새 STATUS의 상태 및 OFF / INIT / DONE 종료 증거가 일치하지 않습니다.');
    }
    if (feedbackFresh &&
        status!.wkcSigned == 3 &&
        (status!.driveError != 0 ||
            (status!.statusword & 0x0c) != 0 ||
            status!.controlword != 0 ||
            status!.targetRaw != 0)) {
      throw StateError('최신 유효 피드백에 알람·Enabled 또는 비영 지령이 있습니다.');
    }
  }

  void _checkNoPreparedContext() {
    if (preparedContextProtected) {
      throw StateError('비구동 준비가 완료되었습니다. START 전에 추가 SDO 조회·설정을 실행하지 않습니다.');
    }
  }

  Future<void> _initializeExplicit(
    _ManualContext context, {
    bool allowActiveRecovery = true,
  }) async {
    _checkNoPreparedContext();
    await _manualAuthority(context);
    if (!const [0, 2, 10].contains(status!.state)) {
      throw StateError('명시적 INITIALIZE는 UNINIT / IDLE / FAULT에서만 요청합니다.');
    }
    final before = await _manualPreparation(context);
    if (!allowActiveRecovery && before.journal != 2) {
      throw StateError(
        'ACTIVE 또는 미완료 거래는 재생 요청으로 복구하지 않습니다. 별도 명시적 복구·초기화가 필요합니다.',
      );
    }
    _checkManualProtection(
      before,
      allowUnpreparedSeed: true,
      requireDone: false,
    );
    if (before.journal != 2 &&
        !(before.journal == 1 && const [17, 28].contains(before.phase))) {
      throw StateError('초기화 가능한 DONE 또는 지원 ACTIVE 거래를 확인하지 못했습니다.');
    }
    final reserved = await _initializationStore.reserveAttempt(
      deviceId: context.device,
      boot: context.boot,
    );
    _manualFence(context);
    if (!reserved) {
      throw StateError('이 장치·boot의 초기화가 실패했거나 미확정입니다. 새 요청으로 반복하지 않습니다.');
    }
    await _manualAuthority(context);
    try {
      initializationRecoveryDetail = null;
      initializationDiagnosticError = null;
      final result = await _send(0x10);
      _manualFence(context);
      if (result.payload.length != 12 ||
          result.payload[0] != 2 ||
          (_data(result.payload).getUint16(2, Endian.little) & 7) != 7) {
        throw const FormatException('INITIALIZE 최종 IDLE / evidence7 응답 오류');
      }
      await _manualAuthority(context);
      _checkManualCompletion(2);
      final after = await _manualPreparation(context);
      _checkManualProtection(after);
      _checkManualCompletion(2);
      await _initializationStore.completeAttempt(
        deviceId: context.device,
        boot: context.boot,
      );
      _manualFence(context);
      _clearStopRecovery();
      _clearFaultRecoveryDisplay(clearResult: false);
      modeStatus = null;
      pdoStatus = null;
      preparationResult = null;
      phase = '명시적 초기화 완료 · IDLE / 새 DONE 확인 · 모드/PDO는 별도 확인';
    } on ServoCommandException catch (failure) {
      if (failure.response.opcode == 0x10 &&
          failure.response.payload.length == 36) {
        try {
          initializationRecoveryDetail = ServoPreparationResult.parse(
            failure.response,
            info: info!,
          );
        } on FormatException catch (diagnosticError) {
          initializationDiagnosticError = diagnosticError.toString();
        }
      }
      rethrow;
    }
  }

  Future<void> recover() => _operate('명시적 복구 중', () async {
    _checkControl();
    _checkNoPreparedContext();
    final context = _manualContext();
    final before = await _manualPreparation(context);
    if (before.journal == 2) {
      phase = '저널 DONE 확인 · RECOVER는 실행하지 않았습니다.';
      return;
    }
    _checkManualProtection(
      before,
      allowUnpreparedSeed: true,
      requireDone: false,
    );
    if (before.journal != 1 || !const [17, 28].contains(before.phase)) {
      throw StateError('지원되는 ACTIVE phase17 / phase28 거래가 아닙니다.');
    }
    final reserved = await _faultRecoveryStore.reserveAttempt(
      deviceId: context.device,
      boot: context.boot,
    );
    _reservedFaultRecoveryKeys.add(
      _faultRecoveryKey(context.device, context.boot),
    );
    _manualFence(context);
    if (!reserved) {
      throw StateError('이 장치·boot에서 RECOVER를 이미 시도했습니다. 반복하지 않습니다.');
    }
    await _manualAuthority(context);
    final response = await _send(0x50);
    _manualFence(context);
    _faultRecoveryResult = response;
    final result = ServoPreparationResult.parse(response, info: info!);
    if (!result.initClosed ||
        !result.ownerReleased ||
        result.doneNoOp ||
        result.journal != 2 ||
        result.quarantine ||
        result.frameFault ||
        result.bootJournalLocked ||
        result.siiFault) {
      throw StateError('RECOVER의 실제 INIT 종료·owner 반환·DONE 증거가 올바르지 않습니다.');
    }
    await _manualAuthority(context);
    _checkManualCompletion(2);
    final after = await _manualPreparation(context);
    _checkManualProtection(after);
    _checkManualCompletion(2);
    _clearStopRecovery();
    _clearFaultRecoveryDisplay(clearResult: false);
    modeStatus = null;
    pdoStatus = null;
    preparationResult = null;
    phase = '명시적 복구 완료 · IDLE / 새 DONE 확인 · 초기화·운전 준비와 구분';
  });

  Future<void> _manualReady(_ManualContext context) async {
    _checkNoPreparedContext();
    final snapshot = await _manualPreparation(context);
    _checkManualProtection(snapshot);
    if (!const [2, 4].contains(status!.state)) {
      throw StateError('모드·PDO 조회 및 준비는 IDLE / READY에서 요청하세요.');
    }
  }

  Future<ServoPreparationResult> _preparationCommand(
    _ManualContext context,
    int opcode,
    List<int> payload, {
    bool verification = false,
    int completedState = -1,
  }) async {
    _manualFence(context);
    preparationDiagnosticError = null;
    ServoMessage response;
    try {
      response = verification
          ? await _sendVerification(opcode, payload)
          : await _send(opcode, payload);
    } on ServoCommandException catch (failure) {
      if (failure.response.payload.length == 36) {
        try {
          final details = ServoPreparationResult.parse(
            failure.response,
            info: info!,
          );
          if (opcode == 0x52 || opcode == 0x53) modeStatus = details;
          if (opcode == 0x54) pdoStatus = details;
          if (opcode == 0x55) preparationResult = details;
        } on FormatException catch (diagnosticError) {
          preparationDiagnosticError = diagnosticError.toString();
        }
      }
      rethrow;
    }
    _manualFence(context);
    final result = ServoPreparationResult.parse(response, info: info!);
    if (opcode == 0x52 || opcode == 0x53) modeStatus = result;
    if (opcode == 0x54) pdoStatus = result;
    if (opcode == 0x55) preparationResult = result;
    if (!result.initClosed ||
        result.journal != 2 ||
        result.quarantine ||
        result.frameFault ||
        result.bootJournalLocked ||
        result.siiFault) {
      throw StateError('명령의 INIT 정상 종료·DONE·보호 상태를 확인하지 못했습니다.');
    }
    await _manualAuthority(context);
    _checkManualCompletion(completedState);
    final after = await _manualPreparation(context);
    _checkManualProtection(after);
    _checkManualCompletion(completedState);
    return result;
  }

  Future<ServoPreparationResult> _readOperatingMode(
    _ManualContext context, {
    bool verification = false,
  }) async {
    final result = await _preparationCommand(
      context,
      0x52,
      const [],
      verification: verification,
    );
    if (result.modeCode != 0 ||
        result.modeWriteAttempted ||
        result.modeBefore == null ||
        result.modeAfter == null ||
        result.modeDisplay == null ||
        result.modeBefore != result.modeAfter ||
        result.modeAfter != result.modeDisplay) {
      throw StateError('MODE_READ의 유효하고 일치하는 6060 / 6061 값을 확인하지 못했습니다.');
    }
    return result;
  }

  Future<ServoPreparationResult> readOperatingMode() => _operate(
    '운전 모드 조회 중',
    () async {
      final context = _manualContext();
      await _manualReady(context);
      final result = await _readOperatingMode(context);
      phase =
          '운전 모드 조회 완료 · 6060=${result.modeAfter} / 6061=${result.modeDisplay}';
      return result;
    },
  );

  Future<ServoPreparationResult> setVelocityOperatingMode(
    int expectedCurrent,
  ) => _operate('PV3 운전 모드 명시 설정 중', () async {
    if (!const [3, 8].contains(expectedCurrent)) {
      throw ArgumentError('MODE_PV의 기대 현재값은 실제 조회한 3 또는 8이어야 합니다.');
    }
    final context = _manualContext();
    await _manualReady(context);
    return _setVelocityOperatingMode(context, expectedCurrent);
  });

  Future<ServoPreparationResult> _setVelocityOperatingMode(
    _ManualContext context,
    int expectedCurrent, {
    ServoPreparationResult? before,
  }) async {
    if (!const [3, 8].contains(expectedCurrent)) {
      throw ArgumentError('MODE_PV의 기대 현재값은 실제 조회한 3 또는 8이어야 합니다.');
    }
    before ??= await _readOperatingMode(context, verification: true);
    if (before.modeAfter != expectedCurrent ||
        before.modeDisplay != expectedCurrent) {
      throw StateError('새 MODE_READ가 기대 현재값과 다릅니다. MODE_PV를 보내지 않았습니다.');
    }
    if (expectedCurrent == 3) {
      phase = '이미 PV3 / 표시3 · 모드 쓰기 생략';
      return before;
    }
    final changed = await _preparationCommand(context, 0x53, [
      expectedCurrent & 255,
    ]);
    if (changed.modeCode != 0 ||
        changed.modeBefore != expectedCurrent ||
        changed.modeAfter != 3 ||
        changed.modeDisplay != 3 ||
        !changed.modeWriteAttempted) {
      throw StateError('MODE_PV의 기대 현재값·쓰기 시도·PV3 적용 결과가 일치하지 않습니다.');
    }
    final verified = await _readOperatingMode(context, verification: true);
    if (verified.modeAfter != 3 || verified.modeDisplay != 3) {
      throw StateError('독립 MODE_READ에서 PV3 / 표시3을 확인하지 못했습니다.');
    }
    phase = 'PV3 명시 설정 및 독립 재조회 완료';
    return verified;
  }

  Future<ServoPreparationResult> _inspectPdoMapping(
    _ManualContext context, {
    bool verification = false,
  }) async {
    final result = await _preparationCommand(context, 0x54, const [
      0,
    ], verification: verification);
    if (result.mappingWriteAttempts != 0 ||
        !const [0, 1, 2].contains(result.mappingCode) ||
        (result.mappingCode == 0 && !result.targetMappingMatched) ||
        (result.mappingCode == 1 && !result.legacyMappingConfirmed)) {
      throw StateError(
        'PDO 조회의 code / matched / legacy / 쓰기 0회 증거가 올바르지 않습니다.',
      );
    }
    return result;
  }

  Future<ServoPreparationResult> inspectPdoMapping() =>
      _operate('PDO 매핑 조회 중', () async {
        final context = _manualContext();
        await _manualReady(context);
        final result = await _inspectPdoMapping(context);
        phase = result.mappingCode == 0
            ? '목표 PDO 일치 · 매핑 쓰기 없음'
            : 'PDO 조회 완료 · code ${result.mappingCode} · 자동 적용 없음';
        return result;
      });

  Future<ServoPreparationResult> applyLegacyPdoMapping() =>
      _operate('확인된 LEGACY PDO 명시 전환 중', () async {
        final context = _manualContext();
        await _manualReady(context);
        return _applyLegacyPdoMapping(context);
      });

  Future<ServoPreparationResult> _applyLegacyPdoMapping(
    _ManualContext context, {
    ServoPreparationResult? before,
  }) async {
    before ??= await _inspectPdoMapping(context, verification: true);
    if (before.mappingCode == 0 && before.targetMappingMatched) {
      phase = '이미 목표 PDO 일치 · 전환 생략';
      return before;
    }
    if (before.mappingCode != 1 || !before.legacyMappingConfirmed) {
      throw StateError('확인된 LEGACY 원본이 아니어서 매핑을 적용하지 않았습니다.');
    }
    final changed = await _preparationCommand(context, 0x54, const [1]);
    if (changed.mappingCode != 6 ||
        !changed.targetMappingMatched ||
        changed.mappingWriteAttempts != 20) {
      throw StateError(
        'PDO 전환의 CONVERTED / matched / 20회 쓰기·검증 결과가 올바르지 않습니다.',
      );
    }
    final verified = await _inspectPdoMapping(context, verification: true);
    if (verified.mappingCode != 0 || !verified.targetMappingMatched) {
      throw StateError('독립 PDO 조회에서 목표 일치를 확인하지 못했습니다.');
    }
    phase = 'LEGACY PDO 전환 및 독립 목표 일치·추가 쓰기0 확인';
    return verified;
  }

  Future<ServoPreparationResult> prepareForOperation() =>
      _operate('비구동 운전 준비 중', () => _prepareForOperation(_manualContext()));

  Future<ServoPreparationResult> _prepareForOperation(
    _ManualContext context,
  ) async {
    if (preparedContextProtected &&
        _preparedContextVerified &&
        preparationResult?.message.kind == 2 &&
        preparationResult?.message.status == 0) {
      return preparationResult!;
    }
    await _manualReady(context);
    if (modeStatus?.message.boot != context.boot ||
        modeStatus?.modeAfter != 3 ||
        modeStatus?.modeDisplay != 3 ||
        modeStatus?.modeCode != 0 ||
        pdoStatus?.message.boot != context.boot ||
        pdoStatus?.mappingCode != 0 ||
        pdoStatus?.targetMappingMatched != true) {
      throw StateError('먼저 모드3 / 표시3 및 목표 PDO를 독립 조회로 확인하세요.');
    }
    final key = _faultRecoveryKey(context.device, context.boot);
    if (!_prepareAttemptedKeys.add(key)) {
      throw StateError('이 boot에서 PREPARE_OFF를 이미 요청했습니다. 새 ID로 반복하지 않습니다.');
    }
    _preparedContextProtected = true;
    _preparedContextVerified = false;
    final result = await _preparationCommand(
      context,
      0x55,
      const [],
      completedState: 4,
    );
    if (!result.communicationPrepared ||
        !result.targetMappingMatched ||
        result.mappingCode != 0 ||
        result.modeAfter != 3 ||
        result.modeDisplay != 3 ||
        result.message.payload[0] != 4 ||
        (_data(result.message.payload).getUint16(2, Endian.little) & 7) != 7) {
      throw StateError('PREPARE_OFF의 통신 준비·목표 PDO·모드3·READY 증거가 올바르지 않습니다.');
    }
    _preparedContextProtected = true;
    _preparedContextVerified = true;
    phase = '비구동 READY 준비 확인 · 추가 SDO 없이 별도 START 대기';
    return result;
  }

  void _checkInitializationContext({
    required int generation,
    required BigInt boot,
    required BigInt authority,
    bool completed = false,
  }) {
    if (!connected ||
        generation != _generation ||
        info?.boot != boot ||
        token == BigInt.zero ||
        token != authority) {
      throw StateError('연결·boot 또는 제어권이 변경되어 초기화를 진행할 수 없습니다.');
    }
    _checkFreshStatus();
    final snapshot = status!;
    if (snapshot.boot != boot ||
        snapshot.owner != 1 ||
        snapshot.token != authority) {
      throw StateError('최신 STATUS의 장치 또는 BLE 제어권이 일치하지 않습니다.');
    }
    if (snapshot.state == 10) {
      throw StateError('장치가 FAULT 상태입니다. 일반 초기화로 해제할 수 없어 진단 정보 확인이 필요합니다.');
    }
    if (snapshot.driveError != 0 || (snapshot.statusword & 8) != 0) {
      throw StateError('드라이브 오류 상태에서는 자동 초기화하지 않습니다.');
    }
    if (completed) {
      if (snapshot.state != 2 || (snapshot.evidence & 7) != 7) {
        throw StateError(
          '초기화 후 새 STATUS에서 IDLE 및 OFF / INIT / DONE을 확인하지 못했습니다.',
        );
      }
    } else if (!const [0, 2].contains(snapshot.state)) {
      throw StateError(
        'INITIALIZE는 UNINIT / IDLE에서만 가능합니다. 현재 ${snapshot.stateLabel} 상태입니다.',
      );
    }
  }

  Future<ServoMessage> _initializeVerified({
    required int generation,
    required BigInt boot,
    required BigInt authority,
    bool readBefore = true,
  }) async {
    if (readBefore) await _readStatus();
    _checkInitializationContext(
      generation: generation,
      boot: boot,
      authority: authority,
    );
    final response = await _send(0x10);
    if (response.kind != 2 ||
        response.status != 0 ||
        response.payload.length != 12 ||
        response.payload[0] != 2 ||
        response.payload[1] != 1 ||
        (_data(response.payload).getUint16(2, Endian.little) & 7) != 7) {
      throw StateError(
        'INITIALIZE 완료 응답의 IDLE 및 OFF / INIT / DONE 증거가 올바르지 않습니다.',
      );
    }
    await _readStatus();
    _checkInitializationContext(
      generation: generation,
      boot: boot,
      authority: authority,
      completed: true,
    );
    return response;
  }

  String? get _stopInitializationBlock {
    if (_normalBusy ||
        _pending.isNotEmpty ||
        _summaryBusy ||
        _preparationBusy ||
        _sameBootBusy ||
        faultRecoveryInProgress) {
      return '진행 중인 다른 요청의 결과를 먼저 확인하세요.';
    }
    if (unresolvedRequest != null) return '이전 요청의 결과가 미확정입니다.';
    return null;
  }

  Future<bool> _recoverStopNotReady(
    ServoCommandException original, {
    required int generation,
    required BigInt boot,
    required BigInt authority,
  }) async {
    _stopRecoveryStopError = original;
    final block = _stopInitializationBlock;
    if (block != null) {
      _stopRecoveryNote = '정지 준비 미충족 · 초기화 미실행: $block';
      return false;
    }
    try {
      await _readStatus();
      final afterReadBlock = _stopInitializationBlock;
      if (afterReadBlock != null) throw StateError(afterReadBlock);
      _checkInitializationContext(
        generation: generation,
        boot: boot,
        authority: authority,
      );
      // One INITIALIZE only in this explicit STOP invocation. This path never
      // retries STOP or issues commands that enable or start the motor.
      _stopRecoveryNote = '정지 준비 미충족 · 초기화 완료 대기';
      phase = _stopRecoveryNote!;
      _changed();
      await _initializeVerified(
        generation: generation,
        boot: boot,
        authority: authority,
        readBefore: false,
      );
      _stopInitializationRecovered = true;
      _stopRecoveryNote = telemetrySummaryPending
          ? '초기화 완료 · 이전 계측 요약 확인 필요'
          : '정지 요청의 준비 미충족을 확인해 초기화 완료 · 다음 재생 가능';
      phase = _stopRecoveryNote!;
      error = null;
      return true;
    } catch (failure) {
      if (generation == _generation) {
        _stopInitializationRecovered = false;
        _stopRecoveryNote = '정지 준비 미충족 · 초기화 확인 실패: $failure';
      }
      return false;
    }
  }

  Future<void> _refreshAfterCompletion() async {
    final completedPhase = phase;
    final generation = _generation;
    final motionGeneration = _motionGeneration;
    try {
      await _readStatus();
    } catch (e) {
      if (generation != _generation || motionGeneration != _motionGeneration) {
        return;
      }
      phase = completedPhase;
      error = '명령 최종 결과 확인됨 · 최신 상태 조회 실패: $e';
      _changed();
    }
  }

  void _checkControl() {
    if (info?.supportsControl != true) throw StateError('운전 제어 미지원 장치입니다.');
  }

  void _checkStartState() {
    _checkFreshStatus();
    if (preparedContextProtected && !_preparedContextVerified) {
      throw StateError('PREPARE_OFF 결과가 검증되지 않아 START를 실행하지 않습니다.');
    }
    if (!const [0, 2, 4, 5].contains(status?.state)) {
      throw StateError('현재 상태에서는 새 START를 실행할 수 없습니다.');
    }
  }

  void _checkFreshStatus() {
    if (!statusFresh) {
      throw StateError('최신 STATUS를 먼저 조회하세요. 마지막 수신 이후 2초가 지났습니다.');
    }
  }

  void _checkRpm(double rpm, {bool start = false}) {
    if (!rpm.isFinite ||
        (start && rpm == 0) ||
        rpm.abs() * 1000000 > 0x7fffffff) {
      throw ArgumentError('유효한 출력축 RPM을 입력하세요.');
    }
    final snapshot = status;
    if (snapshot == null) throw StateError('감속비를 확인할 상태 정보가 없습니다.');
    final motorMrpm = (rpm.abs() * snapshot.ratioN / snapshot.ratioD * 1000)
        .round();
    if (motorMrpm > info!.motorLimitMrpm || (start && motorMrpm == 0)) {
      throw ArgumentError(
        '감속비 적용 후 모터 속도 한도 ${info!.motorLimitMrpm / 1000} RPM을 확인하세요.',
      );
    }
  }

  /// Product + means platter CW viewed from above; the raw APIs below retain
  /// their original BLE/motor sign for diagnostics and existing clients.
  Future<void> playProductPreset(
    int preset, {
    ServoSpeedProfile? profile,
    ServoSpeedProfilesStore? profilesStore,
    ServoButtonSpeedsStore? buttonSpeedsStore,
  }) async {
    if (preset != 0 && preset != 1) throw ArgumentError('프리셋 오류');
    // Keep the virtual product boundaries used by legacy clients when there is
    // no profile source. Production passes its store and uses one fenced job.
    if (profile == null && profilesStore == null && buttonSpeedsStore == null) {
      if (const [6, 7].contains(status?.state)) {
        await setProductSpeed(preset == 0 ? 100 / 3 : 45);
      } else {
        await startProductPreset(preset);
      }
      return;
    }
    _checkConnected();
    final context = _manualContext();
    await _operate('속도별 튜닝 확인 중', () async {
      _profileOperationContext = context;
      try {
        _checkControl();
        _manualFence(context);
        _checkFreshStatus();
        if (!const [0, 2, 4, 6, 7].contains(status!.state)) {
          throw StateError('현재 상태에서는 새 재생 요청을 실행할 수 없습니다.');
        }
        final presetKey = ServoSpeedPreset.values[preset];
        final customMicroRpm = buttonSpeedsStore == null
            ? null
            : (await buttonSpeedsStore.load(context.device))[presetKey];
        _manualFence(context);
        _checkFreshStatus();
        final exactSignedMicroRpm = customMicroRpm == null
            ? null
            : customMicroRpm * cwMotorSign;
        final motorRpm = customMicroRpm == null
            ? (preset == 0 ? 100 / 3 : 45.0) * cwMotorSign
            : exactSignedMicroRpm! / 1000000;
        if (customMicroRpm == null) {
          _checkRpm(motorRpm, start: true);
        } else {
          _checkButtonTargetMicroRpm(customMicroRpm);
        }
        final requested =
            profile ??
            (profilesStore == null
                ? null
                : (await profilesStore.load(context.device))[presetKey]);
        _manualFence(context);
        _checkFreshStatus();
        if (customMicroRpm == null) {
          _checkRpm(motorRpm, start: true);
        } else {
          _checkButtonTargetMicroRpm(customMicroRpm);
        }
        if (requested != null && requested.preset.wirePreset != preset) {
          throw ArgumentError('요청 속도와 저장된 튜닝 프로필이 다릅니다.');
        }
        final running = const [6, 7].contains(status!.state);
        if (running &&
            (requested == null || _canReuseSpeedProfile(context, requested))) {
          await _setSpeedForProduct(
            context,
            motorRpm,
            exactMicroRpm: exactSignedMicroRpm,
          );
          return;
        }
        if (running) await _stopForSpeedProfile(context);
        if (!running && telemetrySummaryPending) {
          await _collectTelemetrySummary(context: context);
        }
        _manualFence(context);
        bool? automatic;
        final reusablePreparedProfile =
            requested != null &&
            preparedContextVerified &&
            _preparedSpeedProfileDevice == context.device &&
            _preparedSpeedProfileBoot == context.boot &&
            (_preparedSpeedProfileAutomatic ||
                _preparedSpeedProfileSignature ==
                    _speedProfileSignature(requested));
        if (reusablePreparedProfile) automatic = _preparedSpeedProfileAutomatic;
        await _startPreparedProductBody(
          context,
          exactSignedMicroRpm == null
              ? [preset, cwMotorSign & 255]
              : _i32(exactSignedMicroRpm),
          motorRpm,
          exactMicroRpm: exactSignedMicroRpm,
          beforePreparation: () async {
            // INITIALIZE may publish a different ratio. Revalidate that fresh
            // state before applying gains or entering mode/PDO preparation.
            if (customMicroRpm == null) {
              _checkRpm(motorRpm, start: true);
            } else {
              _checkButtonTargetMicroRpm(customMicroRpm);
            }
            if (requested != null && !reusablePreparedProfile) {
              automatic = await _applySpeedProfile(context, requested);
            }
            if (customMicroRpm == null) {
              _checkRpm(motorRpm, start: true);
            } else {
              _checkButtonTargetMicroRpm(customMicroRpm);
            }
          },
        );
        _manualFence(context);
        if (requested != null &&
            automatic != null &&
            status?.state == 7 &&
            status!.session != BigInt.zero) {
          _appliedSpeedProfileSignature = _speedProfileSignature(requested);
          _appliedSpeedProfileDevice = context.device;
          _appliedSpeedProfileBoot = context.boot;
          _appliedSpeedProfileSession = status!.session;
          _appliedSpeedProfileAutomatic = automatic!;
        }
      } catch (_) {
        _manualFence(context);
        rethrow;
      } finally {
        if (_profileOperationContext == context) {
          _profileOperationContext = null;
        }
      }
    });
  }

  void _checkButtonTargetMicroRpm(int microRpm) {
    _checkFreshStatus();
    if (info!.minor < 2) {
      throw StateError('버튼 목표 RPM 지정은 BLE 2.2 이상이 필요합니다.');
    }
    if (microRpm < 1 || microRpm > servoButtonSpeedMaxMicroRpm) {
      throw ArgumentError('버튼 목표 RPM은 양수이며 전송 가능한 범위여야 합니다.');
    }
    final snapshot = status!;
    // Compare the exact integer ratio before any preparation, STOP or WRITE.
    // Rounding to motor milli-RPM could otherwise admit a target just above
    // the configured motor limit (for example 45.000001 RPM at 10:1).
    final requested = BigInt.from(microRpm) * BigInt.from(snapshot.ratioN);
    final allowed =
        BigInt.from(info!.motorLimitMrpm) *
        BigInt.from(1000) *
        BigInt.from(snapshot.ratioD);
    if (requested > allowed) {
      throw ArgumentError(
        '감속비 적용 후 모터 속도 한도 ${info!.motorLimitMrpm / 1000} RPM을 확인하세요.',
      );
    }
  }

  String _speedProfileSignature(ServoSpeedProfile profile) => ServoSpeedProfile
      .parameterIndices
      .map(
        (index) =>
            '$index:${profile.values[index]!.raw}:${profile.values[index]!.unit}',
      )
      .join('|');

  bool _canReuseSpeedProfile(
    _ManualContext context,
    ServoSpeedProfile profile,
  ) =>
      _appliedSpeedProfileDevice == context.device &&
      _appliedSpeedProfileBoot == context.boot &&
      _appliedSpeedProfileSession == status?.session &&
      (_appliedSpeedProfileAutomatic ||
          _appliedSpeedProfileSignature == _speedProfileSignature(profile));

  Future<void> _setSpeedForProduct(
    _ManualContext context,
    double rpm, {
    int? exactMicroRpm,
  }) async {
    _manualFence(context);
    _checkFreshStatus();
    if (!const [6, 7].contains(status?.state)) {
      throw StateError('운전 중 상태를 확인하지 못했습니다.');
    }
    if (exactMicroRpm == null) {
      _checkRpm(rpm);
    } else {
      _checkButtonTargetMicroRpm(exactMicroRpm.abs());
    }
    await _ensureClaim();
    _manualFence(context);
    if (exactMicroRpm != null) {
      _checkButtonTargetMicroRpm(exactMicroRpm.abs());
    }
    await _send(0x21, _i32(exactMicroRpm ?? (rpm * 1000000).round()));
    _manualFence(context);
    phase = '속도 변경 완료';
    await _refreshAfterCompletion();
    _manualFence(context);
  }

  Future<void> _stopForSpeedProfile(_ManualContext context) async {
    _playPreparationPhase(context, '속도별 튜닝 변경을 위해 정지 중');
    await _ensureClaim();
    _manualFence(context);
    final response = await _send(0x23);
    _manualFence(context);
    if ((_data(response.payload).getUint16(2, Endian.little) & 7) != 7) {
      throw StateError('튜닝 변경 전 실제 정지·종료 증거를 확인하지 못했습니다.');
    }
    if (telemetrySession != null && telemetryArmed) {
      telemetrySummaryPending = true;
      telemetryArmed = false;
    }
    _preparedContextProtected = false;
    _preparedContextVerified = false;
    await _readStatus();
    _manualFence(context);
    if (info!.supportsConditionalInitialization) {
      final snapshot = await _manualPreparation(context);
      _checkManualProtection(snapshot);
      _checkManualCompletion(4, evidence: 0x0f);
    } else {
      _checkManualCompletion(-1);
    }
    _stoppedReadyVerified = true;
    if (telemetrySummaryPending) {
      await _collectTelemetrySummary(context: context);
      _manualFence(context);
    }
  }

  Future<void> _prepareParameterEditing(_ManualContext context) async {
    _manualFence(context);
    _checkNoPreparedContext();
    _checkFreshStatus();
    if (!const [0, 2, 4].contains(status?.state)) {
      throw StateError('정지 완료 후 설정을 읽거나 적용하세요.');
    }
    await _manualAuthority(context);
    if (status!.state == 0 || (status!.evidence & 7) != 7) {
      _playPreparationPhase(context, '설정 조회를 위한 비구동 초기화 중');
      if (info!.supportsConditionalInitialization) {
        await _initializeExplicit(context, allowActiveRecovery: false);
      } else {
        await _initializeVerified(
          generation: context.generation,
          boot: context.boot,
          authority: token,
        );
      }
      _manualFence(context);
    }
    if (info!.supportsPreparation) {
      await _manualReady(context);
    } else {
      _checkManualCompletion(-1);
    }
    _manualFence(context);
  }

  /// Explicit settings READ request. Cold initialization is non-driving and
  /// never consumes PREPARE_OFF or changes mode/PDO/tuning parameters.
  Future<void> prepareSettingsForRead() => _operate('현재 설정 읽는 중', () async {
    _checkControl();
    final context = _manualContext();
    _profileOperationContext = context;
    try {
      await _prepareParameterEditing(context);
      for (final definition in ServoParameterDefinition.all) {
        if (definition.requiresInertia && info?.supportsInertia != true) {
          continue;
        }
        await _readParameter(definition.index, context: context);
      }
      _manualFence(context);
      phase = '현재 설정 조회 완료';
    } catch (_) {
      _manualFence(context);
      rethrow;
    } finally {
      if (_profileOperationContext == context) _profileOperationContext = null;
    }
  });

  Future<bool> _applySpeedProfile(
    _ManualContext context,
    ServoSpeedProfile profile,
  ) async {
    await _prepareParameterEditing(context);
    _playPreparationPhase(context, '${profile.preset.label} 튜닝 확인 중');
    final mode = await _readParameter(0x2002, context: context);
    if (!mode.accepts(mode.value)) throw StateError('현재 튜닝 모드를 확인하지 못했습니다.');
    final tuningMode = mode.value & 0x0f;
    if (const [1, 2].contains(tuningMode)) {
      speedProfileNote = '자동 튜닝 사용 · 저장된 수동 튜닝값은 적용하지 않습니다.';
      _rememberPreparedSpeedProfile(context, profile, automatic: true);
      return true;
    }
    if (tuningMode != 0) throw StateError('지원되는 수동/자동 튜닝 모드가 아닙니다.');
    final current = <int, ServoParameterValue>{};
    for (final index in ServoSpeedProfile.parameterIndices) {
      current[index] = await _readParameter(index, context: context);
    }
    profile.validateAgainst(current);
    for (final index in ServoSpeedProfile.parameterIndices) {
      _manualFence(context);
      final saved = profile.values[index]!;
      if (current[index]!.value == saved.raw) continue;
      await _applyProfileValue(context, index, saved);
    }
    _manualFence(context);
    speedProfileNote = '${profile.preset.label} 튜닝 적용 확인 · 독립 READ 검증';
    await _readStatus();
    _manualFence(context);
    _rememberPreparedSpeedProfile(context, profile, automatic: false);
    return false;
  }

  void _rememberPreparedSpeedProfile(
    _ManualContext context,
    ServoSpeedProfile profile, {
    required bool automatic,
  }) {
    _manualFence(context);
    _preparedSpeedProfileSignature = _speedProfileSignature(profile);
    _preparedSpeedProfileDevice = context.device;
    _preparedSpeedProfileBoot = context.boot;
    _preparedSpeedProfileAutomatic = automatic;
  }

  Future<void> _applyProfileValue(
    _ManualContext context,
    int index,
    ServoSpeedProfileValue saved,
  ) async {
    final current = await _readParameter(index, context: context);
    if (current.unit != saved.unit || !current.accepts(saved.raw)) {
      throw StateError('저장된 튜닝값이 새 READ의 단위·범위와 다릅니다.');
    }
    if (current.value == saved.raw) return;
    ServoBackup? direction(int before, int after) => backups
        .where(
          (b) =>
              b.verified &&
              b.deviceId == context.device &&
              b.boot == context.boot &&
              b.index == index &&
              b.before == before &&
              b.after == after,
        )
        .firstOrNull;
    final restoring = direction(saved.raw, current.value);
    final reciprocal = direction(current.value, saved.raw);
    // RESTORE only writes `before`. Establish both verified directions once
    // before reuse so repeated A/B switching does not allocate a WRITE backup
    // every other transition and exhaust the firmware's 16 RAM slots.
    if (info!.supportsBackup && restoring != null && reciprocal != null) {
      await _checkManual(
        ServoParameterDefinition.byIndex(index),
        context: context,
      );
      _manualFence(context);
      final check = await _send(0x43, _u64(restoring.id));
      _manualFence(context);
      if (check.payload.length != 17) {
        throw const FormatException('튜닝 RESTORE_CHECK 길이 오류');
      }
      final kind = check.payload[12];
      final actual = _data(check.payload).getUint32(13, Endian.little);
      if ((kind == 0 && actual != saved.raw) ||
          (kind == 1 && actual != current.value) ||
          (kind != 0 && kind != 1)) {
        throw StateError('튜닝 백업과 실제 현재값이 달라 전환을 중단했습니다.');
      }
      if (kind == 1) {
        await _checkManual(
          ServoParameterDefinition.byIndex(index),
          context: context,
        );
        _manualFence(context);
        final result = await _send(0x44, _u64(restoring.id));
        _manualFence(context);
        if (result.payload.length != 17 ||
            !const [0, 1].contains(result.payload[12]) ||
            _data(result.payload).getUint32(13, Endian.little) != saved.raw) {
          throw StateError('튜닝 원복 응답을 검증하지 못했습니다. 새 WRITE로 재시도하지 않습니다.');
        }
      }
      final readback = await _readParameter(index, context: context);
      if (readback.unit != saved.unit || readback.value != saved.raw) {
        throw StateError('튜닝 원복 후 독립 READ가 일치하지 않습니다.');
      }
      return;
    }
    await _writeParameter(
      index,
      saved.raw,
      context: context,
      expectedUnit: saved.unit,
    );
  }

  Future<void> startProductPreset(int preset, {int direction = 1}) async {
    final sign = cwMotorSign;
    if (direction.abs() != 1) throw ArgumentError('제품 방향은 +1 또는 -1이어야 합니다.');
    final motorDirection = direction * sign;
    if (info?.supportsConditionalInitialization != true) {
      await startPreset(preset, direction: motorDirection);
      return;
    }
    if (preset != 0 && preset != 1) throw ArgumentError('프리셋/방향 오류');
    final context = _manualContext();
    await _startPreparedProduct(context, [
      preset,
      motorDirection & 255,
    ], (preset == 0 ? 100 / 3 : 45.0) * motorDirection);
  }

  Future<void> startProductRpm(double rpm) async {
    final sign = cwMotorSign;
    final motorRpm = rpm * sign;
    if (info?.supportsConditionalInitialization != true) {
      await startRpm(motorRpm);
      return;
    }
    if (!motorRpm.isFinite ||
        motorRpm == 0 ||
        motorRpm.abs() * 1000000 > 0x7fffffff) {
      throw ArgumentError('유효한 출력축 RPM을 입력하세요.');
    }
    final context = _manualContext();
    await _startPreparedProduct(
      context,
      _i32((motorRpm * 1000000).round()),
      motorRpm,
    );
  }

  void _playPreparationPhase(_ManualContext context, String value) {
    _manualFence(context);
    phase = value;
    _changed();
    _manualFence(context);
  }

  void _checkKnownReadyConfiguration(_ManualContext context) {
    final mode = modeStatus;
    if (mode?.message.boot == context.boot &&
        (mode!.message.kind != 2 ||
            mode.message.status != 0 ||
            mode.modeCode != 0 ||
            mode.modeAfter != 3 ||
            mode.modeDisplay != 3)) {
      throw StateError('현재 READY와 앱에서 조회한 운전 모드가 일치하지 않습니다. 재생을 중단합니다.');
    }
    final mapping = pdoStatus;
    if (mapping?.message.boot == context.boot &&
        (mapping!.message.kind != 2 ||
            mapping.message.status != 0 ||
            mapping.mappingCode != 0 ||
            !mapping.targetMappingMatched)) {
      throw StateError('현재 READY와 앱에서 조회한 PDO 구성이 일치하지 않습니다. 재생을 중단합니다.');
    }
  }

  Future<void> _prepareProductPlayback(
    _ManualContext context, {
    Future<void> Function()? beforePreparation,
  }) async {
    if (preparedContextProtected && !_preparedContextVerified) {
      throw StateError('이전 PREPARE_OFF 결과가 미확정이어서 재생을 진행하지 않습니다.');
    }
    await _manualAuthority(context);
    _manualFence(context);
    if (status!.state == 10) {
      throw StateError('FAULT에서는 재생 요청으로 복구·초기화·START를 이어서 실행하지 않습니다.');
    }
    if (!const [0, 2, 4].contains(status!.state)) {
      throw StateError('현재 상태에서는 비구동 재생 준비를 시작할 수 없습니다.');
    }
    if (status!.state != 4 &&
        (status!.state == 0 || (status!.evidence & 7) != 7)) {
      _playPreparationPhase(context, '초기화 중');
      await _initializeExplicit(context, allowActiveRecovery: false);
      _manualFence(context);
    }
    if (beforePreparation != null) {
      await beforePreparation();
      _manualFence(context);
    }
    if (status!.state == 4) {
      // READY is the firmware's formal non-driving preparation state. Reuse
      // its fresh DONE/transport proof rather than consuming one-shot setup
      // again or issuing SDO reads that can invalidate an existing context.
      _playPreparationPhase(
        context,
        _stoppedReadyVerified ? '정지 후 READY 확인 중' : '기존 READY 확인 중',
      );
      _checkKnownReadyConfiguration(context);
      final snapshot = await _manualPreparation(context);
      _checkManualProtection(snapshot);
      _checkManualCompletion(4);
      return;
    }
    if (!const [0, 2].contains(status!.state)) {
      throw StateError('현재 상태에서는 비구동 재생 준비를 시작할 수 없습니다.');
    }
    _playPreparationPhase(context, '운전 모드 확인 중');
    await _manualReady(context);
    var mode = await _readOperatingMode(context, verification: true);
    if (mode.modeAfter == 8 && mode.modeDisplay == 8) {
      _playPreparationPhase(context, 'PV3 운전 모드 준비 중');
      mode = await _setVelocityOperatingMode(context, 8, before: mode);
    }
    if (mode.modeAfter != 3 || mode.modeDisplay != 3) {
      throw StateError('지원되는 운전 모드3 / 표시3을 확인하지 못해 START를 보내지 않았습니다.');
    }
    _playPreparationPhase(context, 'PDO 매핑 확인 중');
    var mapping = await _inspectPdoMapping(context, verification: true);
    if (mapping.mappingCode == 1 && mapping.legacyMappingConfirmed) {
      _playPreparationPhase(context, '확인된 LEGACY PDO 준비 중');
      mapping = await _applyLegacyPdoMapping(context, before: mapping);
    }
    if (mapping.mappingCode != 0 || !mapping.targetMappingMatched) {
      throw StateError('목표 PDO 일치를 확인하지 못해 START를 보내지 않았습니다.');
    }
    _playPreparationPhase(context, '비구동 운전 준비 중');
    await _prepareForOperation(context);
    _manualFence(context);
    if (!preparedContextVerified) throw StateError('검증된 READY 준비 결과가 없습니다.');
  }

  Future<void> _startPreparedProduct(
    _ManualContext context,
    List<int> payload,
    double motorSignedOutputRpm,
  ) => _operate(
    '재생 준비 중',
    () => _startPreparedProductBody(context, payload, motorSignedOutputRpm),
  );

  Future<void> _startPreparedProductBody(
    _ManualContext context,
    List<int> payload,
    double motorSignedOutputRpm, {
    Future<void> Function()? beforePreparation,
    int? exactMicroRpm,
  }) async {
    _checkControl();
    _manualFence(context);
    _checkStartState();
    _checkRpm(motorSignedOutputRpm, start: true);
    if (exactMicroRpm != null) {
      _checkButtonTargetMicroRpm(exactMicroRpm.abs());
    }
    if (info!.supportsConditionalInitialization) {
      await _prepareProductPlayback(
        context,
        beforePreparation: beforePreparation,
      );
    } else if (beforePreparation != null) {
      await beforePreparation();
    }
    _manualFence(context);
    _checkStartState();
    _checkRpm(motorSignedOutputRpm, start: true);
    if (exactMicroRpm != null) {
      _checkButtonTargetMicroRpm(exactMicroRpm.abs());
    }
    _clearStopRecovery();
    _clearFaultRecoveryDisplay(clearResult: false);
    await _ensureClaim();
    _manualFence(context);
    final authority = token;
    if (authority == BigInt.zero) throw StateError('START 전 BLE 제어권이 없습니다.');
    await _armTelemetry(context.motionGeneration);
    _manualFence(context);
    if (info!.supportsConditionalInitialization) {
      await _readStatus();
      _manualFence(context);
      if (token != authority ||
          status!.owner != 1 ||
          status!.token != authority) {
        throw StateError('계측 준비 후 BLE 제어권이 변경되어 START를 보내지 않았습니다.');
      }
      _checkManualCompletion(4);
    }
    if (exactMicroRpm != null) {
      _checkButtonTargetMicroRpm(exactMicroRpm.abs());
    }
    _playPreparationPhase(context, 'START 요청 중');
    await _start(payload, context.motionGeneration);
  }

  Future<void> setProductSpeed(double rpm) async {
    final sign = cwMotorSign;
    await setSpeed(rpm * sign);
  }

  Future<void> startPreset(int preset, {int direction = 1}) =>
      _operate('START 요청 중', () async {
        _checkControl();
        _checkStartState();
        final motionGeneration = _motionGeneration;
        if ((preset != 0 && preset != 1) || direction.abs() != 1) {
          throw ArgumentError('프리셋/방향 오류');
        }
        _checkRpm((preset == 0 ? 100 / 3 : 45.0) * direction, start: true);
        _clearStopRecovery();
        _clearFaultRecoveryDisplay(clearResult: false);
        await _ensureClaim();
        await _armTelemetry(motionGeneration);
        await _start([preset, direction & 255], motionGeneration);
      });

  Future<void> startRpm(double rpm) => _operate('START 요청 중', () async {
    _checkControl();
    _checkStartState();
    final motionGeneration = _motionGeneration;
    if (info!.minor < 2) throw StateError('사용자 RPM START는 BLE 2.2 이상이 필요합니다.');
    _checkRpm(rpm, start: true);
    _clearStopRecovery();
    _clearFaultRecoveryDisplay(clearResult: false);
    await _ensureClaim();
    await _armTelemetry(motionGeneration);
    await _start(_i32((rpm * 1000000).round()), motionGeneration);
  });

  Future<void> _start(List<int> payload, int motionGeneration) async {
    if (motionGeneration != _motionGeneration) {
      throw const ServoStartCancelled();
    }
    _checkFreshStatus();
    _preparedContextProtected = false;
    _preparedContextVerified = false;
    _startingWithTelemetry = telemetryArmed && telemetrySession == null;
    try {
      final response = await _send(0x22, payload);
      if (response.payload[0] != 7) {
        throw StateError('START 완료 응답에 RUNNING 증거가 없습니다.');
      }
      if (telemetryArmed) {
        final session = _readU64(_data(response.payload), 4);
        if (session != BigInt.zero) {
          telemetrySession = session;
          _flushStartingTelemetry();
        }
      }
      if (motionGeneration != _motionGeneration) return;
      phase = info!.supportsIndependentOperation ? '재생 중 · 독립 운전' : '재생 중';
      await _refreshAfterCompletion();
    } finally {
      _startingWithTelemetry = false;
      _startingTelemetry.clear();
    }
  }

  Future<void> setSpeed(double rpm) => _operate('속도 변경 중', () async {
    _checkControl();
    _checkFreshStatus();
    if (status?.state != 6 && status?.state != 7) {
      throw StateError('ENABLED/RUNNING 상태에서 속도를 변경하세요.');
    }
    _checkRpm(rpm);
    _clearStopRecovery();
    _clearFaultRecoveryDisplay(clearResult: false);
    await _ensureClaim();
    _checkFreshStatus();
    await _send(0x21, _i32((rpm * 1000000).round()));
    phase = '속도 변경 완료';
    await _refreshAfterCompletion();
  });

  /// Open with zero output, enable the servo, explicitly command SET_SPEED(0),
  /// then let the ordinary STOP path disable and close the session.
  Future<String?> _prepareColdStop(_ManualContext context) async {
    if (unresolvedRequest != null) {
      throw StateError('이전 요청 결과가 미확정이어서 정지용 초기화를 진행하지 않습니다.');
    }
    await _prepareProductPlayback(context);
    _manualFence(context);
    _playPreparationPhase(context, '정지 준비 · 목표속도 0RPM 세션 여는 중');
    final authority = token;
    _preparedContextProtected = false;
    _preparedContextVerified = false;
    final opened = await _send(0x12);
    _manualFence(context);
    String? proofError;
    try {
      if (opened.payload.length != 12 ||
          opened.payload[0] != 5 ||
          _readU64(_data(opened.payload), 4) == BigInt.zero) {
        throw const FormatException('OPEN_OFF 최종 OP/OFF / 세션 응답 오류');
      }
      await _readStatus();
      _manualFence(context);
      final snapshot = status!;
      if (!statusFresh ||
          !feedbackFresh ||
          snapshot.state != 5 ||
          snapshot.session != _readU64(_data(opened.payload), 4) ||
          snapshot.owner != 1 ||
          snapshot.token != authority ||
          snapshot.wkcSigned != 3 ||
          snapshot.controlword != 0 ||
          snapshot.targetRaw != 0 ||
          snapshot.driveError != 0 ||
          (snapshot.statusword & 0x004f) != 0x0040) {
        throw StateError('새 STATUS에서 동일 세션·서보 OFF·목표속도 0RPM을 확인하지 못했습니다.');
      }
      final session = snapshot.session;
      _playPreparationPhase(context, '정지 준비 · 서보 활성화 중');
      final enabled = await _send(0x20);
      _manualFence(context);
      if (enabled.payload.length != 12 ||
          enabled.payload[0] != 6 ||
          _readU64(_data(enabled.payload), 4) != session) {
        throw const FormatException('SERVO_ON 최종 ENABLED / 동일 세션 응답 오류');
      }
      await _verifyColdStopEnabled(context, authority, session);
      _playPreparationPhase(context, '정지 준비 · 활성화된 서보에 0RPM 전달 중');
      final zero = await _send(0x21, _i32(0));
      _manualFence(context);
      if (zero.payload.length != 24 ||
          zero.payload[0] != 6 ||
          _readU64(_data(zero.payload), 4) != session ||
          _data(zero.payload).getInt32(12, Endian.little) != 0 ||
          _data(zero.payload).getInt32(16, Endian.little) != 0 ||
          _data(zero.payload).getInt32(20, Endian.little) != 0) {
        throw const FormatException('SET_SPEED 0RPM 응답·모터속도·목표 raw 확인 실패');
      }
      await _verifyColdStopEnabled(context, authority, session);
    } catch (failure) {
      // A failed enable/zero command may already have reached the drive. Always
      // attempt STOP to disable/close, without replaying either command.
      proofError = failure.toString();
    }
    _manualFence(context);
    if (token != authority) {
      throw StateError('정지 준비 중 BLE 제어권이 변경되었습니다.');
    }
    return proofError;
  }

  Future<void> _verifyColdStopEnabled(
    _ManualContext context,
    BigInt authority,
    BigInt session,
  ) async {
    await _readStatus();
    _manualFence(context);
    final snapshot = status!;
    if (!statusFresh ||
        !feedbackFresh ||
        snapshot.state != 6 ||
        snapshot.session != session ||
        snapshot.owner != 1 ||
        snapshot.token != authority ||
        token != authority ||
        snapshot.wkcSigned != 3 ||
        snapshot.controlword != 0x000f ||
        snapshot.targetRaw != 0 ||
        snapshot.driveError != 0 ||
        (snapshot.statusword & 0x006f) != 0x0027) {
      throw StateError('새 STATUS에서 동일 세션·서보 활성화·목표속도 0RPM을 확인하지 못했습니다.');
    }
  }

  Future<void> stop() async {
    var initializedInstead = false;
    // A STOP interrupting another operation must stay on its immediate priority
    // path; it must never initialize or reopen the session it is cancelling.
    final canPrepareColdStop =
        !busy &&
        unresolvedRequest == null &&
        _pending.isEmpty &&
        status?.state == 0 &&
        info?.supportsConditionalInitialization == true;
    await _operate(
      '정지 요청 중',
      () async {
        ++_motionGeneration;
        _appliedSpeedProfileSession = null;
        _preparedSpeedProfileSignature = null;
        _preparedSpeedProfileDevice = null;
        _preparedSpeedProfileBoot = null;
        _preparedSpeedProfileAutomatic = false;
        _startingWithTelemetry = false;
        _startingTelemetry.clear();
        _clearStopRecovery();
        _preparedContextProtected = false;
        _preparedContextVerified = false;
        _checkControl();
        String? zeroTargetProofError;
        if (canPrepareColdStop) {
          final context = _manualContext(stopPreparation: true);
          await _readStatus();
          _manualFence(context);
          if (status!.state == 0) {
            zeroTargetProofError = await _prepareColdStop(context);
          }
        }
        await _ensureClaim();
        final generation = _generation;
        final boot = info!.boot;
        final authority = token;
        ServoMessage response;
        try {
          response = await _send(0x23);
        } on ServoCommandException catch (failure) {
          if (failure.response.opcode != 0x23 ||
              failure.response.kind != 3 ||
              failure.code != 11 ||
              !automaticStopInitialization) {
            rethrow;
          }
          initializedInstead = await _recoverStopNotReady(
            failure,
            generation: generation,
            boot: boot,
            authority: authority,
          );
          if (initializedInstead) return;
          rethrow;
        }
        if (unresolvedRequest?.opcode == 0x60 &&
            (_data(response.payload).getUint16(2, Endian.little) & 7) == 7) {
          // An unknown telemetry setup cannot imply unknown motor state after
          // this STOP's own final result has confirmed the shutdown sequence.
          unresolvedRequest = null;
          telemetryNote = '정지 완료 · 이전 계측 준비 결과 미확인 · $telemetryNote';
        }
        if (telemetrySession != null && telemetryArmed) {
          telemetrySummaryPending = true;
          telemetryArmed = false;
        }
        phase = (_data(response.payload).getUint16(2, Endian.little) & 7) == 7
            ? '정지 완료 · OFF / INIT / DONE 확인'
            : '정지 응답 수신 · 종료 증거 미확인';
        await _refreshAfterCompletion();
        if (info?.supportsConditionalInitialization == true) {
          final context = _manualContext();
          final snapshot = await _manualPreparation(
            context,
            allowStopping: true,
          );
          _checkManualProtection(snapshot);
          _checkManualCompletion(4, evidence: 0x0f);
          _stoppedReadyVerified = true;
        }
        if (zeroTargetProofError != null) {
          throw StateError(
            'STOP 종료는 확인했지만 정지 준비의 서보 활성화·0RPM 처리가 실패했습니다: $zeroTargetProofError',
          );
        }
      },
      priority: true,
      allowUnresolved: true,
    );
    if (!initializedInstead && connected && telemetrySummaryPending) {
      unawaited(refreshTelemetrySummary().catchError((Object _) {}));
    }
  }

  Future<(int, int)> readRatio() => _operate('감속비 독립 조회 중', () async {
    _checkControl();
    _checkNoPreparedContext();
    final context = _manualContext();
    await _manualAuthority(context);
    final response = await _send(0x31);
    _manualFence(context);
    if (response.payload.length != 20) {
      throw const FormatException('GET_RATIO 응답 길이 오류');
    }
    final bytes = _data(response.payload);
    final numerator = bytes.getUint32(12, Endian.little);
    final denominator = bytes.getUint32(16, Endian.little);
    if (numerator < 1 ||
        numerator > 10000 ||
        denominator < 1 ||
        denominator > 10000) {
      throw const FormatException('GET_RATIO 감속비 범위 오류');
    }
    phase = '감속비 독립 조회 완료';
    return (numerator, denominator);
  });

  Future<void> setRatio(int n, int d) => _operate('감속비 변경 중', () async {
    _checkNoPreparedContext();
    _checkControl();
    if (!const [0, 2, 4].contains(status?.state)) {
      throw StateError('UNINIT/IDLE/READY에서 감속비를 변경하세요.');
    }
    if (n < 1 || n > 10000 || d < 1 || d > 10000) {
      throw ArgumentError('감속비 분자/분모는 1~10000입니다.');
    }
    await _ensureClaim();
    await _send(0x30, [..._u32(n), ..._u32(d)]);
    await _readStatus();
    if (status!.ratioN != n || status!.ratioD != d) {
      throw StateError('감속비 재조회 불일치');
    }
    phase = '감속비 적용 완료 · RAM 설정';
  });

  void _checkParameter(int index) {
    _checkNoPreparedContext();
    if (info?.supportsParameters != true) throw StateError('파라미터 기능 미지원');
    if (!const [2, 4].contains(status?.state)) {
      throw StateError('IDLE/READY 상태에서 설정을 조회하거나 변경하세요.');
    }
    if (ServoParameterDefinition.byIndex(index).requiresInertia &&
        info?.supportsInertia != true) {
      throw StateError('이 장치는 관성비 설정을 지원하지 않습니다.');
    }
  }

  Future<ServoParameterValue> _readParameter(
    int index, {
    _ManualContext? context,
  }) async {
    if (context != null) _manualFence(context);
    _checkParameter(index);
    final payload = (ByteData(
      3,
    )..setUint16(0, index, Endian.little)).buffer.asUint8List();
    final response = await _send(0x40, payload);
    if (context != null) _manualFence(context);
    final value = ServoParameterValue.parse(
      response,
      definition: ServoParameterDefinition.byIndex(index),
    );
    if (!value.valid) {
      throw StateError('0x${index.toRadixString(16)} READ 유효성 확인 실패');
    }
    parameters[index] = value;
    _changed();
    if (context != null) _manualFence(context);
    return value;
  }

  Future<ServoParameterValue> readParameter(int index) =>
      _operate('파라미터 조회 중', () async {
        _checkParameter(index);
        await _ensureClaim();
        final value = await _readParameter(index);
        phase = '파라미터 조회 완료';
        return value;
      });

  Future<void> readAllParameters() => _operate('파라미터 전체 조회 중', () async {
    await _readStatus();
    _checkParameter(0x2002);
    await _ensureClaim();
    for (final definition in ServoParameterDefinition.all) {
      if (definition.requiresInertia && info?.supportsInertia != true) continue;
      await _readParameter(definition.index);
    }
    phase = '파라미터 전체 조회 완료';
  });

  Future<void> _checkManual(
    ServoParameterDefinition definition, {
    _ManualContext? context,
  }) async {
    if (definition.manualOnly) {
      final mode = await _readParameter(0x2002, context: context);
      if ((mode.value & 0x0f) != 0) {
        throw StateError('수동 게인·필터는 수동 모드에서만 변경할 수 있습니다.');
      }
    }
  }

  Future<void> _writeParameter(
    int index,
    int value, {
    _ManualContext? context,
    int? expectedUnit,
    int? expectedCurrent,
  }) async {
    if (context != null) _manualFence(context);
    _checkParameter(index);
    final definition = ServoParameterDefinition.byIndex(index);
    await _checkManual(definition, context: context);
    final current = await _readParameter(index, context: context);
    if (expectedCurrent != null && current.value != expectedCurrent) {
      throw StateError('조회 이후 장치값이 변경되어 쓰지 않았습니다. 현재값을 다시 확인하세요.');
    }
    if (expectedUnit != null && current.unit != expectedUnit) {
      throw StateError('저장된 튜닝값과 새 READ의 단위가 달라 쓰지 않았습니다.');
    }
    if (value < current.min ||
        value > current.max ||
        value < 0 ||
        value > 0x7fffffff) {
      throw ArgumentError('READ 범위 ${current.min}~${current.max}의 값을 입력하세요.');
    }
    if (index == 0x2002 &&
        !const [0, 1, 2, 16, 17, 18, 32, 33, 34].contains(value)) {
      throw ArgumentError('지원하지 않는 자동 게인 모드 조합입니다.');
    }
    final payload =
        (ByteData(11)
              ..setUint16(0, index, Endian.little)
              ..setUint32(3, current.value, Endian.little)
              ..setUint32(7, value, Endian.little))
            .buffer
            .asUint8List();
    if (context != null) _manualFence(context);
    final response = await _send(0x41, payload);
    final backup = _preserveWriteBackup(response, index: index);
    // Preserve an actual completed WRITE backup even if user STOP cancelled
    // the remaining profile job while that WRITE was already executing.
    if (context != null) _manualFence(context);
    if (response.payload.length != 28 ||
        backup == null ||
        backup.after != value ||
        backup.before != current.value) {
      throw StateError('WRITE 검증 응답이 일치하지 않습니다. 변경 여부를 재조회하세요.');
    }
    final readback = await _readParameter(index, context: context);
    if (readback.value != value ||
        (expectedUnit != null && readback.unit != expectedUnit)) {
      throw StateError('WRITE 후 독립 READ 불일치 · 변경 여부 미확정');
    }
    backup.verified = true;
    _writeIndices.remove(response.requestId);
    _writeExpectations.remove(response.requestId);
    if (index == 0x2002) {
      for (final item in ServoParameterDefinition.all.where(
        (d) => d.manualOnly,
      )) {
        await _readParameter(item.index, context: context);
      }
    }
    phase = '설정 완료 · 독립 READ 확인';
  }

  // Some WRITE errors still include a valid RAM backup created before failure.
  ServoBackup? _preserveWriteBackup(ServoMessage response, {int? index}) {
    if (response.opcode != 0x41 ||
        response.payload.length < 28 ||
        info == null) {
      return null;
    }
    final request = _writeIndices[response.requestId];
    final actualIndex = index ?? request;
    if (actualIndex == null) return null;
    final data = _data(response.payload);
    final id = _readU64(data, 12);
    if (id == BigInt.zero) return null;
    final existing = backups
        .where(
          (b) =>
              b.id == id && b.boot == response.boot && b.deviceId == deviceId,
        )
        .firstOrNull;
    if (existing != null) return existing;
    final backup = ServoBackup(
      id: id,
      index: actualIndex,
      before: data.getUint32(20, Endian.little),
      after: data.getUint32(24, Endian.little),
      boot: response.boot,
      deviceId: deviceId,
    );
    backups.add(backup);
    return backup;
  }

  final _writeIndices = <int, int>{};
  final _writeExpectations = <int, (int, int)>{};

  Future<void> writeParameter(int index, int value) =>
      _operate('파라미터 변경 중', () async {
        await _readStatus();
        _checkParameter(index);
        await _ensureClaim();
        await _writeParameter(index, value);
      });

  Future<void> setAutomaticMode(bool automatic) =>
      _operate('게인 모드 변경 중', () async {
        await _readStatus();
        _checkParameter(0x2002);
        await _ensureClaim();
        final current = await _readParameter(0x2002);
        await _writeParameter(
          0x2002,
          (current.value & ~0x0f) | (automatic ? 1 : 0),
        );
      });

  Future<void> setLoadType(ServoLoadType type) =>
      _operate('부하 타입 변경 중', () async {
        final context = _manualContext();
        _profileOperationContext = context;
        try {
          await _readStatus();
          _manualFence(context);
          _checkParameter(0x2002);
          await _ensureClaim();
          _manualFence(context);
          final current = await _readParameter(0x2002, context: context);
          final target = servoWithLoadType(current.value, type);
          _manualFence(context);
          if (target == current.value) {
            phase = '이미 ${type.label} 부하 타입 · 변경 없음';
            return;
          }
          await _writeParameter(
            0x2002,
            target,
            context: context,
            expectedUnit: current.unit,
            expectedCurrent: current.value,
          );
          _manualFence(context);
          phase = '${type.label} 부하 타입 적용 확인 · 튜닝 모드 유지';
        } catch (_) {
          _manualFence(context);
          rethrow;
        } finally {
          if (_profileOperationContext == context) {
            _profileOperationContext = null;
          }
        }
      });

  Future<void> restoreBackup(ServoBackup backup) => _operate(
    'RAM 백업 원복 중',
    () async {
      await _readStatus();
      _checkParameter(backup.index);
      if (info?.supportsBackup != true) throw StateError('RAM 백업 복구 미지원');
      if (backup.boot != info!.boot ||
          backup.deviceId != deviceId ||
          !backups.contains(backup)) {
        throw StateError('이 연결에서 생성된 RAM 백업이 아닙니다.');
      }
      await _ensureClaim();
      final check = await _send(0x43, _u64(backup.id));
      if (check.payload.length != 17) {
        throw const FormatException('RESTORE_CHECK 길이 오류');
      }
      final kind = check.payload[12];
      if (kind == 2) throw StateError('현재값이 백업 전/후 값과 다릅니다. 자동 덮어쓰기를 중단했습니다.');
      if (kind != 0 && kind != 1) {
        throw const FormatException('RESTORE_CHECK 종류 오류');
      }
      if (kind == 1) {
        await _checkManual(ServoParameterDefinition.byIndex(backup.index));
        final restored = await _send(0x44, _u64(backup.id));
        if (restored.payload.length != 17 ||
            _data(restored.payload).getUint32(13, Endian.little) !=
                backup.before) {
          throw StateError('RESTORE 응답 검증 실패');
        }
      }
      final value = await _readParameter(backup.index);
      if (value.value != backup.before) throw StateError('원복 후 독립 READ 불일치');
      phase = 'RAM 백업 원복 완료 · 독립 READ 확인';
    },
  );

  Future<void> queryUnresolved() => _operate('미확정 결과 조회 중', () async {
    _reconciling = true;
    try {
      final unresolved = unresolvedRequest;
      if (unresolved == null) {
        await _readStatus();
        return;
      }
      if (unresolved.boot != info!.boot ||
          unresolved.token != token ||
          token == BigInt.zero) {
        throw StateError('같은 제어권에서만 과거 결과를 조회할 수 있습니다. STATUS를 확인하세요.');
      }
      final queryGeneration = _generation;
      final queryMotionGeneration = _motionGeneration;
      await _readStatus();
      final response = await _send(5, _u32(unresolved.requestId));
      if (response.payload.length < 17) {
        throw const FormatException('QUERY_RESULT 길이 오류');
      }
      final data = _data(response.payload);
      final kind = response.payload[12];
      final code = data.getUint16(13, Endian.little);
      final extraLength = data.getUint16(15, Endian.little);
      if (response.payload.length != 17 + extraLength ||
          !const [1, 2, 3].contains(kind) ||
          (kind == 1 && code != 0) ||
          (kind == 2 && code != 0) ||
          (kind == 3 && code == 0)) {
        throw const FormatException('QUERY_RESULT 내부 결과 오류');
      }
      if (kind == 1) {
        phase = '원래 요청 진행 중 · 다시 결과 조회 가능';
        if (unresolved.opcode == 0x50) {
          _faultRecoveryNote = 'FAULT 자동 복구 결과 조회: 원래 복구가 아직 진행 중입니다.';
        } else if (unresolved.opcode == 0x57) {
          _faultRecoveryNote =
              '동일 boot 결과 조회: 원래 단계가 아직 진행 중입니다. 다음 단계를 실행하지 않습니다.';
        }
        return;
      }
      if (unresolved.opcode == 0x57) {
        // QUERY confirms only the cached step's outcome. It is not a new
        // action response, nor permission to automatically restore/resume.
        _sameBootUnknownKeys.add(_faultRecoveryKey(deviceId, info!.boot));
        unresolvedRequest = null;
        _setFaultRecoveryOutcome(
          kind == 3
              ? ServoFaultRecoveryState.failed
              : ServoFaultRecoveryState.unresolved,
          kind == 3
              ? '동일 boot 단계 실패를 결과 조회로 확인: ${servoErrorLabel(code)} ($code) · 자동 재실행 없음'
              : '동일 boot 단계 완료 결과를 조회했습니다. 전체 복구 증거는 미확정이며 자동으로 다음 단계를 실행하지 않습니다.',
          generation: queryGeneration,
          motionGeneration: queryMotionGeneration,
        );
        return;
      }
      if (unresolved.opcode == 0x50) {
        if (kind == 3) {
          unresolvedRequest = null;
          _setFaultRecoveryOutcome(
            ServoFaultRecoveryState.failed,
            'FAULT 자동 복구 실패를 결과 조회로 확인: ${servoErrorLabel(code)} ($code)',
            generation: queryGeneration,
            motionGeneration: queryMotionGeneration,
          );
          return;
        }
        try {
          if (extraLength != 0) {
            throw const FormatException(
              'RECOVER 과거 완료 결과의 추가 데이터 길이가 올바르지 않습니다.',
            );
          }
          await _readStatus();
          if (queryGeneration != _generation ||
              info?.boot != unresolved.boot ||
              token != unresolved.token ||
              queryMotionGeneration != _motionGeneration) {
            throw StateError('결과 조회 중 연결·제어권 또는 운전 요청이 변경되었습니다.');
          }
          _checkFaultRecoveryStatus(completed: true);
          unresolvedRequest = null;
          _succeededFaultRecoveryKeys.add(
            _faultRecoveryKey(deviceId, info!.boot),
          );
          _stopInitializationRecovered = false;
          _stopRecoveryNote = null;
          error = null;
          _setFaultRecoveryOutcome(
            ServoFaultRecoveryState.succeeded,
            '결과 조회로 FAULT 복구 완료 확인 · 새 STATUS의 IDLE / OFF / INIT / DONE 확인 · 재생은 사용자 요청 대기',
            generation: queryGeneration,
            motionGeneration: queryMotionGeneration,
          );
        } catch (failure) {
          _setFaultRecoveryOutcome(
            ServoFaultRecoveryState.unresolved,
            'FAULT 복구 완료 결과는 조회했으나 현재 종료 상태 미확인: $failure',
            generation: queryGeneration,
            motionGeneration: queryMotionGeneration,
          );
        }
        // lastResult remains the real QUERY_RESULT. A cached result is not a
        // newly received RECOVER response and must not fabricate one.
        return;
      }
      final original = ServoMessage(
        kind: kind,
        opcode: unresolved.opcode,
        requestId: unresolved.requestId,
        boot: unresolved.boot,
        token: unresolved.token,
        status: code,
        payload: [...response.payload.take(12), ...response.payload.skip(17)],
      );
      final backup = _preserveWriteBackup(original);
      if (unresolved.opcode == 0x41) {
        final index = _writeIndices[unresolved.requestId];
        final expected = _writeExpectations[unresolved.requestId];
        if (index == null || expected == null) {
          throw StateError('원래 WRITE 식별 정보를 찾을 수 없습니다.');
        }
        if (kind == 2 &&
            (original.payload.length != 28 ||
                backup == null ||
                backup.before != expected.$1 ||
                backup.after != expected.$2)) {
          throw const FormatException('원래 WRITE 완료 응답 검증 실패');
        }
        // QUERY success is only success of the lookup. Keep the original request
        // unresolved until a new independent READ identifies the actual value.
        final actual = await _readParameter(index);
        if (backup != null) backup.verified = actual.value == backup.after;
        unresolvedRequest = null;
        _writeIndices.remove(unresolved.requestId);
        _writeExpectations.remove(unresolved.requestId);
        if (kind == 3) {
          phase =
              '원래 WRITE 실패: ${servoErrorLabel(code)} · 현재 raw ${actual.value}';
          error = phase;
        } else if (actual.value != expected.$2) {
          phase = '원래 WRITE 완료 응답 · 독립 READ 값 불일치 (${actual.value})';
          error = phase;
        } else {
          phase = '원래 WRITE 완료 · 독립 READ 확인';
        }
        return;
      }
      unresolvedRequest = null;
      if (kind == 3) {
        phase = '원래 요청 실패: ${servoErrorLabel(code)} ($code)';
        error = phase;
      } else {
        phase = '원래 요청 완료 확인 · 최신 STATUS 참조';
      }
    } finally {
      _reconciling = false;
    }
  }, allowUnresolved: true);

  @override
  void dispose() {
    _disposed = true;
    final transport = _transport;
    _invalidate('화면 종료');
    unawaited(transport?.close().catchError((_) {}));
    unawaited(_telemetrySamples.close());
    super.dispose();
  }
}
