import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:GMTTurnTableBLE/ac_servo_controller.dart';
import 'package:GMTTurnTableBLE/ac_servo_direction.dart';
import 'package:GMTTurnTableBLE/ac_servo_fault_recovery_store.dart';
import 'package:GMTTurnTableBLE/ac_servo_initialization_store.dart';
import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';
import 'package:GMTTurnTableBLE/ac_servo_sameboot_store.dart';
import 'package:GMTTurnTableBLE/ac_servo_telemetry.dart';
import 'package:GMTTurnTableBLE/ac_servo_speed_profiles.dart';
import 'package:GMTTurnTableBLE/ac_servo_button_speeds.dart';
import 'package:GMTTurnTableBLE/ac_servo_tuning.dart';

final _boot = BigInt.parse('fedcba9876543210', radix: 16);
final _authority = BigInt.parse('f123456789abcdef', radix: 16);

Uint8List _prefix({
  int state = 2,
  int evidence = 7,
  int owner = 1,
  int session = 9,
}) =>
    (ByteData(12)
          ..setUint8(0, state)
          ..setUint8(1, owner)
          ..setUint16(2, evidence, Endian.little)
          ..setUint64(4, session, Endian.little))
        .buffer
        .asUint8List();

Uint8List _preparationData({
  bool extended = true,
  int dataKind = 0,
  int flags = 0,
  int journal = 1,
  int phase = 28,
  int generation = 34335,
  int ttCode = 0,
  int quarantine = 0,
  int effectiveFault = 0,
  int diagnosticValid = 1,
  bool soemPresent = true,
  int soemOwner = 0,
  int seed = 0,
  int rawFrame = 0,
  int slotCount = 0,
  int slotBitmap = 0,
  int slotFault = 0,
}) {
  final data = ByteData(extended ? 64 : 24)
    ..setUint8(0, 1)
    ..setUint8(1, dataKind)
    ..setUint8(3, flags)
    ..setUint8(4, journal)
    ..setUint8(5, phase)
    ..setUint16(6, ttCode, Endian.little)
    ..setUint32(8, generation, Endian.little)
    ..setUint8(22, quarantine)
    ..setUint8(23, effectiveFault);
  if (extended) {
    data
      ..setUint8(24, 1)
      ..setUint8(25, diagnosticValid)
      ..setUint8(26, soemPresent ? 1 : 0)
      ..setUint8(29, soemOwner)
      ..setUint8(30, seed)
      ..setUint8(31, rawFrame)
      ..setUint8(32, slotCount)
      ..setUint32(33, slotBitmap, Endian.little)
      ..setUint8(37, slotFault);
  }
  return data.buffer.asUint8List();
}

Uint8List _workflowData({
  required int dataKind,
  int code = 0,
  int flags = 2,
  int journal = 2,
  int phase = 13,
  int generation = 40000,
  int ttCode = 0,
  int before = 3,
  int after = 3,
  int display = 3,
  int modeValid = 7,
  int mappingCode = 0,
  int mappingWrites = 0,
  int mismatchIndex = 0,
  int mismatchSub = 0,
  bool ownerReleased = false,
  bool quarantine = false,
  bool frameFault = false,
}) =>
    (ByteData(24)
          ..setUint8(0, 1)
          ..setUint8(1, dataKind)
          ..setUint8(2, code)
          ..setUint8(3, flags)
          ..setUint8(4, journal)
          ..setUint8(5, phase)
          ..setUint16(6, ttCode, Endian.little)
          ..setUint32(8, generation, Endian.little)
          ..setInt8(12, before)
          ..setInt8(13, after)
          ..setInt8(14, display)
          ..setUint8(15, modeValid)
          ..setUint8(16, mappingCode)
          ..setUint8(17, mappingWrites)
          ..setUint16(18, mismatchIndex, Endian.little)
          ..setUint8(20, mismatchSub)
          ..setUint8(21, ownerReleased ? 1 : 0)
          ..setUint8(22, quarantine ? 1 : 0)
          ..setUint8(23, frameFault ? 1 : 0))
        .buffer
        .asUint8List();

Uint8List _sameBootData({
  int stage = 0,
  int reason = 0,
  int storedReason = 0,
  int generation = 34335,
  BigInt? failedSession,
  int epoch = 7,
  int? nicEpoch,
  bool terminationValid = true,
  bool previousOwnerReleased = true,
  bool pending = true,
  bool attempted = false,
  int proof = 0,
  bool quarantine = true,
  bool frameFault = true,
  bool alValid = false,
  int alState = 2,
  bool sdoValid = false,
  int alarm = 0,
  int statusword = 0x40,
  int controlword = 0,
  int target = 0,
  int velocity = 0,
  int position = 123,
}) {
  final data = ByteData(168)
    ..setUint8(0, 1)
    ..setUint8(1, stage)
    ..setUint8(2, reason)
    ..setUint8(3, storedReason)
    ..setUint32(4, generation, Endian.little)
    ..setUint32(16, epoch, Endian.little)
    ..setUint64(20, stage == 0 ? 0 : 1000000, Endian.little)
    ..setUint8(28, terminationValid ? 1 : 0)
    ..setUint8(29, previousOwnerReleased ? 1 : 0)
    ..setUint8(30, 10)
    ..setUint8(31, pending ? 1 : 0)
    ..setUint8(32, attempted ? 1 : 0)
    ..setUint8(33, proof)
    ..setUint8(34, quarantine ? 1 : 0)
    ..setUint8(35, frameFault ? 1 : 0)
    ..setUint32(36, nicEpoch ?? epoch, Endian.little)
    ..setUint8(40, stage == 5 ? 10 : 2)
    ..setUint8(41, 1)
    ..setUint8(42, 3);
  final bytes = data.buffer.asUint8List();
  bytes.setRange(8, 16, ServoPayload.u64(failedSession ?? BigInt.from(9)));
  final values = [
    alState,
    alarm,
    statusword,
    controlword,
    target,
    velocity,
    position,
  ];
  for (var index = 0; index < values.length; ++index) {
    final offset = 56 + index * 16;
    final valid = index == 0 ? alValid : sdoValid;
    data
      ..setUint32(offset, values[index] & 0xffffffff, Endian.little)
      ..setUint8(offset + 6, valid ? 1 : 0)
      ..setUint8(offset + 7, !valid ? 0 : (index == 0 ? 1 : 2))
      ..setUint64(offset + 8, valid ? 1000500 + index * 100 : 0, Endian.little);
  }
  return bytes;
}

class _FakeTransport implements ServoTransport {
  final _results = StreamController<List<int>>.broadcast(sync: true);
  final _disconnections = StreamController<void>.broadcast(sync: true);
  final _assembly = ServoReassembler();
  final requests = <ServoMessage>[];
  final rawPackets = <List<int>>[];
  final values = <int, int>{0x2002: 0x11, 0x2101: 1150, 0x2004: 73};
  final saved = <BigInt, (int, int, int)>{};
  void Function(ServoMessage)? handle;
  int features = 0x7f, minor = 2, state = 2, evidence = 0x17, owner = 0;
  int maxMessage = 220, motorLimitMrpm = 450000;
  List<int> preparationExtra = const [], recoveryExtra = const [];
  List<int> sameBootStatusExtra = const [],
      sameBootObserveExtra = const [],
      sameBootRestoreExtra = const [];
  int driveError = 0, statusword = 0;
  int controlword = 0, targetRaw = 0;
  BigInt infoBoot = _boot, statusBoot = _boot, statusToken = _authority;
  String id = 'test-device';
  int feedbackAgeUs = 1000, wkcWire = 3;
  int ratioN = 10, ratioD = 1;
  bool subscribed = false, closed = false;
  int? restoreKind;
  bool failWriteWithBackup = false;
  Completer<void>? blockedWrite;
  bool statusReadsPrepared = false;
  List<int>? statusOverride;
  Object? statusReadFailure;
  void Function()? beforeStatusRead;
  final operations = <String>[];
  int summaryBusyReplies = 0;
  @override
  String get deviceName => 'Test AC servo';
  @override
  String get deviceId => id;
  @override
  Stream<List<int>> get results => _results.stream;
  @override
  Stream<void> get disconnections => _disconnections.stream;
  @override
  Future<void> open() async {}
  @override
  Future<void> close() async {
    closed = true;
  }

  @override
  Future<void> subscribeResults() async {
    subscribed = true;
  }

  @override
  Future<void> prepareStatusReads() async {
    operations.add('prepareStatusReads');
    statusReadsPrepared = true;
  }

  @override
  Future<List<int>> readInfo() async => [
    2,
    minor,
    ...ServoPayload.u16(maxMessage),
    ...ServoPayload.u64(infoBoot),
    ...ServoPayload.u32(features),
    ...ServoPayload.u32(motorLimitMrpm),
  ];
  List<int> statusBytes() {
    final payload = ByteData(64)
      ..setUint8(0, state)
      ..setUint8(1, owner)
      ..setUint16(2, evidence, Endian.little)
      ..setUint64(4, 9, Endian.little)
      ..setUint32(12, 50, Endian.little)
      ..setUint64(16, 1000000, Endian.little)
      ..setUint32(24, feedbackAgeUs, Endian.little)
      ..setInt32(28, targetRaw, Endian.little)
      ..setUint32(48, ratioN, Endian.little)
      ..setUint32(52, ratioD, Endian.little)
      ..setUint16(56, controlword, Endian.little)
      ..setUint16(58, statusword, Endian.little)
      ..setUint16(60, driveError, Endian.little)
      ..setUint16(62, wkcWire, Endian.little);
    return ServoMessage(
      kind: 4,
      opcode: 4,
      requestId: 0,
      boot: statusBoot,
      token: statusToken,
      payload: payload.buffer.asUint8List(),
    ).encode();
  }

  @override
  Future<List<int>> readStatus() async {
    expect(
      statusReadsPrepared,
      isTrue,
      reason: 'STATUS notification must be disabled before the first read',
    );
    operations.add('readStatus');
    beforeStatusRead?.call();
    if (statusReadFailure != null) throw statusReadFailure!;
    return statusOverride ?? statusBytes();
  }

  @override
  Future<void> writeCommand(List<int> packet) async {
    if (blockedWrite != null) await blockedWrite!.future;
    expect(
      subscribed,
      isTrue,
      reason: 'Result indications must be subscribed before commands',
    );
    rawPackets.add(List.of(packet));
    final raw = _assembly.add(packet);
    if (raw == null) return;
    final request = ServoMessage.decode(raw);
    requests.add(request);
    (handle ?? autoRespond)(request);
  }

  void respond(
    ServoMessage request, {
    int kind = 2,
    int code = 0,
    BigInt? token,
    BigInt? boot,
    int? opcode,
    int? requestId,
    List<int> extra = const [],
    int? responseState,
    int? responseEvidence,
    int? responseSession,
    int? responseOwner,
  }) {
    final response = ServoMessage(
      kind: kind,
      opcode: opcode ?? request.opcode,
      requestId: requestId ?? request.requestId,
      boot: boot ?? request.boot,
      token:
          token ??
          (request.opcode == 1
              ? _authority
              : request.opcode == 2
              ? BigInt.zero
              : request.token),
      status: code,
      payload: [
        ..._prefix(
          state: responseState ?? state,
          evidence: responseEvidence ?? evidence,
          owner: responseOwner ?? (request.opcode == 2 ? 0 : 1),
          session: responseSession ?? 9,
        ),
        ...extra,
      ],
    );
    for (final part in ServoFragmenter.fragment(
      response.encode(),
      messageId: 1000 + request.requestId,
    )) {
      _results.add(part);
    }
  }

  void autoRespond(ServoMessage request) {
    switch (request.opcode) {
      case 1:
        owner = 1;
        statusToken = _authority;
        respond(request, extra: ServoPayload.u32(0));
      case 2:
        owner = 0;
        statusToken = BigInt.zero;
        respond(request);
      case 0x10:
        state = 2;
        evidence = 7;
        respond(request);
      case 0x22:
        state = 7;
        respond(
          request,
          extra: [...ServoPayload.i32(50000), ...ServoPayload.i32(1)],
        );
      case 0x23:
        state = 4;
        evidence = 15;
        respond(request);
      case 0x21:
        respond(
          request,
          extra: [
            ...request.payload,
            ...ServoPayload.i32(50000),
            ...ServoPayload.i32(1),
          ],
        );
      case 0x60:
        respond(request);
      case 0x50:
        state = 2;
        evidence = 7;
        owner = 1;
        driveError = 0;
        statusword = 0;
        respond(request, extra: recoveryExtra);
      case 0x51:
        respond(request, extra: preparationExtra);
      case 0x56:
        respond(request, extra: sameBootStatusExtra);
      case 0x57:
        if (request.payload[0] == 0) {
          respond(request, extra: sameBootObserveExtra);
          sameBootStatusExtra = sameBootObserveExtra;
        } else {
          state = 2;
          evidence = 7;
          driveError = 0;
          statusword = 0;
          controlword = 0;
          targetRaw = 0;
          final generation = ByteData.sublistView(
            Uint8List.fromList(sameBootRestoreExtra),
          ).getUint32(4, Endian.little);
          preparationExtra = _preparationData(
            journal: 2,
            phase: 13,
            generation: generation + 1,
          );
          respond(request, extra: sameBootRestoreExtra);
          sameBootStatusExtra = sameBootRestoreExtra;
        }
      case 0x61:
        if (summaryBusyReplies > 0) {
          summaryBusyReplies--;
          respond(request, kind: 3, code: 6);
        } else {
          respond(
            request,
            extra: [
              ...ServoPayload.u32(10),
              ...ServoPayload.u32(10),
              ...ServoPayload.u32(10),
              ...ServoPayload.u32(0),
              ...ServoPayload.u32(0),
            ],
          );
        }
      case 0x30:
        final p = ByteData.sublistView(request.payload);
        ratioN = p.getUint32(0, Endian.little);
        ratioD = p.getUint32(4, Endian.little);
        respond(request, extra: request.payload);
      case 0x40:
        final index = ByteData.sublistView(
          request.payload,
        ).getUint16(0, Endian.little);
        final value = values[index] ?? 20;
        final metadata = ByteData(14)
          ..setInt32(0, value, Endian.little)
          ..setInt32(4, 0, Endian.little)
          ..setInt32(8, index == 0x2002 ? 34 : 20000, Endian.little)
          ..setUint8(
            12,
            index == 0x2002
                ? 6
                : index == 0x2004
                ? 7
                : 2,
          )
          ..setUint8(13, 1);
        respond(request, extra: metadata.buffer.asUint8List());
      case 0x41:
        final p = ByteData.sublistView(request.payload);
        final index = p.getUint16(0, Endian.little);
        final expected = p.getUint32(3, Endian.little);
        final value = p.getUint32(7, Endian.little);
        expect(expected, values[index] ?? 20);
        values[index] = value;
        final id = BigInt.from(saved.length + 1);
        saved[id] = (index, expected, value);
        respond(
          request,
          kind: failWriteWithBackup ? 3 : 2,
          code: failWriteWithBackup ? 16 : 0,
          extra: [
            ...ServoPayload.u64(id),
            ...ServoPayload.u32(expected),
            ...ServoPayload.u32(value),
          ],
        );
      case 0x43:
        final id = _read64(request.payload);
        final entry = saved[id]!;
        final current = values[entry.$1]!;
        final kind =
            restoreKind ??
            (current == entry.$2
                ? 0
                : current == entry.$3
                ? 1
                : 2);
        respond(request, extra: [kind, ...ServoPayload.u32(current)]);
      case 0x44:
        final entry = saved[_read64(request.payload)]!;
        values[entry.$1] = entry.$2;
        respond(request, extra: [1, ...ServoPayload.u32(entry.$2)]);
      case 5:
        respond(request, extra: [2, 0, 0, 0, 0]);
      default:
        throw StateError('Unexpected request ${request.opcode}');
    }
  }

  static BigInt _read64(List<int> bytes) => BigInt.from(
    ByteData.sublistView(Uint8List.fromList(bytes)).getUint32(0, Endian.little),
  );
}

class _PacketCapTransport extends _FakeTransport
    implements ServoCommandPacketTransport {
  _PacketCapTransport(this.maxCommandPacketLength);

  @override
  final int maxCommandPacketLength;
  Object? writeFailure;
  int writeAttempts = 0;

  @override
  Future<void> writeCommand(List<int> packet) async {
    ++writeAttempts;
    if (writeFailure != null) {
      rawPackets.add(List.of(packet));
      throw writeFailure!;
    }
    await super.writeCommand(packet);
  }
}

class _DiagnosticWriteTransport extends _FakeTransport
    implements ServoCommandPacketTransport {
  _DiagnosticWriteTransport({this.maxCommandPacketLength = 232});
  @override
  final int maxCommandPacketLength;
  int? failOpcode;
  int failFragment = 1;
  int _opcode = 0, _fragment = 0;
  final failure = PlatformException(
    code: 'writeCharacteristic',
    message: 'android-code: 14 | GATT_UNLIKELY',
  );

  @override
  Future<void> writeCommand(List<int> packet) async {
    final bytes = ByteData.sublistView(Uint8List.fromList(packet));
    if (bytes.getUint16(8, Endian.little) == 0) {
      _opcode = bytes.getUint16(14, Endian.little);
      _fragment = 0;
    }
    _fragment++;
    if (_opcode == failOpcode && _fragment == failFragment) {
      rawPackets.add(List.of(packet));
      throw failure;
    }
    await super.writeCommand(packet);
  }
}

class _WorkflowTransport extends _FakeTransport {
  _WorkflowTransport() {
    features = 0x7fff;
    minor = 3;
    state = 0;
    evidence = 0;
    feedbackAgeUs = 0xffffffff;
    statusToken = BigInt.zero;
    updateDone();
  }

  int mode = 8, displayedMode = 8, journalGeneration = 40000;
  int queriedRatioN = 10, queriedRatioD = 1;
  bool legacyMapping = true;

  void updateDone({int seed = 1}) {
    preparationExtra = _preparationData(
      journal: 2,
      phase: 13,
      generation: journalGeneration,
      seed: seed,
    );
  }

  @override
  void autoRespond(ServoMessage request) {
    switch (request.opcode) {
      case 0x31:
        respond(
          request,
          extra: [
            ...ServoPayload.u32(queriedRatioN),
            ...ServoPayload.u32(queriedRatioD),
          ],
        );
      case 0x10:
        state = 2;
        evidence = 7;
        ++journalGeneration;
        updateDone();
        respond(request);
      case 0x50:
        state = 2;
        evidence = 7;
        ++journalGeneration;
        updateDone();
        respond(
          request,
          extra: _workflowData(dataKind: 1, ownerReleased: true),
        );
      case 0x23:
        state = 4;
        evidence = 15;
        ++journalGeneration;
        updateDone();
        respond(request);
      case 0x12:
        state = 5;
        evidence = 0x11;
        feedbackAgeUs = 1000;
        controlword = 0;
        targetRaw = 0;
        statusword = 0x0650;
        driveError = 0;
        respond(request);
      case 0x20:
        state = 6;
        evidence = 0x10;
        controlword = 0x000f;
        statusword = 0x0637;
        respond(request);
      case 0x21:
        if (state == 6 && request.payload.every((byte) => byte == 0)) {
          targetRaw = 0;
          respond(request, extra: List<int>.filled(12, 0));
        } else {
          super.autoRespond(request);
        }
      case 0x52:
        respond(
          request,
          extra: _workflowData(
            dataKind: 2,
            before: mode,
            after: mode,
            display: displayedMode,
          ),
        );
      case 0x53:
        final before = mode;
        mode = 3;
        displayedMode = 3;
        respond(
          request,
          extra: _workflowData(
            dataKind: 2,
            before: before,
            modeValid: before == 3 ? 7 : 15,
          ),
        );
      case 0x54:
        final apply = request.payload.single == 1;
        final changed = apply && legacyMapping;
        if (changed) legacyMapping = false;
        respond(
          request,
          extra: _workflowData(
            dataKind: 3,
            flags: legacyMapping ? 0x12 : 0x0a,
            mappingCode: legacyMapping ? 1 : (changed ? 6 : 0),
            mappingWrites: changed ? 20 : 0,
          ),
        );
      case 0x55:
        state = 4;
        evidence = 7;
        ++journalGeneration;
        updateDone();
        respond(request, extra: _workflowData(dataKind: 4, flags: 0x2a));
      default:
        super.autoRespond(request);
    }
  }
}

class _HookedWorkflowTransport extends _WorkflowTransport {
  void Function(List<int> packet)? afterPacket;

  @override
  Future<void> writeCommand(List<int> packet) async {
    await super.writeCommand(packet);
    afterPacket?.call(packet);
  }
}

class _BudgetWorkflowTransport extends _WorkflowTransport {
  @override
  void autoRespond(ServoMessage request) {
    if (request.opcode == 0x41 && saved.length >= 16) {
      respond(request, kind: 3, code: 19);
      return;
    }
    super.autoRespond(request);
  }
}

class _DeferredSpeedProfileStore implements ServoSpeedProfilesStore {
  final pending = Completer<Map<ServoSpeedPreset, ServoSpeedProfile>>();
  final devices = <String>[];
  @override
  Future<Map<ServoSpeedPreset, ServoSpeedProfile>> load(String deviceId) {
    devices.add(deviceId);
    return pending.future;
  }

  @override
  Future<void> save(String deviceId, ServoSpeedProfile profile) async {}
  @override
  Future<void> remove(String deviceId, ServoSpeedPreset preset) async {}
}

class _ButtonSpeedsStore implements ServoButtonSpeedsStore {
  _ButtonSpeedsStore([Map<ServoSpeedPreset, int> initial = const {}])
    : values = {...initial};
  final Map<ServoSpeedPreset, int> values;
  final devices = <String>[];
  Completer<Map<ServoSpeedPreset, int>>? pending;
  Object? error;
  @override
  Future<Map<ServoSpeedPreset, int>> load(String deviceId) async {
    devices.add(deviceId);
    if (error != null) throw error!;
    return pending == null ? Map.unmodifiable(values) : pending!.future;
  }

  @override
  Future<void> save(
    String deviceId,
    ServoSpeedPreset preset,
    int microRpm,
  ) async {
    values[preset] = microRpm;
  }

  @override
  Future<void> remove(String deviceId, ServoSpeedPreset preset) async {
    values.remove(preset);
  }
}

class _DelayedProfileStatusTransport extends _BudgetWorkflowTransport {
  bool holdNextStatus = false;
  Completer<List<int>>? heldStatus;
  @override
  Future<List<int>> readStatus() {
    if (holdNextStatus) {
      holdNextStatus = false;
      heldStatus = Completer<List<int>>();
      return heldStatus!.future;
    }
    return super.readStatus();
  }
}

class _WorkflowTelemetryTransport extends _HookedWorkflowTransport
    implements ServoTelemetryTransport {
  final samples = StreamController<List<int>>.broadcast(sync: true);

  @override
  Stream<List<int>> get telemetry => samples.stream;
  @override
  int get telemetryMtu => 185;
  @override
  bool get telemetryAvailable => true;

  @override
  Future<void> subscribeTelemetry(bool enabled) async {
    operations.add('telemetry:$enabled');
  }
}

class _HighRateHookController extends AcServoController {
  _HighRateHookController({
    required ServoInitializationStore initializationStore,
  }) : super(
         initializationStore: initializationStore,
         faultRecoveryStore: _MemoryFaultRecoveryStore(),
         pollStatus: false,
       );

  void Function()? onHighRateRead;

  @override
  bool get highRateAvailable {
    onHighRateRead?.call();
    return super.highRateAvailable;
  }
}

class _TelemetryTransport extends _FakeTransport
    implements ServoTelemetryTransport {
  final samples = StreamController<List<int>>.broadcast(sync: true);
  int mtu = 185;
  bool available = true;
  bool notifyEnabled = false;
  bool failSubscribe = false;
  Object? failArmWrite;
  @override
  Stream<List<int>> get telemetry => samples.stream;
  @override
  int get telemetryMtu => mtu;
  @override
  bool get telemetryAvailable => available;
  @override
  Future<void> subscribeTelemetry(bool enabled) async {
    if (failSubscribe) throw StateError('Notify subscription failed');
    notifyEnabled = enabled;
    operations.add('telemetry:$enabled');
  }

  @override
  Future<void> writeCommand(List<int> packet) async {
    final before = requests.length;
    await super.writeCommand(packet);
    if (requests.length > before &&
        requests.last.opcode == 0x60 &&
        failArmWrite != null) {
      throw failArmWrite!;
    }
  }
}

class _MemoryFaultRecoveryStore implements ServoFaultRecoveryStore {
  final attempted = <String>{};
  final calls = <(String, BigInt)>[];
  Completer<void>? barrier;
  Object? failure;

  @override
  Future<bool> reserveAttempt({
    required String deviceId,
    required BigInt boot,
  }) async {
    calls.add((deviceId, boot));
    await barrier?.future;
    if (failure != null) throw failure!;
    return attempted.add('$deviceId|$boot');
  }
}

class _MemorySameBootRecoveryStore implements ServoSameBootRecoveryStore {
  final attempted = <String>{};
  final calls = <(String, BigInt, int)>[];
  Completer<void>? barrier;
  Object? failure;

  @override
  Future<bool> reserveStep({
    required String deviceId,
    required BigInt boot,
    required int action,
  }) async {
    calls.add((deviceId, boot, action));
    await barrier?.future;
    if (failure != null) throw failure!;
    return attempted.add('$deviceId|$boot|$action');
  }
}

class _MemoryInitializationStore implements ServoInitializationStore {
  final attempted = <String>{};
  final calls = <(String, BigInt)>[];
  final completed = <(String, BigInt)>[];
  Object? failure;
  Completer<void>? barrier;

  @override
  Future<bool> reserveAttempt({
    required String deviceId,
    required BigInt boot,
  }) async {
    calls.add((deviceId, boot));
    await barrier?.future;
    if (failure != null) throw failure!;
    return attempted.add('$deviceId|$boot');
  }

  @override
  Future<void> completeAttempt({
    required String deviceId,
    required BigInt boot,
  }) async {
    completed.add((deviceId, boot));
    attempted.remove('$deviceId|$boot');
  }
}

List<int> _telemetryPacket({
  BigInt? boot,
  int session = 9,
  int cycle = 1,
  int wkc = 3,
  int driveError = 0,
  int beginUs = 1000000,
  int? rxUs,
}) {
  final b = ByteData(48)
    ..setUint64(0, session, Endian.little)
    ..setUint32(8, cycle, Endian.little)
    ..setUint64(12, beginUs, Endian.little)
    ..setUint64(20, rxUs ?? beginUs + 500, Endian.little)
    ..setUint16(28, 15, Endian.little)
    ..setInt32(30, 6990507, Endian.little)
    ..setInt32(34, 6990507, Endian.little)
    ..setInt32(38, 8388608, Endian.little)
    ..setUint16(42, 0x0627, Endian.little)
    ..setUint16(44, driveError, Endian.little)
    ..setUint16(46, wkc & 0xffff, Endian.little);
  return ServoFragmenter.fragment(
    ServoMessage(
      kind: 4,
      opcode: 0x60,
      requestId: 0,
      boot: boot ?? _boot,
      token: BigInt.zero,
      payload: b.buffer.asUint8List(),
    ).encode(),
    messageId: cycle,
    maxPacketLength: 88,
  ).single;
}

void main() {
  late AcServoController controller;
  late _FakeTransport transport;
  setUp(() async {
    transport = _FakeTransport();
    controller = AcServoController(automaticFaultRecovery: false);
    await controller.connectTransport(transport);
  });
  tearDown(() {
    controller.dispose();
  });

  group('automatic FAULT recovery', () {
    Future<void> waitUntil(bool Function() complete) async {
      for (var count = 0; count < 400 && !complete(); ++count) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      expect(
        complete(),
        isTrue,
        reason: 'automatic recovery did not reach the expected state',
      );
    }

    _FakeTransport faultTransport() => _FakeTransport()
      ..state = 10
      ..owner = 0
      ..statusToken = BigInt.zero
      ..evidence = 0;

    Future<void> connectFault(
      _MemoryFaultRecoveryStore store, {
      _FakeTransport? next,
      Duration Function(int opcode)? timeoutFor,
      ServoSameBootRecoveryStore? sameBootRecoveryStore,
    }) async {
      controller.dispose();
      transport = next ?? faultTransport();
      controller = AcServoController(
        automaticFaultRecovery: true,
        faultRecoveryStore: store,
        sameBootRecoveryStore: sameBootRecoveryStore,
        timeoutFor: timeoutFor,
      );
      await controller.connectTransport(transport);
    }

    void expectOnlyRecovery() {
      expect(transport.requests.map((request) => request.opcode), [1, 0x50]);
      expect(transport.requests.last.payload, isEmpty);
      expect(controller.lastResult?.opcode, isNot(0x50));
      expect(controller.stopConfirmed, isFalse);
      expect(controller.stopInitializationRecovered, isFalse);
    }

    group('same boot staged resynchronization', () {
      _FakeTransport resynchronizationTransport({
        bool initObservation = false,
      }) => faultTransport()
        ..features = 0xfff
        ..minor = 3
        ..driveError = 0x5441
        ..statusword = 0x06b8
        ..feedbackAgeUs = 0xffffffff
        ..preparationExtra = _preparationData(
          quarantine: 1,
          effectiveFault: 1,
          seed: 1,
          rawFrame: 1,
          slotCount: 1,
          slotBitmap: 0x400,
          slotFault: 1,
        )
        ..recoveryExtra = _preparationData(
          extended: false,
          dataKind: 1,
          flags: 2,
          journal: 2,
          phase: 13,
        )
        ..sameBootStatusExtra = _sameBootData()
        ..sameBootObserveExtra = _sameBootData(
          stage: 3,
          attempted: true,
          epoch: 8,
          alValid: true,
          alState: initObservation ? 1 : 2,
          sdoValid: !initObservation,
        )
        ..sameBootRestoreExtra = _sameBootData(
          stage: 5,
          attempted: true,
          epoch: 8,
          proof: 7,
          quarantine: false,
          frameFault: false,
          alValid: true,
          alState: 1,
        );

      Future<_MemoryFaultRecoveryStore> connectResynchronization(
        _MemorySameBootRecoveryStore steps, {
        _FakeTransport? next,
        Duration Function(int)? timeoutFor,
      }) async {
        final legacy = _MemoryFaultRecoveryStore();
        await connectFault(
          legacy,
          next: next ?? resynchronizationTransport(),
          sameBootRecoveryStore: steps,
          timeoutFor: timeoutFor,
        );
        return legacy;
      }

      Future<void> waitSettled() => waitUntil(
        () =>
            controller.sameBootStatus != null &&
            !controller.sameBootBusy &&
            !controller.faultRecoveryInProgress,
      );

      List<int> actions(_FakeTransport next) => next.requests
          .where((request) => request.opcode == 0x57)
          .map((request) => request.payload[0])
          .toList();

      for (final initObservation in [false, true]) {
        test(
          'bound same-boot ${initObservation ? "INIT" : "PRE-OP"} observation restores, proves DONE and releases without START',
          () async {
            final steps = _MemorySameBootRecoveryStore();
            final next = resynchronizationTransport(
              initObservation: initObservation,
            );
            next.handle = (request) {
              if (request.opcode == 0x56) expect(steps.calls, isEmpty);
              if (request.opcode == 0x57) {
                final action = request.payload[0];
                expect(request.payload, [
                  action,
                  ...ServoPayload.u64(BigInt.from(9)),
                  ...ServoPayload.u32(34335),
                  ...ServoPayload.u32(action == 0 ? 7 : 8),
                ]);
                expect(steps.attempted, contains('test-device|$_boot|$action'));
              }
              next.autoRespond(request);
            };
            final legacy = await connectResynchronization(steps, next: next);
            await waitUntil(() => controller.faultRecoverySucceeded);
            expect(next.requests.map((request) => request.opcode), [
              1,
              0x51,
              0x56,
              0x57,
              0x57,
              0x51,
              2,
            ]);
            expect(actions(next), [0, 1]);
            expect(steps.calls.map((entry) => entry.$3), [0, 1]);
            expect(legacy.calls, isEmpty);
            expect(controller.sameBootStatus!.stage, 5);
            expect(controller.sameBootStatus!.proof, 7);
            expect(controller.preparationStatus!.journal, 2);
            expect(controller.preparationStatus!.generation, 34336);
            expect(controller.status!.state, 2);
            expect(controller.status!.owner, 0);
            expect(controller.status!.token, BigInt.zero);
            expect(controller.token, BigInt.zero);
            expect(controller.status!.feedbackValid, isFalse);
            expect(controller.lastResult?.opcode, isNot(isIn([0x56, 0x57])));
            expect(
              next.requests.where(
                (request) =>
                    [0x10, 0x22, 0x23, 0x50, 0x60].contains(request.opcode),
              ),
              isEmpty,
            );
          },
        );
      }

      test(
        'sequential velocity observation does not introduce an app standstill threshold',
        () async {
          final next = resynchronizationTransport()
            ..sameBootObserveExtra = _sameBootData(
              stage: 3,
              attempted: true,
              epoch: 8,
              alValid: true,
              sdoValid: true,
              velocity: 99999,
            );
          await connectResynchronization(
            _MemorySameBootRecoveryStore(),
            next: next,
          );
          await waitUntil(() => controller.faultRecoverySucceeded);
          expect(actions(next), [0, 1]);
        },
      );

      test('bit11-absent firmware never receives SAMEBOOT commands', () async {
        final steps = _MemorySameBootRecoveryStore();
        final next = resynchronizationTransport()..features = 0x7ff;
        final legacy = await connectResynchronization(steps, next: next);
        await waitUntil(
          () =>
              controller.preparationStatus != null &&
              !controller.faultRecoveryInProgress,
        );
        expect(next.requests.map((request) => request.opcode), [1, 0x51]);
        expect(steps.calls, isEmpty);
        expect(legacy.calls, isEmpty);
        expect(controller.sameBootStatus, isNull);
      });

      test(
        'a too-small advertised message capacity cannot execute SAMEBOOT requests',
        () async {
          final steps = _MemorySameBootRecoveryStore();
          final next = resynchronizationTransport()..maxMessage = 207;
          final legacy = await connectResynchronization(steps, next: next);
          await waitUntil(
            () =>
                controller.faultRecoveryState ==
                ServoFaultRecoveryState.blocked,
          );
          expect(
            next.requests.where(
              (request) => [0x56, 0x57].contains(request.opcode),
            ),
            isEmpty,
          );
          expect(steps.calls, isEmpty);
          expect(legacy.calls, isEmpty);
          expect(controller.faultRecoveryNote, contains('208'));
        },
      );

      final invalidBindings = <String, Uint8List>{
        'unobserved termination': _sameBootData(terminationValid: false),
        'owner not returned': _sameBootData(previousOwnerReleased: false),
        'different ACTIVE generation': _sameBootData(generation: 34334),
        'different failed session': _sameBootData(
          failedSession: BigInt.from(10),
        ),
        'invalid epoch': _sameBootData(epoch: 0),
        'different NIC epoch': _sameBootData(nicEpoch: 8),
        'attempt already used': _sameBootData(attempted: true),
        'OBSERVED from another controller': _sameBootData(
          stage: 3,
          attempted: true,
          epoch: 8,
          alValid: true,
          sdoValid: true,
        ),
      };
      for (final scenario in invalidBindings.entries) {
        test(
          '${scenario.key} does not reserve or execute a same-boot step',
          () async {
            final steps = _MemorySameBootRecoveryStore();
            final next = resynchronizationTransport()
              ..sameBootStatusExtra = scenario.value;
            final legacy = await connectResynchronization(steps, next: next);
            await waitSettled();
            expect(next.requests.map((request) => request.opcode), [
              1,
              0x51,
              0x56,
            ]);
            expect(steps.calls, isEmpty);
            expect(legacy.calls, isEmpty);
            expect(controller.faultRecoverySucceeded, isFalse);
          },
        );
      }

      for (final scenario in [
        'same epoch',
        'session changed',
        'generation changed',
      ]) {
        test('action0 $scenario cannot authorize action1', () async {
          final steps = _MemorySameBootRecoveryStore();
          final next = resynchronizationTransport()
            ..sameBootObserveExtra = _sameBootData(
              stage: 3,
              attempted: true,
              epoch: scenario == 'same epoch' ? 7 : 8,
              failedSession: BigInt.from(
                scenario == 'session changed' ? 10 : 9,
              ),
              generation: scenario == 'generation changed' ? 34336 : 34335,
              alValid: true,
              sdoValid: true,
            );
          final legacy = await connectResynchronization(steps, next: next);
          await waitSettled();
          expect(actions(next), [0]);
          expect(steps.calls.map((entry) => entry.$3), [0]);
          expect(legacy.calls, isEmpty);
          expect(controller.faultRecoverySucceeded, isFalse);
        });
      }

      final unsafeObservations = <String, Uint8List>{
        'unsupported AL': _sameBootData(
          stage: 3,
          attempted: true,
          epoch: 8,
          alValid: true,
          alState: 8,
          sdoValid: true,
        ),
        'PRE-OP missing SDO': _sameBootData(
          stage: 3,
          attempted: true,
          epoch: 8,
          alValid: true,
        ),
        'new alarm': _sameBootData(
          stage: 3,
          attempted: true,
          epoch: 8,
          alValid: true,
          sdoValid: true,
          alarm: 0x5441,
        ),
        'Enabled statusword': _sameBootData(
          stage: 3,
          attempted: true,
          epoch: 8,
          alValid: true,
          sdoValid: true,
          statusword: 0x27,
        ),
        'nonzero Controlword': _sameBootData(
          stage: 3,
          attempted: true,
          epoch: 8,
          alValid: true,
          sdoValid: true,
          controlword: 15,
        ),
        'nonzero target': _sameBootData(
          stage: 3,
          attempted: true,
          epoch: 8,
          alValid: true,
          sdoValid: true,
          target: 1,
        ),
      };
      for (final scenario in unsafeObservations.entries) {
        test(
          '${scenario.key} blocks restore after the one observation action',
          () async {
            final steps = _MemorySameBootRecoveryStore();
            final next = resynchronizationTransport()
              ..sameBootObserveExtra = scenario.value;
            final legacy = await connectResynchronization(steps, next: next);
            await waitSettled();
            expect(actions(next), [0]);
            expect(steps.calls.map((entry) => entry.$3), [0]);
            expect(legacy.calls, isEmpty);
            expect(controller.faultRecoverySucceeded, isFalse);
          },
        );
      }

      for (final failingAction in [0, 1]) {
        test(
          'action$failingAction failure stops the staged workflow without old RECOVER fallback',
          () async {
            final steps = _MemorySameBootRecoveryStore();
            final next = resynchronizationTransport();
            next.handle = (request) {
              if (request.opcode == 0x57 &&
                  request.payload[0] == failingAction) {
                final data = _sameBootData(
                  stage: 6,
                  reason: 10,
                  storedReason: 10,
                  attempted: true,
                  epoch: failingAction == 0 ? 7 : 8,
                );
                next.sameBootStatusExtra = data;
                next.respond(request, kind: 3, code: 15, extra: data);
              } else {
                next.autoRespond(request);
              }
            };
            final legacy = await connectResynchronization(steps, next: next);
            await waitSettled();
            expect(actions(next), failingAction == 0 ? [0] : [0, 1]);
            expect(
              next.requests.where(
                (request) => [0x50, 0x22, 0x10].contains(request.opcode),
              ),
              isEmpty,
            );
            expect(legacy.calls, isEmpty);
            expect(controller.faultRecoverySucceeded, isFalse);
            expect(controller.sameBootStatus!.stage, 6);
            expect(controller.sameBootStatus!.message.status, 15);
            for (var count = 0; count < 3; ++count) {
              await controller.refreshStatus();
            }
            expect(actions(next), failingAction == 0 ? [0] : [0, 1]);
          },
        );

        test(
          'action$failingAction timeout stays unresolved and never repeats either step',
          () async {
            final steps = _MemorySameBootRecoveryStore();
            final next = resynchronizationTransport();
            next.handle = (request) {
              if (request.opcode == 0x57 &&
                  request.payload[0] == failingAction) {
                next.respond(request, kind: 1);
              } else {
                next.autoRespond(request);
              }
            };
            final legacy = await connectResynchronization(
              steps,
              next: next,
              timeoutFor: (opcode) =>
                  Duration(milliseconds: opcode == 0x57 ? 20 : 500),
            );
            await waitUntil(
              () =>
                  controller.faultRecoveryState ==
                      ServoFaultRecoveryState.unresolved &&
                  !controller.sameBootBusy,
            );
            expect(controller.unresolvedRequest!.opcode, 0x57);
            expect(actions(next), failingAction == 0 ? [0] : [0, 1]);
            for (var count = 0; count < 3; ++count) {
              await controller.refreshStatus();
            }
            expect(actions(next), failingAction == 0 ? [0] : [0, 1]);
            expect(legacy.calls, isEmpty);
            expect(controller.faultRecoverySucceeded, isFalse);
          },
        );
      }

      for (final failure in ['proof', 'STATUS', 'DONE generation', 'RELEASE']) {
        test('$failure cannot manufacture staged recovery success', () async {
          final steps = _MemorySameBootRecoveryStore();
          final next = resynchronizationTransport();
          var restoreSent = false;
          if (failure == 'proof') {
            next.sameBootRestoreExtra = _sameBootData(
              stage: 5,
              attempted: true,
              epoch: 8,
              proof: 0,
              quarantine: false,
              frameFault: false,
              alValid: true,
              alState: 1,
            );
          }
          next.handle = (request) {
            if (request.opcode == 2 && failure == 'RELEASE') {
              next.respond(request, kind: 3, code: 5, token: request.token);
              return;
            }
            if (request.opcode == 0x51 &&
                restoreSent &&
                failure == 'DONE generation') {
              next.preparationExtra = _preparationData(
                journal: 2,
                phase: 13,
                generation: 34335,
              );
            }
            next.autoRespond(request);
            if (request.opcode == 0x57 && request.payload[0] == 1) {
              restoreSent = true;
              if (failure == 'STATUS') next.state = 4;
            }
          };
          final legacy = await connectResynchronization(steps, next: next);
          await waitSettled();
          expect(actions(next), [0, 1]);
          expect(controller.faultRecoverySucceeded, isFalse);
          expect(legacy.calls, isEmpty);
          expect(
            next.requests.where(
              (request) => request.opcode == 0x50 || request.opcode == 0x22,
            ),
            isEmpty,
          );
        });
      }

      for (final freshFeedback in [false, true]) {
        test(
          '${freshFeedback ? "fresh valid" : "stale retained"} PDO alarm after restoration ${freshFeedback ? "blocks" : "preserves"} staged completion',
          () async {
            final steps = _MemorySameBootRecoveryStore();
            final next = resynchronizationTransport();
            next.handle = (request) {
              next.autoRespond(request);
              if (request.opcode == 0x57 && request.payload[0] == 1) {
                next
                  ..feedbackAgeUs = freshFeedback ? 1000 : 0xffffffff
                  ..evidence = freshFeedback ? 0x17 : 7
                  ..wkcWire = 3
                  ..driveError = 0x5441
                  ..statusword = 0x06b8
                  ..controlword = 15
                  ..targetRaw = 12345;
              }
            };
            final legacy = await connectResynchronization(steps, next: next);
            await waitSettled();
            expect(actions(next), [0, 1]);
            expect(controller.faultRecoverySucceeded, !freshFeedback);
            expect(
              next.requests.where((request) => request.opcode == 2),
              freshFeedback ? isEmpty : hasLength(1),
            );
            expect(controller.status!.driveError, 0x5441);
            expect(controller.status!.statusword, 0x06b8);
            for (var count = 0; count < 3; ++count) {
              await controller.refreshStatus();
            }
            expect(controller.faultRecoverySucceeded, !freshFeedback);
            expect(actions(next), [0, 1]);
            expect(legacy.calls, isEmpty);
            expect(
              next.requests.where(
                (request) => request.opcode == 0x50 || request.opcode == 0x22,
              ),
              isEmpty,
            );
          },
        );
      }

      test(
        'a consumed separate action0 budget prevents transmission without consuming the old budget',
        () async {
          final steps = _MemorySameBootRecoveryStore()
            ..attempted.add('test-device|$_boot|0');
          final next = resynchronizationTransport();
          final legacy = await connectResynchronization(steps, next: next);
          await waitSettled();
          expect(actions(next), isEmpty);
          expect(steps.calls.map((entry) => entry.$3), [0]);
          expect(legacy.calls, isEmpty);
          expect(controller.faultRecoverySucceeded, isFalse);
        },
      );

      test(
        'STOP during action0 fences action1 and preserves its final result after a late step reply',
        () async {
          final steps = _MemorySameBootRecoveryStore();
          final next = resynchronizationTransport();
          ServoMessage? observing;
          next.handle = (request) {
            if (request.opcode == 0x57) {
              observing = request;
              next.respond(request, kind: 1);
            } else {
              next.autoRespond(request);
            }
          };
          final legacy = await connectResynchronization(steps, next: next);
          await waitUntil(() => observing != null);
          await controller.stop();
          expect(controller.stopConfirmed, isTrue);
          next.respond(observing!, extra: next.sameBootObserveExtra);
          await waitUntil(
            () =>
                !controller.sameBootBusy && !controller.faultRecoveryInProgress,
          );
          expect(actions(next), [0]);
          expect(controller.lastResult!.opcode, 0x23);
          expect(controller.stopConfirmed, isTrue);
          expect(controller.faultRecoverySucceeded, isFalse);
          expect(legacy.calls, isEmpty);
          expect(steps.calls.map((entry) => entry.$3), [0]);
        },
      );

      test(
        'STOP waits for the held internal RELEASE, reacquires authority and keeps its result',
        () async {
          final steps = _MemorySameBootRecoveryStore();
          final next = resynchronizationTransport();
          ServoMessage? releasing;
          next.handle = (request) {
            if (request.opcode == 2) {
              releasing = request;
              next.respond(request, kind: 1, token: request.token);
            } else {
              next.autoRespond(request);
            }
          };
          await connectResynchronization(steps, next: next);
          await waitUntil(() => releasing != null);
          final stopping = controller.stop();
          await Future<void>.delayed(Duration.zero);
          expect(
            next.requests.where((request) => request.opcode == 0x23),
            isEmpty,
          );
          expect(
            next.requests.where((request) => request.opcode == 1),
            hasLength(1),
          );
          next.autoRespond(releasing!);
          await stopping;
          await waitUntil(() => !controller.sameBootBusy);
          expect(next.requests.map((request) => request.opcode), [
            1,
            0x51,
            0x56,
            0x57,
            0x57,
            0x51,
            2,
            1,
            0x23,
          ]);
          final freshClaim = next.requests.lastWhere(
            (request) => request.opcode == 1,
          );
          expect(freshClaim.token, BigInt.zero);
          expect(freshClaim.requestId, greaterThan(releasing!.requestId));
          expect(controller.stopConfirmed, isTrue);
          expect(controller.lastResult!.opcode, 0x23);
          expect(actions(next), [0, 1]);
          expect(controller.faultRecoverySucceeded, isFalse);
        },
      );

      test(
        'cached QUERY_RESULT and stored-status refresh after timeout do not resume automatic steps',
        () async {
          final steps = _MemorySameBootRecoveryStore();
          final next = resynchronizationTransport();
          next.handle = (request) {
            if (request.opcode == 0x57) {
              next.respond(request, kind: 1);
            } else if (request.opcode == 5) {
              next.sameBootStatusExtra = next.sameBootObserveExtra;
              next.respond(
                request,
                extra: [
                  2,
                  0,
                  0,
                  ...ServoPayload.u16(168),
                  ...next.sameBootObserveExtra,
                ],
              );
            } else {
              next.autoRespond(request);
            }
          };
          final legacy = await connectResynchronization(
            steps,
            next: next,
            timeoutFor: (opcode) =>
                Duration(milliseconds: opcode == 0x57 ? 20 : 500),
          );
          await waitUntil(
            () =>
                controller.faultRecoveryState ==
                    ServoFaultRecoveryState.unresolved &&
                !controller.sameBootBusy,
          );
          await controller.queryUnresolved();
          expect(controller.faultRecoverySucceeded, isFalse);
          expect(actions(next), [0]);
          await controller.refreshSameBootStatus();
          for (var count = 0; count < 3; ++count) {
            await controller.refreshStatus();
          }
          expect(controller.sameBootStatus!.stage, 3);
          expect(controller.faultRecoverySucceeded, isFalse);
          expect(actions(next), [0]);
          expect(steps.calls.map((entry) => entry.$3), [0]);
          expect(legacy.calls, isEmpty);
          expect(
            next.requests.where(
              (request) => [0x22, 0x50].contains(request.opcode),
            ),
            isEmpty,
          );
        },
      );

      test(
        'disconnect during action0 ignores the old reply on a new healthy connection',
        () async {
          final steps = _MemorySameBootRecoveryStore();
          final old = resynchronizationTransport();
          ServoMessage? observing;
          old.handle = (request) {
            if (request.opcode == 0x57) {
              observing = request;
              old.respond(request, kind: 1);
            } else {
              old.autoRespond(request);
            }
          };
          final legacy = await connectResynchronization(steps, next: old);
          await waitUntil(() => observing != null);
          await controller.disconnect();
          final next = resynchronizationTransport()..state = 2;
          transport = next;
          await controller.connectTransport(next);
          old.respond(observing!, extra: old.sameBootObserveExtra);
          await Future<void>.delayed(Duration.zero);
          expect(next.requests, isEmpty);
          expect(controller.sameBootStatus, isNull);
          expect(controller.faultRecoverySucceeded, isFalse);
          expect(legacy.calls, isEmpty);
        },
      );

      test(
        'only a genuinely unobserved cold context can use the independently eligible old RECOVER path',
        () async {
          final steps = _MemorySameBootRecoveryStore();
          final next = resynchronizationTransport()
            ..driveError = 0
            ..statusword = 0
            ..preparationExtra = _preparationData()
            ..sameBootStatusExtra = _sameBootData(
              terminationValid: false,
              previousOwnerReleased: false,
              generation: 0,
              failedSession: BigInt.zero,
              epoch: 0,
              pending: false,
            );
          final legacy = await connectResynchronization(steps, next: next);
          await waitUntil(() => controller.faultRecoverySucceeded);
          expect(
            next.requests.map((request) => request.opcode),
            containsAllInOrder([0x51, 0x56, 0x50]),
          );
          expect(actions(next), isEmpty);
          expect(steps.calls, isEmpty);
          expect(legacy.calls, hasLength(1));
        },
      );
    });

    group('advertised preparation preflight', () {
      _FakeTransport preparationTransport({int features = 0x3ff}) =>
          faultTransport()
            ..features = features
            ..minor = 3
            ..preparationExtra = _preparationData(
              extended: features & 0x200 != 0,
            )
            ..recoveryExtra = _preparationData(
              extended: false,
              dataKind: 1,
              flags: 2,
              journal: 2,
              phase: 13,
            );

      for (final features in [0x1ff, 0x3ff]) {
        test(
          'features 0x${features.toRadixString(16)} query preparation before reservation or RECOVER',
          () async {
            final store = _MemoryFaultRecoveryStore();
            final next = preparationTransport(features: features);
            next.handle = (request) {
              if (request.opcode == 0x51) {
                expect(request.payload, isEmpty);
                expect(store.calls, isEmpty);
                expect(
                  next.operations
                      .where((value) => value == 'readStatus')
                      .length,
                  greaterThanOrEqualTo(3),
                );
              }
              if (request.opcode == 0x50) {
                expect(store.attempted, contains('test-device|$_boot'));
                expect(next.requests.map((value) => value.opcode), [
                  1,
                  0x51,
                  0x50,
                ]);
              }
              next.autoRespond(request);
            };
            await connectFault(store, next: next);
            await waitUntil(() => controller.faultRecoverySucceeded);
            expect(next.requests.map((request) => request.opcode), [
              1,
              0x51,
              0x50,
            ]);
            expect(controller.preparationStatus, isNotNull);
            expect(controller.preparationStatusError, isNull);
            expect(controller.preparationBusy, isFalse);
            expect(
              controller.preparationStatus!.message.payload.length,
              features == 0x3ff ? 76 : 36,
            );
            expect(controller.faultRecoveryResult!.payload.length, 36);
            expect(store.calls, [('test-device', _boot)]);
          },
        );
      }

      for (final scenario in [
        (0x1ff, 33489, true),
        (0x1ff, 34335, false),
        (0x3ff, 33489, false),
      ]) {
        test(
          'phase17 features${scenario.$1} generation${scenario.$2} follows advertised eligibility',
          () async {
            final store = _MemoryFaultRecoveryStore();
            final next = preparationTransport(features: scenario.$1)
              ..preparationExtra = _preparationData(
                extended: scenario.$1 & 0x200 != 0,
                phase: 17,
                generation: scenario.$2,
              );
            await connectFault(store, next: next);
            if (scenario.$3) {
              await waitUntil(() => controller.faultRecoverySucceeded);
              expect(next.requests.map((request) => request.opcode), [
                1,
                0x51,
                0x50,
              ]);
              expect(store.calls, hasLength(1));
            } else {
              await waitUntil(
                () =>
                    controller.preparationStatus != null &&
                    !controller.faultRecoveryInProgress,
              );
              expect(next.requests.map((request) => request.opcode), [1, 0x51]);
              expect(store.calls, isEmpty);
              expect(controller.faultRecoveryNote, contains('phase'));
            }
          },
        );
      }

      test(
        'unknown extended transport validity prevents reserving recovery budget',
        () async {
          final store = _MemoryFaultRecoveryStore();
          final next = preparationTransport()
            ..preparationExtra = _preparationData(diagnosticValid: 0);
          await connectFault(store, next: next);
          await waitUntil(
            () =>
                controller.preparationStatus != null &&
                !controller.faultRecoveryInProgress,
          );
          expect(next.requests.map((request) => request.opcode), [1, 0x51]);
          expect(store.calls, isEmpty);
          expect(controller.faultRecoveryAttempted, isFalse);
        },
      );

      test(
        'a delayed valid preparation reply refreshes expired STATUS before eligibility checks',
        () async {
          final store = _MemoryFaultRecoveryStore();
          final next = preparationTransport();
          ServoMessage? preparation;
          next.handle = (request) {
            if (request.opcode == 0x51) {
              preparation = request;
              next.respond(request, kind: 1);
            } else {
              next.autoRespond(request);
            }
          };
          await connectFault(store, next: next);
          await waitUntil(() => preparation != null);
          controller.statusReceivedAt = DateTime.now().subtract(
            const Duration(seconds: 3),
          );
          expect(controller.statusFresh, isFalse);
          DateTime? postReplyReadStartedAt;
          next.beforeStatusRead = () =>
              postReplyReadStartedAt ??= DateTime.now();
          next.respond(preparation!, extra: next.preparationExtra);
          await waitUntil(() => controller.faultRecoverySucceeded);
          expect(next.requests.map((request) => request.opcode), [
            1,
            0x51,
            0x50,
          ]);
          expect(store.calls, hasLength(1));
          expect(controller.statusFresh, isTrue);
          expect(postReplyReadStartedAt, isNotNull);
          expect(controller.preparationStatusReceivedAt, isNotNull);
          expect(
            controller.preparationStatusReceivedAt!.isAfter(
              postReplyReadStartedAt!,
            ),
            isFalse,
          );
        },
      );

      for (final absentSoem in [true, false]) {
        test(
          'bit9 ${absentSoem ? "missing SOEM" : "occupied SOEM owner"} blocks RECOVER without reserving budget',
          () async {
            final store = _MemoryFaultRecoveryStore();
            final next = preparationTransport()
              ..preparationExtra = _preparationData(
                soemPresent: !absentSoem,
                soemOwner: absentSoem ? 0 : 1,
              );
            await connectFault(store, next: next);
            await waitUntil(
              () =>
                  controller.preparationStatus != null &&
                  !controller.faultRecoveryInProgress,
            );
            expect(next.requests.map((request) => request.opcode), [1, 0x51]);
            expect(store.calls, isEmpty);
            expect(controller.faultRecoveryAttempted, isFalse);
            expect(
              controller.faultRecoveryState,
              ServoFaultRecoveryState.blocked,
            );
          },
        );
      }

      test(
        'actual generation34335 blocked P4 diagnostic is read despite stale alarm and consumes no recovery budget',
        () async {
          final store = _MemoryFaultRecoveryStore();
          final next = preparationTransport()
            ..driveError = 0x5441
            ..statusword = 0x06b8
            ..feedbackAgeUs = 0xffffffff
            ..preparationExtra = _preparationData(
              generation: 34335,
              phase: 28,
              quarantine: 1,
              effectiveFault: 1,
              seed: 1,
              rawFrame: 1,
              slotCount: 1,
              slotBitmap: 0x400,
              slotFault: 1,
            );
          await connectFault(store, next: next);
          await waitUntil(
            () =>
                controller.preparationStatus != null &&
                !controller.faultRecoveryInProgress,
          );
          expect(next.requests.map((request) => request.opcode), [1, 0x51]);
          expect(store.calls, isEmpty);
          expect(controller.faultRecoveryAttempted, isFalse);
          expect(
            controller.faultRecoveryState,
            ServoFaultRecoveryState.blocked,
          );
          expect(controller.faultRecoveryNote, contains('P4'));
          for (var count = 0; count < 3; ++count) {
            await controller.refreshStatus();
          }
          expect(next.requests.map((request) => request.opcode), [1, 0x51]);
          next
            ..driveError = 0
            ..statusword = 0
            ..preparationExtra = _preparationData();
          await controller.refreshPreparationStatus();
          for (var count = 0; count < 3; ++count) {
            await controller.refreshStatus();
          }
          expect(next.requests.map((request) => request.opcode), [
            1,
            0x51,
            0x51,
          ]);
          expect(store.calls, isEmpty);
          expect(controller.faultRecoverySucceeded, isFalse);
        },
      );

      test(
        'clear preparation does not make a cached drive alarm safe for RECOVER',
        () async {
          final store = _MemoryFaultRecoveryStore();
          final next = preparationTransport()
            ..driveError = 0x5441
            ..statusword = 0x06b8
            ..feedbackAgeUs = 0xffffffff;
          await connectFault(store, next: next);
          await waitUntil(
            () =>
                controller.preparationStatus != null &&
                !controller.faultRecoveryInProgress,
          );
          expect(next.requests.map((request) => request.opcode), [1, 0x51]);
          expect(store.calls, isEmpty);
          expect(controller.faultRecoveryAttempted, isFalse);
          expect(controller.faultRecoverySucceeded, isFalse);
        },
      );

      for (final problem in [
        'short payload',
        'schema',
        'data kind',
        'final error',
      ]) {
        test('preparation $problem never reserves or sends RECOVER', () async {
          final store = _MemoryFaultRecoveryStore();
          final next = preparationTransport();
          final data = _preparationData();
          if (problem == 'schema') data[0] = 2;
          if (problem == 'data kind') data[1] = 1;
          next.preparationExtra = problem == 'short payload'
              ? data.sublist(0, 63)
              : data;
          next.handle = (request) {
            if (request.opcode == 0x51 && problem == 'final error') {
              next.respond(request, kind: 3, code: 13);
            } else {
              next.autoRespond(request);
            }
          };
          await connectFault(store, next: next);
          await waitUntil(
            () =>
                controller.preparationStatusError != null &&
                !controller.faultRecoveryInProgress,
          );
          expect(next.requests.map((request) => request.opcode), [1, 0x51]);
          expect(controller.preparationStatusError, isNotEmpty);
          expect(controller.faultRecoverySucceeded, isFalse);
          expect(controller.faultRecoveryAttempted, isFalse);
          expect(store.calls, isEmpty);
          await controller.refreshStatus();
          expect(next.requests.map((request) => request.opcode), [1, 0x51]);
        });
      }

      test(
        'spent recovery budget still permits diagnostic preflight and explicit refresh without RECOVER',
        () async {
          final store = _MemoryFaultRecoveryStore()
            ..attempted.add('test-device|$_boot');
          final next = preparationTransport();
          await connectFault(store, next: next);
          await waitUntil(
            () =>
                controller.faultRecoveryState ==
                ServoFaultRecoveryState.alreadyAttempted,
          );
          expect(next.requests.map((request) => request.opcode), [1, 0x51]);
          expect(store.calls, hasLength(1));
          await controller.refreshPreparationStatus();
          await controller.refreshStatus();
          expect(next.requests.map((request) => request.opcode), [
            1,
            0x51,
            0x51,
          ]);
          expect(store.calls, hasLength(1));
          expect(controller.faultRecoverySucceeded, isFalse);
        },
      );

      test(
        'a new connection may preflight once again after diagnostic-only blocking',
        () async {
          final store = _MemoryFaultRecoveryStore();
          final first = preparationTransport()
            ..preparationExtra = _preparationData(
              quarantine: 1,
              effectiveFault: 1,
            );
          await connectFault(store, next: first);
          await waitUntil(
            () =>
                controller.preparationStatus != null &&
                !controller.faultRecoveryInProgress,
          );
          expect(first.requests.map((request) => request.opcode), [1, 0x51]);
          expect(store.calls, isEmpty);
          await controller.disconnect();
          final next = preparationTransport();
          transport = next;
          await controller.connectTransport(next);
          await waitUntil(() => controller.faultRecoverySucceeded);
          expect(next.requests.map((request) => request.opcode), [
            1,
            0x51,
            0x50,
          ]);
          expect(store.calls, hasLength(1));
        },
      );

      for (final problem in [
        '76 byte response',
        'missing INIT flag',
        'DONE no-op',
        'schema',
        'kind',
        'TT error',
      ]) {
        test(
          'extended RECOVER $problem cannot be mistaken for verified closure',
          () async {
            final store = _MemoryFaultRecoveryStore();
            final next = preparationTransport();
            final data = _preparationData(
              extended: problem == '76 byte response',
              dataKind: problem == 'kind' ? 0 : 1,
              flags: problem == 'missing INIT flag'
                  ? 0
                  : (problem == 'DONE no-op' ? 3 : 2),
              journal: 2,
              phase: 13,
              ttCode: problem == 'TT error' ? 15 : 0,
            );
            if (problem == 'schema') data[0] = 2;
            next.recoveryExtra = data;
            await connectFault(store, next: next);
            await waitUntil(
              () =>
                  controller.faultRecoveryState ==
                  ServoFaultRecoveryState.failed,
            );
            expect(next.requests.map((request) => request.opcode), [
              1,
              0x51,
              0x50,
            ]);
            expect(controller.faultRecoverySucceeded, isFalse);
            expect(store.calls, hasLength(1));
            expect(controller.faultRecoveryResult!.opcode, 0x50);
          },
        );
      }

      test(
        'STOP while preparation query is pending fences RECOVER and retains STOP completion',
        () async {
          final store = _MemoryFaultRecoveryStore();
          final next = preparationTransport();
          ServoMessage? preparation;
          next.handle = (request) {
            if (request.opcode == 0x51) {
              preparation = request;
              next.respond(request, kind: 1);
            } else {
              next.autoRespond(request);
            }
          };
          await connectFault(store, next: next);
          await waitUntil(() => preparation != null);
          await controller.stop();
          expect(controller.stopConfirmed, isTrue);
          next.respond(preparation!, extra: next.preparationExtra);
          await waitUntil(
            () =>
                !controller.faultRecoveryInProgress &&
                !controller.preparationBusy,
          );
          expect(next.requests.map((request) => request.opcode), [
            1,
            0x51,
            0x23,
          ]);
          expect(controller.lastResult!.opcode, 0x23);
          expect(controller.stopConfirmed, isTrue);
          expect(store.calls, isEmpty);
          expect(controller.faultRecoverySucceeded, isFalse);
        },
      );

      test(
        'disconnected late preparation reply cannot contaminate the next connection',
        () async {
          final store = _MemoryFaultRecoveryStore();
          final old = preparationTransport();
          ServoMessage? preparation;
          old.handle = (request) {
            if (request.opcode == 0x51) {
              preparation = request;
              old.respond(request, kind: 1);
            } else {
              old.autoRespond(request);
            }
          };
          await connectFault(store, next: old);
          await waitUntil(() => preparation != null);
          await controller.disconnect();
          final next = preparationTransport()..state = 2;
          transport = next;
          await controller.connectTransport(next);
          old.respond(preparation!, extra: old.preparationExtra);
          await Future<void>.delayed(Duration.zero);
          expect(controller.preparationStatus, isNull);
          expect(controller.preparationStatus?.message, isNull);
          expect(next.requests, isEmpty);
          expect(store.calls, isEmpty);
          expect(controller.faultRecoverySucceeded, isFalse);
        },
      );
    });

    for (final fresh in [false, true]) {
      test(
        'legacy 5441 feedback fresh=$fresh keeps alarm reasoning tied to validity',
        () async {
          final store = _MemoryFaultRecoveryStore();
          final next = faultTransport()
            ..driveError = 0x5441
            ..statusword = 0x06b8
            ..feedbackAgeUs = fresh ? 1000 : 0xffffffff
            ..evidence = fresh ? 0x10 : 0;
          await connectFault(store, next: next);
          expect(
            controller.faultRecoveryState,
            ServoFaultRecoveryState.blocked,
          );
          expect(
            controller.faultRecoveryNote,
            contains(fresh ? '드라이브 알람이 보고되어' : '현재 드라이브 알람 여부를 확인할 수 없습니다'),
          );
          expect(next.requests, isEmpty);
          expect(store.calls, isEmpty);
        },
      );
    }

    for (final healthyState in [2, 4]) {
      test(
        'external forced-alarm restoration to state $healthyState clears only the blocked display',
        () async {
          final store = _MemoryFaultRecoveryStore();
          final next = faultTransport()
            ..driveError = 0x5441
            ..statusword = 0x06b8
            ..feedbackAgeUs = 0xffffffff
            ..wkcWire = 3;
          await connectFault(store, next: next);
          expect(
            controller.faultRecoveryState,
            ServoFaultRecoveryState.blocked,
          );
          expect(next.requests, isEmpty);
          expect(store.calls, isEmpty);
          next
            ..state = healthyState
            ..evidence = 7
            ..driveError = 0
            ..statusword = 0
            ..wkcWire = 0;
          await controller.refreshStatus();
          expect(controller.faultRecoveryState, ServoFaultRecoveryState.idle);
          expect(controller.faultRecoveryNote, isNull);
          expect(controller.faultRecoverySucceeded, isFalse);
          expect(controller.faultRecoveryAttempted, isFalse);
          expect(controller.status!.feedbackValid, isFalse);
          expect(next.requests, isEmpty);
          expect(store.calls, isEmpty);
        },
      );
    }

    test(
      'incomplete or contradictory healthy snapshots do not clear a forced-alarm block',
      () async {
        final store = _MemoryFaultRecoveryStore();
        final next = faultTransport()..driveError = 0x5441;
        await connectFault(store, next: next);
        final cases = <(int, int, int, int, int, int)>[
          (2, 0, 0, 0, 0, 0),
          (2, 7, 0x5441, 0, 0, 0),
          (2, 7, 0, 8, 0, 0),
          (2, 7, 0, 0, 15, 0),
          (4, 7, 0, 0, 0, 1),
          (1, 7, 0, 0, 0, 0),
          (7, 7, 0, 0, 0, 0),
        ];
        for (final condition in cases) {
          next
            ..state = condition.$1
            ..evidence = condition.$2
            ..driveError = condition.$3
            ..statusword = condition.$4
            ..controlword = condition.$5
            ..targetRaw = condition.$6;
          await controller.refreshStatus();
          expect(
            controller.faultRecoveryState,
            ServoFaultRecoveryState.blocked,
          );
          expect(controller.faultRecoverySucceeded, isFalse);
          expect(controller.faultRecoveryNote, isNotNull);
        }
        expect(next.requests, isEmpty);
        expect(store.calls, isEmpty);
      },
    );

    test(
      'external restoration preserves a consumed reservation and actual RECOVER failure audit',
      () async {
        final store = _MemoryFaultRecoveryStore();
        final next = faultTransport();
        next.handle = (request) {
          if (request.opcode == 0x50) {
            next.respond(request, kind: 3, code: 15);
          } else {
            next.autoRespond(request);
          }
        };
        await connectFault(store, next: next);
        await waitUntil(
          () => controller.faultRecoveryState == ServoFaultRecoveryState.failed,
        );
        final actualFailure = controller.faultRecoveryResult;
        expect(actualFailure!.status, 15);
        expect(controller.faultRecoveryAttempted, isTrue);
        next
          ..state = 2
          ..evidence = 7
          ..owner = 0
          ..statusToken = BigInt.zero;
        await controller.refreshStatus();
        expect(controller.faultRecoveryState, ServoFaultRecoveryState.idle);
        expect(controller.faultRecoveryNote, isNull);
        expect(controller.faultRecoveryResult, same(actualFailure));
        expect(controller.faultRecoveryAttempted, isTrue);
        expect(controller.faultRecoverySucceeded, isFalse);
        expect(next.requests.map((r) => r.opcode), [1, 0x50]);
        expect(store.calls, hasLength(1));
        next
          ..state = 10
          ..evidence = 0;
        await controller.refreshStatus();
        expect(
          controller.faultRecoveryState,
          ServoFaultRecoveryState.alreadyAttempted,
        );
        expect(controller.faultRecoveryResult, same(actualFailure));
        expect(next.requests.map((r) => r.opcode), [1, 0x50]);
        expect(store.calls, hasLength(1));
      },
    );

    test(
      'restored snapshots cannot clear a block while a CLAIM remains pending',
      () async {
        final next = faultTransport()..driveError = 0x5441;
        final store = _MemoryFaultRecoveryStore();
        await connectFault(store, next: next);
        ServoMessage? claim;
        next.handle = (request) {
          claim = request;
          next.respond(request, kind: 1);
        };
        final claiming = controller.claim();
        await waitUntil(() => claim != null);
        next
          ..state = 2
          ..evidence = 7
          ..driveError = 0;
        await controller.refreshStatus();
        expect(controller.faultRecoveryState, ServoFaultRecoveryState.blocked);
        next
          ..owner = 1
          ..statusToken = _authority;
        next.respond(claim!);
        await claiming;
        await controller.refreshStatus();
        expect(controller.faultRecoveryState, ServoFaultRecoveryState.idle);
        expect(next.requests.map((r) => r.opcode), [1]);
        expect(store.calls, isEmpty);
      },
    );

    test(
      'restored snapshots do not dismiss an unresolved recovery result',
      () async {
        final store = _MemoryFaultRecoveryStore();
        final next = faultTransport();
        next.handle = (request) {
          if (request.opcode != 0x50) next.autoRespond(request);
        };
        await connectFault(
          store,
          next: next,
          timeoutFor: (_) => const Duration(milliseconds: 20),
        );
        await waitUntil(
          () =>
              controller.faultRecoveryState ==
              ServoFaultRecoveryState.unresolved,
        );
        next
          ..state = 2
          ..evidence = 7;
        await controller.refreshStatus();
        expect(
          controller.faultRecoveryState,
          ServoFaultRecoveryState.unresolved,
        );
        expect(controller.unresolvedRequest?.opcode, 0x50);
        expect(controller.faultRecoverySucceeded, isFalse);
        expect(next.requests.map((r) => r.opcode), [1, 0x50]);
        expect(store.calls, hasLength(1));
      },
    );

    test(
      'fresh FAULT reserves before CLAIM and recovers with separate confirmed evidence',
      () async {
        final store = _MemoryFaultRecoveryStore();
        final next = faultTransport();
        next.handle = (request) {
          expect(store.attempted, contains('test-device|$_boot'));
          next.autoRespond(request);
        };
        await connectFault(store, next: next);
        await waitUntil(
          () =>
              controller.faultRecoveryState ==
              ServoFaultRecoveryState.succeeded,
        );
        expect(controller.faultRecoveryAttempted, isTrue);
        expect(controller.faultRecoverySucceeded, isTrue);
        expect(controller.faultRecoveryInProgress, isFalse);
        expect(controller.faultRecoveryResult!.opcode, 0x50);
        expect(controller.faultRecoveryResult!.payload.length, 12);
        expect(controller.status!.state, 2);
        expect(controller.status!.evidence & 7, 7);
        expect(store.calls, [('test-device', _boot)]);
        expectOnlyRecovery();
        for (var count = 0; count < 5; ++count) {
          await controller.refreshStatus();
        }
        expect(store.calls, hasLength(1));
        expectOnlyRecovery();
      },
    );

    test(
      'invalid feedback is not a drive-fault gate for journal recovery',
      () async {
        final next = faultTransport()
          ..feedbackAgeUs = 0xffffffff
          ..wkcWire = 0xffff;
        await connectFault(_MemoryFaultRecoveryStore(), next: next);
        await waitUntil(
          () =>
              controller.faultRecoveryState ==
              ServoFaultRecoveryState.succeeded,
        );
        expectOnlyRecovery();
      },
    );

    final blockedScenarios = <String, void Function(_FakeTransport)>{
      'unsupported recovery': (next) => next.features &= ~0x10,
      'unsupported control': (next) => next.features &= ~0x01,
      'USB owner': (next) => next.owner = 2,
      'another BLE owner': (next) {
        next.owner = 1;
        next.statusToken = _authority;
      },
      'drive error': (next) => next.driveError = 0x3210,
      'drive fault bit': (next) => next.statusword = 8,
    };
    for (final scenario in blockedScenarios.entries) {
      test('${scenario.key} sends no automatic recovery command', () async {
        final store = _MemoryFaultRecoveryStore();
        final next = faultTransport();
        scenario.value(next);
        await connectFault(store, next: next);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await controller.refreshStatus();
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(next.requests, isEmpty);
        expect(store.calls, isEmpty);
        expect(controller.faultRecoveryInProgress, isFalse);
        expect(controller.faultRecoverySucceeded, isFalse);
      });
    }

    test(
      'own BLE authority can recover without claiming ownership again',
      () async {
        final store = _MemoryFaultRecoveryStore();
        final next = _FakeTransport();
        await connectFault(store, next: next);
        await controller.claim();
        next.state = 10;
        next.evidence = 0;
        await controller.refreshStatus();
        await waitUntil(() => controller.faultRecoverySucceeded);
        expect(next.requests.map((request) => request.opcode), [1, 0x50]);
        expect(store.calls, hasLength(1));
      },
    );

    test(
      'storage rejection and storage failure never reach CLAIM or loop on STATUS',
      () async {
        for (final failure in [false, true]) {
          final store = _MemoryFaultRecoveryStore();
          if (failure) {
            store.failure = StateError('reservation failed');
          } else {
            store.attempted.add('test-device|$_boot');
          }
          await connectFault(store);
          await waitUntil(
            () =>
                controller.faultRecoveryState ==
                (failure
                    ? ServoFaultRecoveryState.failed
                    : ServoFaultRecoveryState.alreadyAttempted),
          );
          for (var count = 0; count < 3; ++count) {
            await controller.refreshStatus();
          }
          expect(store.calls, hasLength(1));
          expect(transport.requests, isEmpty);
          expect(controller.faultRecoverySucceeded, isFalse);
          expect(controller.faultRecoveryNote, isNotEmpty);
        }
      },
    );

    for (final failure in ['CLAIM', 'RECOVER']) {
      test(
        '$failure final error is recorded once without automatic resubmission',
        () async {
          final store = _MemoryFaultRecoveryStore();
          final next = faultTransport();
          next.handle = (request) {
            if (failure == 'CLAIM' && request.opcode == 1) {
              next.respond(request, kind: 3, code: 5, token: BigInt.zero);
            } else if (request.opcode == 0x50) {
              next.respond(request, kind: 3, code: 15);
            } else {
              next.autoRespond(request);
            }
          };
          await connectFault(store, next: next);
          await waitUntil(
            () =>
                controller.faultRecoveryState == ServoFaultRecoveryState.failed,
          );
          for (var count = 0; count < 3; ++count) {
            await controller.refreshStatus();
          }
          expect(store.calls, hasLength(1));
          expect(
            next.requests.map((request) => request.opcode),
            failure == 'CLAIM' ? [1] : [1, 0x50],
          );
          expect(controller.faultRecoverySucceeded, isFalse);
          expect(controller.faultRecoveryNote, isNotEmpty);
        },
      );
    }

    for (final failure in [
      'extra payload',
      'completion evidence',
      'completion state',
      'completion owner',
      'STATUS evidence',
      'STATUS state',
      'STATUS owner',
      'STATUS token',
      'STATUS boot',
      'STATUS drive error',
      'STATUS read',
    ]) {
      test('$failure cannot become a verified automatic recovery', () async {
        final next = faultTransport();
        next.handle = (request) {
          if (request.opcode != 0x50) {
            next.autoRespond(request);
            return;
          }
          next.state = 2;
          next.evidence = 7;
          next.respond(
            request,
            responseState: failure == 'completion state' ? 4 : 2,
            responseEvidence: failure == 'completion evidence' ? 3 : 7,
            responseOwner: failure == 'completion owner' ? 0 : 1,
            extra: failure == 'extra payload' ? [0] : const [],
          );
          if (failure == 'STATUS evidence') next.evidence = 3;
          if (failure == 'STATUS state') next.state = 4;
          if (failure == 'STATUS owner') next.owner = 2;
          if (failure == 'STATUS token') {
            next.statusToken = _authority + BigInt.one;
          }
          if (failure == 'STATUS boot') next.statusBoot = _boot + BigInt.one;
          if (failure == 'STATUS drive error') next.driveError = 0x1234;
          if (failure == 'STATUS read') {
            next.statusReadFailure = StateError('post-recovery READ failed');
          }
        };
        await connectFault(_MemoryFaultRecoveryStore(), next: next);
        await waitUntil(
          () => controller.faultRecoveryState == ServoFaultRecoveryState.failed,
        );
        expect(controller.faultRecoverySucceeded, isFalse);
        expect(controller.faultRecoveryInProgress, isFalse);
        expect(controller.faultRecoveryResult!.opcode, 0x50);
        expect(next.requests.map((request) => request.opcode), [1, 0x50]);
        expect(controller.lastResult?.opcode, isNot(0x50));
      });
    }

    test(
      'preflight STATUS read failure cannot reserve or send recovery',
      () async {
        final store = _MemoryFaultRecoveryStore();
        final next = faultTransport();
        var statusReads = 0;
        next.beforeStatusRead = () {
          ++statusReads;
          if (statusReads == 2) {
            next.statusReadFailure = StateError('preflight STATUS failed');
          }
        };
        await connectFault(store, next: next);
        await waitUntil(
          () => controller.faultRecoveryState == ServoFaultRecoveryState.failed,
        );
        expect(store.calls, isEmpty);
        expect(next.requests, isEmpty);
        expect(controller.faultRecoverySucceeded, isFalse);
      },
    );

    test(
      'RECOVER timeout stays unresolved and never repeats on later FAULT snapshots',
      () async {
        final store = _MemoryFaultRecoveryStore();
        final next = faultTransport();
        next.handle = (request) {
          if (request.opcode == 0x50) {
            next.respond(request, kind: 1);
          } else {
            next.autoRespond(request);
          }
        };
        await connectFault(
          store,
          next: next,
          timeoutFor: (opcode) =>
              Duration(milliseconds: opcode == 0x50 ? 20 : 500),
        );
        await waitUntil(
          () =>
              controller.faultRecoveryState ==
              ServoFaultRecoveryState.unresolved,
        );
        expect(controller.unresolvedRequest!.opcode, 0x50);
        expect(controller.faultRecoverySucceeded, isFalse);
        for (var count = 0; count < 3; ++count) {
          await controller.refreshStatus();
        }
        expect(next.requests.map((request) => request.opcode), [1, 0x50]);
        expect(store.calls, hasLength(1));
      },
    );

    test(
      'explicit QUERY_RESULT verifies timed-out RECOVER with fresh safe STATUS',
      () async {
        final next = faultTransport();
        next.handle = (request) {
          if (request.opcode == 0x50) {
            next.respond(request, kind: 1);
          } else if (request.opcode == 5) {
            next.state = 2;
            next.evidence = 7;
            next.respond(request, extra: [2, 0, 0, 0, 0]);
          } else {
            next.autoRespond(request);
          }
        };
        await connectFault(
          _MemoryFaultRecoveryStore(),
          next: next,
          timeoutFor: (opcode) =>
              Duration(milliseconds: opcode == 0x50 ? 20 : 500),
        );
        await waitUntil(
          () =>
              controller.faultRecoveryState ==
              ServoFaultRecoveryState.unresolved,
        );
        expect(controller.unresolvedRequest!.opcode, 0x50);
        await controller.queryUnresolved();
        expect(controller.faultRecoverySucceeded, isTrue);
        expect(controller.unresolvedRequest, isNull);
        expect(controller.lastResult!.opcode, 5);
        expect(controller.faultRecoveryResult, isNull);
        expect(next.requests.map((request) => request.opcode), [1, 0x50, 5]);
        expect(controller.status!.state, 2);
        expect(controller.status!.evidence & 7, 7);
      },
    );

    test(
      'cached RECOVER success without fresh shutdown proof remains unresolved',
      () async {
        for (final proof in ['FAULT', 'missing evidence']) {
          final next = faultTransport();
          next.handle = (request) {
            if (request.opcode == 0x50) {
              next.respond(request, kind: 1);
            } else if (request.opcode == 5) {
              next.respond(
                request,
                responseState: 2,
                responseEvidence: 7,
                extra: [2, 0, 0, 0, 0],
              );
              next.state = proof == 'FAULT' ? 10 : 2;
              next.evidence = proof == 'missing evidence' ? 3 : 7;
            } else {
              next.autoRespond(request);
            }
          };
          await connectFault(
            _MemoryFaultRecoveryStore(),
            next: next,
            timeoutFor: (opcode) =>
                Duration(milliseconds: opcode == 0x50 ? 20 : 500),
          );
          await waitUntil(
            () =>
                controller.faultRecoveryState ==
                ServoFaultRecoveryState.unresolved,
          );
          await controller.queryUnresolved();
          expect(controller.faultRecoverySucceeded, isFalse);
          expect(
            controller.faultRecoveryState,
            ServoFaultRecoveryState.unresolved,
          );
          expect(controller.unresolvedRequest!.opcode, 0x50);
          expect(controller.lastResult!.opcode, 5);
          expect(controller.faultRecoveryResult, isNull);
          expect(next.requests.map((request) => request.opcode), [1, 0x50, 5]);
        }
      },
    );

    test(
      'reservation persists across reconnecting the same controller and replacing it',
      () async {
        final store = _MemoryFaultRecoveryStore();
        await connectFault(store);
        await waitUntil(() => controller.faultRecoverySucceeded);
        await controller.disconnect();
        final sameBoot = faultTransport();
        await controller.connectTransport(sameBoot);
        await waitUntil(
          () => controller.faultRecoveryState == ServoFaultRecoveryState.failed,
        );
        expect(sameBoot.requests, isEmpty);
        await connectFault(store);
        await waitUntil(
          () =>
              controller.faultRecoveryState ==
              ServoFaultRecoveryState.alreadyAttempted,
        );
        expect(transport.requests, isEmpty);
        expect(store.attempted, hasLength(1));
      },
    );

    test('new boot allows a new reservation for the same device', () async {
      final store = _MemoryFaultRecoveryStore();
      await connectFault(store);
      await waitUntil(() => controller.faultRecoverySucceeded);
      final nextBoot = _boot + BigInt.one;
      final next = faultTransport()
        ..infoBoot = nextBoot
        ..statusBoot = nextBoot;
      await connectFault(store, next: next);
      await waitUntil(() => controller.faultRecoverySucceeded);
      expect(store.attempted, hasLength(2));
      expect(store.calls.last, ('test-device', nextBoot));
      expectOnlyRecovery();
    });

    for (final guard in ['unresolved motion', 'summary', 'stopping']) {
      test('$guard prevents starting automatic recovery', () async {
        final store = _MemoryFaultRecoveryStore();
        await connectFault(store, next: _FakeTransport());
        if (guard == 'unresolved motion') {
          controller.unresolvedRequest = ServoUnresolvedRequest(
            requestId: 99,
            opcode: 0x22,
            boot: _boot,
            token: _authority,
          );
        } else if (guard == 'summary') {
          controller.telemetrySummaryPending = true;
        } else {
          controller.stopping = true;
        }
        transport.state = 10;
        await controller.refreshStatus();
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(transport.requests, isEmpty);
        expect(store.calls, isEmpty);
      });
    }

    test('pending normal START blocks automatic recovery', () async {
      final store = _MemoryFaultRecoveryStore();
      await connectFault(store, next: _FakeTransport());
      transport.handle = (request) {
        if (request.opcode == 0x22) {
          transport.respond(request, kind: 1);
        } else {
          transport.autoRespond(request);
        }
      };
      final starting = controller.startRpm(5);
      final disconnected = expectLater(starting, throwsStateError);
      await Future<void>.delayed(Duration.zero);
      transport.state = 10;
      await controller.refreshStatus();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(transport.requests.map((request) => request.opcode), [1, 0x22]);
      expect(store.calls, isEmpty);
      await controller.disconnect();
      await disconnected;
    });

    test(
      'STOP while storage is pending fences the unsent RECOVER without waiting for storage',
      () async {
        final store = _MemoryFaultRecoveryStore()..barrier = Completer<void>();
        await connectFault(store);
        await waitUntil(() => store.calls.isNotEmpty);
        await controller.stop().timeout(const Duration(milliseconds: 500));
        expect(controller.stopConfirmed, isTrue);
        store.barrier!.complete();
        await waitUntil(() => !controller.faultRecoveryInProgress);
        expect(transport.requests.map((request) => request.opcode), [1, 0x23]);
        expect(controller.lastResult!.opcode, 0x23);
        expect(controller.faultRecoverySucceeded, isFalse);
      },
    );

    test(
      'STOP during recovery CLAIM fences RECOVER and retains its own final result',
      () async {
        final next = faultTransport();
        ServoMessage? claim;
        next.handle = (request) {
          if (request.opcode == 1) {
            claim = request;
            next.respond(request, kind: 1, token: BigInt.zero);
          } else {
            next.autoRespond(request);
          }
        };
        await connectFault(_MemoryFaultRecoveryStore(), next: next);
        await waitUntil(() => claim != null);
        final stopping = controller.stop();
        next.autoRespond(claim!);
        await stopping;
        await waitUntil(() => !controller.faultRecoveryInProgress);
        expect(next.requests.map((request) => request.opcode), [1, 0x23]);
        expect(controller.stopConfirmed, isTrue);
        expect(controller.faultRecoverySucceeded, isFalse);
      },
    );

    test(
      'late RECOVER completion cannot overwrite the user STOP result',
      () async {
        final next = faultTransport();
        ServoMessage? recover;
        next.handle = (request) {
          if (request.opcode == 0x50) {
            recover = request;
            next.respond(request, kind: 1);
          } else {
            next.autoRespond(request);
          }
        };
        await connectFault(_MemoryFaultRecoveryStore(), next: next);
        await waitUntil(() => recover != null);
        await controller.stop();
        expect(controller.stopConfirmed, isTrue);
        next.state = 2;
        next.evidence = 7;
        next.respond(recover!);
        await waitUntil(() => !controller.faultRecoveryInProgress);
        expect(controller.lastResult!.opcode, 0x23);
        expect(controller.stopConfirmed, isTrue);
        expect(controller.faultRecoverySucceeded, isFalse);
        expect(next.requests.map((request) => request.opcode), [1, 0x50, 0x23]);
      },
    );
  });

  group('v059 explicit recovery and preparation', () {
    late _WorkflowTransport device;
    late _MemoryInitializationStore initialization;

    Future<void> connectWorkflow({
      _WorkflowTransport? next,
      _MemoryInitializationStore? store,
      Duration Function(int)? timeoutFor,
    }) async {
      controller.dispose();
      device = next ?? _WorkflowTransport();
      transport = device;
      initialization = store ?? _MemoryInitializationStore();
      controller = AcServoController(
        initializationStore: initialization,
        faultRecoveryStore: _MemoryFaultRecoveryStore(),
        pollStatus: false,
        timeoutFor: timeoutFor,
      );
      await controller.connectTransport(device);
    }

    List<int> opcodes() =>
        device.requests.map((request) => request.opcode).toList();

    Future<void> confirmModeAndMapping() async {
      await controller.readOperatingMode();
      await controller.setVelocityOperatingMode(8);
      await controller.inspectPdoMapping();
      await controller.applyLegacyPdoMapping();
    }

    Future<void> beforePrepare() async {
      await connectWorkflow();
      await controller.initialize();
      await confirmModeAndMapping();
    }

    group('speed tuning profiles', () {
      ServoSpeedProfile profile(ServoSpeedPreset preset, {int offset = 0}) =>
          ServoSpeedProfile(
            preset: preset,
            values: {
              0x2101: ServoSpeedProfileValue(raw: 100 + offset, unit: 2),
              0x2102: ServoSpeedProfileValue(raw: 200 + offset, unit: 2),
              0x2103: ServoSpeedProfileValue(raw: 15 + offset, unit: 2),
              0x2104: ServoSpeedProfileValue(raw: 300 + offset, unit: 2),
            },
          );

      _BudgetWorkflowTransport manualDevice({bool ready = false}) =>
          _BudgetWorkflowTransport()
            ..mode = 3
            ..displayedMode = 3
            ..legacyMapping = false
            ..state = ready ? 4 : 0
            ..evidence = ready ? 15 : 0
            ..values.addAll({
              0x2002: 0,
              0x2101: 1,
              0x2102: 2,
              0x2103: 3,
              0x2104: 4,
            });

      List<ServoMessage> writes() =>
          device.requests.where((r) => r.opcode == 0x41).toList();

      group('button target speeds', () {
        test(
          'custom 33.4 RPM sends exact negative micro-RPM and retains its button gain profile',
          () async {
            await connectWorkflow(next: manualDevice(ready: true));
            final store = _ButtonSpeedsStore({
              ServoSpeedPreset.rpm33: 33400000,
            });
            final selected = profile(ServoSpeedPreset.rpm33);
            await controller.playProductPreset(
              0,
              profile: selected,
              buttonSpeedsStore: store,
            );
            final start = device.requests.singleWhere((r) => r.opcode == 0x22);
            expect(start.payload, ServoPayload.i32(-33400000));
            expect(store.devices, [device.id]);
            for (final index in ServoSpeedProfile.parameterIndices) {
              expect(device.values[index], selected.values[index]!.raw);
            }
            expect(
              device.requests.where((r) => r.opcode == 0x22),
              hasLength(1),
            );
          },
        );

        test(
          'custom 45.2 RPM uses the configured target for START and running SET_SPEED',
          () async {
            final next = manualDevice(ready: true)..motorLimitMrpm = 600000;
            await connectWorkflow(next: next);
            final store = _ButtonSpeedsStore({
              ServoSpeedPreset.rpm45: 45200000,
            });
            await controller.playProductPreset(1, buttonSpeedsStore: store);
            expect(
              device.requests.singleWhere((r) => r.opcode == 0x22).payload,
              ServoPayload.i32(-45200000),
            );
            final before = device.requests.length;
            store.values[ServoSpeedPreset.rpm45] = 45123456;
            await controller.playProductPreset(1, buttonSpeedsStore: store);
            expect(device.requests.skip(before).map((r) => r.opcode), [0x21]);
            expect(device.requests.last.payload, ServoPayload.i32(-45123456));
          },
        );

        test(
          'a 45 RPM button override below a reduced motor limit does not validate the native placeholder',
          () async {
            final next = manualDevice(ready: true)..motorLimitMrpm = 400000;
            await connectWorkflow(next: next);
            await controller.playProductPreset(
              1,
              buttonSpeedsStore: _ButtonSpeedsStore({
                ServoSpeedPreset.rpm45: 39000000,
              }),
            );
            expect(
              device.requests.singleWhere((r) => r.opcode == 0x22).payload,
              ServoPayload.i32(-39000000),
            );
          },
        );

        test(
          'an explicit decimal approximation of 33⅓ uses custom RPM rather than the native preset',
          () async {
            await connectWorkflow(next: manualDevice(ready: true));
            await controller.playProductPreset(
              0,
              buttonSpeedsStore: _ButtonSpeedsStore({
                ServoSpeedPreset.rpm33: 33333333,
              }),
            );
            expect(
              device.requests.singleWhere((r) => r.opcode == 0x22).payload,
              ServoPayload.i32(-33333333),
            );
          },
        );

        test(
          'BLE 2.1 rejects a custom target before any command while its native preset remains supported',
          () async {
            final next = manualDevice(ready: true)
              ..features = 0x7f
              ..minor = 1;
            await connectWorkflow(next: next);
            await expectLater(
              controller.playProductPreset(
                0,
                buttonSpeedsStore: _ButtonSpeedsStore({
                  ServoSpeedPreset.rpm33: 33400000,
                }),
              ),
              throwsStateError,
            );
            expect(device.requests, isEmpty);
            await controller.playProductPreset(
              0,
              buttonSpeedsStore: _ButtonSpeedsStore(),
            );
            expect(
              device.requests.singleWhere((r) => r.opcode == 0x22).payload,
              [0, 255],
            );
          },
        );

        test(
          'a ratio refreshed by cold initialization blocks gains and preparation for an invalid target',
          () async {
            final next = manualDevice();
            await connectWorkflow(next: next);
            device.handle = (r) {
              if (r.opcode == 0x10) device.ratioN = 20;
              device.autoRespond(r);
            };
            await expectLater(
              controller.playProductPreset(
                0,
                profile: profile(ServoSpeedPreset.rpm33),
                buttonSpeedsStore: _ButtonSpeedsStore({
                  ServoSpeedPreset.rpm33: 33400000,
                }),
              ),
              throwsArgumentError,
            );
            expect(
              device.requests.where((r) => r.opcode == 0x10),
              hasLength(1),
            );
            expect(
              device.requests.where(
                (r) => const [0x41, 0x53, 0x54, 0x55, 0x22].contains(r.opcode),
              ),
              isEmpty,
            );
          },
        );

        test(
          'default button targets retain the native exact 33⅓ and 45 RPM payloads',
          () async {
            final store = _ButtonSpeedsStore();
            for (final preset in [0, 1]) {
              await connectWorkflow(next: manualDevice(ready: true));
              await controller.playProductPreset(
                preset,
                buttonSpeedsStore: store,
              );
              expect(
                device.requests.singleWhere((r) => r.opcode == 0x22).payload,
                [preset, 255],
              );
            }
          },
        );

        for (final state in [0, 7]) {
          test(
            'a target just above the exact motor limit is blocked before any side effect in state $state',
            () async {
              final next = manualDevice()
                ..state = state
                ..evidence = state == 7 ? 0x10 : 0;
              await connectWorkflow(next: next);
              final store = _ButtonSpeedsStore({
                ServoSpeedPreset.rpm45: 45000001,
              });
              await expectLater(
                controller.playProductPreset(
                  1,
                  profile: profile(ServoSpeedPreset.rpm45),
                  buttonSpeedsStore: store,
                ),
                throwsArgumentError,
              );
              expect(device.requests, isEmpty);
              expect(controller.status!.state, state);
            },
          );
        }

        for (final bad in [0, -1, 0x80000000]) {
          test(
            'invalid custom target $bad never falls back to a native speed',
            () async {
              await connectWorkflow(next: manualDevice(ready: true));
              final store = _ButtonSpeedsStore({ServoSpeedPreset.rpm33: bad});
              await expectLater(
                controller.playProductPreset(0, buttonSpeedsStore: store),
                throwsArgumentError,
              );
              expect(device.requests, isEmpty);
            },
          );
        }

        test(
          'corrupt target storage stops before preparation or motion',
          () async {
            await connectWorkflow(next: manualDevice());
            final store = _ButtonSpeedsStore()
              ..error = const FormatException('corrupt button speed');
            await expectLater(
              controller.playProductPreset(0, buttonSpeedsStore: store),
              throwsFormatException,
            );
            expect(device.requests, isEmpty);
          },
        );

        test(
          'STOP during target loading cancels the unsent START without replacing STOP',
          () async {
            await connectWorkflow(next: manualDevice(ready: true));
            final store = _ButtonSpeedsStore()
              ..pending = Completer<Map<ServoSpeedPreset, int>>();
            final playing = controller.playProductPreset(
              0,
              buttonSpeedsStore: store,
            );
            final cancelled = expectLater(playing, throwsA(anything));
            await Future<void>.delayed(Duration.zero);
            expect(store.devices, hasLength(1));
            expect(device.requests, isEmpty);
            await controller.stop();
            store.pending!.complete({ServoSpeedPreset.rpm33: 33400000});
            await cancelled;
            expect(
              device.requests.where(
                (r) => r.opcode == 0x22 || r.opcode == 0x41 || r.opcode == 0x10,
              ),
              isEmpty,
            );
            expect(controller.lastResult!.opcode, 0x23);
            expect(controller.stopConfirmed, isTrue);
          },
        );

        test(
          'a changed ratio while gain storage loads is rejected before STOP or any command write',
          () async {
            final next = manualDevice(ready: true)..state = 7;
            await connectWorkflow(next: next);
            final gains = _DeferredSpeedProfileStore();
            final playing = controller.playProductPreset(
              0,
              profilesStore: gains,
              buttonSpeedsStore: _ButtonSpeedsStore({
                ServoSpeedPreset.rpm33: 33400000,
              }),
            );
            final rejected = expectLater(playing, throwsArgumentError);
            for (var i = 0; i < 20 && gains.devices.isEmpty; i++) {
              await Future<void>.delayed(Duration.zero);
            }
            expect(gains.devices, hasLength(1));
            next.ratioN = 20;
            await controller.refreshStatus();
            gains.pending.complete({
              ServoSpeedPreset.rpm33: profile(ServoSpeedPreset.rpm33),
            });
            await rejected;
            expect(device.requests, isEmpty);
          },
        );

        test(
          'disconnect during target loading cannot start a later connection',
          () async {
            await connectWorkflow(next: manualDevice(ready: true));
            final store = _ButtonSpeedsStore()
              ..pending = Completer<Map<ServoSpeedPreset, int>>();
            final playing = controller.playProductPreset(
              0,
              buttonSpeedsStore: store,
            );
            final cancelled = expectLater(playing, throwsA(anything));
            await Future<void>.delayed(Duration.zero);
            await controller.disconnect();
            store.pending!.complete({ServoSpeedPreset.rpm33: 33400000});
            await cancelled;
            expect(device.requests, isEmpty);
          },
        );

        test(
          'changed running gains stop and apply before the configured restart speed',
          () async {
            await connectWorkflow(next: manualDevice(ready: true));
            final store = _ButtonSpeedsStore({
              ServoSpeedPreset.rpm33: 33400000,
              ServoSpeedPreset.rpm45: 44900000,
            });
            await controller.playProductPreset(
              0,
              profile: profile(ServoSpeedPreset.rpm33),
              buttonSpeedsStore: store,
            );
            final before = device.requests.length;
            await controller.playProductPreset(
              1,
              profile: profile(ServoSpeedPreset.rpm45, offset: 1),
              buttonSpeedsStore: store,
            );
            final switched = device.requests.skip(before).toList();
            expect(switched.first.opcode, 0x23);
            expect(switched.where((r) => r.opcode == 0x22), hasLength(1));
            expect(
              switched.lastWhere((r) => r.opcode == 0x22).payload,
              ServoPayload.i32(-44900000),
            );
            expect(
              switched.indexWhere((r) => r.opcode == 0x41),
              lessThan(switched.indexWhere((r) => r.opcode == 0x22)),
            );
          },
        );
      });

      test(
        'late profile SET_SPEED status failure cannot overwrite a newer user STOP',
        () async {
          final next = _DelayedProfileStatusTransport()
            ..state = 4
            ..evidence = 15
            ..mode = 3
            ..displayedMode = 3
            ..legacyMapping = false;
          next.values.addAll({
            0x2002: 0,
            0x2101: 1,
            0x2102: 2,
            0x2103: 3,
            0x2104: 4,
          });
          await connectWorkflow(next: next);
          final p = profile(ServoSpeedPreset.rpm33);
          await controller.playProductPreset(0, profile: p);
          next.holdNextStatus = true;
          final playing = controller.playProductPreset(0, profile: p);
          final cancelled = expectLater(playing, throwsA(anything));
          for (var i = 0; i < 20 && next.heldStatus == null; i++) {
            await Future<void>.delayed(Duration.zero);
          }
          expect(next.heldStatus, isNotNull);
          ServoMessage? stopRequest;
          device.handle = (r) {
            if (r.opcode == 0x23) {
              stopRequest = r;
              device.respond(r, kind: 1);
            } else {
              device.autoRespond(r);
            }
          };
          final stopped = controller.stop();
          next.heldStatus!.completeError(
            StateError('late profile STATUS failure'),
          );
          for (var i = 0; i < 20 && stopRequest == null; i++) {
            await Future<void>.delayed(Duration.zero);
          }
          await cancelled;
          expect(stopRequest, isNotNull);
          expect(controller.error, isNull);
          expect(controller.phase, isNot(contains('속도 변경 완료')));
          device.autoRespond(stopRequest!);
          await stopped;
          expect(controller.lastResult!.opcode, 0x23);
          expect(controller.error, isNull);
        },
      );

      test(
        'high-rate profile switch collects the old summary before applying and arming a new session',
        () async {
          final next = _WorkflowTelemetryTransport()
            ..mode = 3
            ..displayedMode = 3
            ..legacyMapping = false;
          next.values.addAll({
            0x2002: 0,
            0x2101: 1,
            0x2102: 2,
            0x2103: 3,
            0x2104: 4,
          });
          await connectWorkflow(next: next);
          await controller.playProductPreset(
            0,
            profile: profile(ServoSpeedPreset.rpm33),
          );
          expect(controller.telemetryArmed, isTrue);
          final before = device.requests.length;
          next.summaryBusyReplies = 1;
          await controller.playProductPreset(
            1,
            profile: profile(ServoSpeedPreset.rpm45, offset: 1),
          );
          final after = device.requests
              .skip(before)
              .map((r) => r.opcode)
              .toList();
          expect(after.indexOf(0x23), lessThan(after.indexOf(0x61)));
          expect(after.lastIndexOf(0x61), lessThan(after.indexOf(0x41)));
          expect(after.lastIndexOf(0x41), lessThan(after.indexOf(0x60)));
          expect(after.indexOf(0x60), lessThan(after.indexOf(0x22)));
          expect(after.where((v) => v == 0x61), hasLength(2));
          expect(after.where((v) => v == 0x22), hasLength(1));
          expect(controller.telemetrySummaryPending, isFalse);
          expect(controller.telemetryArmed, isTrue);
        },
      );

      test(
        'user STOP during BUSY summary cancels retries and the new profile ARM and START',
        () async {
          final next = _WorkflowTelemetryTransport()
            ..mode = 3
            ..displayedMode = 3
            ..legacyMapping = false;
          next.values.addAll({
            0x2002: 0,
            0x2101: 1,
            0x2102: 2,
            0x2103: 3,
            0x2104: 4,
          });
          await connectWorkflow(next: next);
          await controller.playProductPreset(
            0,
            profile: profile(ServoSpeedPreset.rpm33),
          );
          Future<void>? stopped;
          var stopRequested = false;
          device.handle = (r) {
            if (r.opcode == 0x61) {
              device.respond(r, kind: 3, code: 6);
              if (!stopRequested) {
                stopRequested = true;
                scheduleMicrotask(() => stopped = controller.stop());
              }
            } else {
              device.autoRespond(r);
            }
          };
          final before = device.requests.length;
          await expectLater(
            controller.playProductPreset(
              1,
              profile: profile(ServoSpeedPreset.rpm45, offset: 1),
            ),
            throwsA(anything),
          );
          await stopped;
          final after = device.requests
              .skip(before)
              .map((r) => r.opcode)
              .toList();
          expect(after.where((v) => v == 0x61), hasLength(1));
          for (final forbidden in [0x41, 0x44, 0x60, 0x22]) {
            expect(after, isNot(contains(forbidden)));
          }
          expect(controller.lastResult!.opcode, 0x23);
          expect(controller.error, isNull);
        },
      );

      test(
        'legacy 2.2 saved profile uses its existing initializer and parameter API without modern preparation',
        () async {
          await connectWorkflow(
            next: manualDevice()
              ..features = 0x7f
              ..minor = 2,
          );
          await controller.playProductPreset(
            0,
            profile: profile(ServoSpeedPreset.rpm33),
          );
          expect(writes(), hasLength(4));
          expect(opcodes().where((v) => v == 0x10), hasLength(1));
          for (final forbidden in [0x51, 0x52, 0x53, 0x54, 0x55]) {
            expect(opcodes(), isNot(contains(forbidden)));
          }
          expect(device.requests.singleWhere((r) => r.opcode == 0x22).payload, [
            0,
            255,
          ]);
        },
      );

      test(
        'FAULT profile play never enters initialization or recovery',
        () async {
          final next = manualDevice()
            ..state = 10
            ..evidence = 0;
          next.preparationExtra = _preparationData(
            journal: 1,
            phase: 17,
            generation: 39411,
            quarantine: 1,
            seed: 1,
          );
          await connectWorkflow(next: next);
          await expectLater(
            controller.playProductPreset(
              0,
              profile: profile(ServoSpeedPreset.rpm33),
            ),
            throwsA(anything),
          );
          expect(device.requests, isEmpty);
        },
      );

      test(
        'cold play applies all four verified values before one READY and negative START',
        () async {
          await connectWorkflow(next: manualDevice());
          await controller.playProductPreset(
            0,
            profile: profile(ServoSpeedPreset.rpm33),
          );
          expect(writes(), hasLength(4));
          expect(opcodes().where((op) => op == 0x10), hasLength(1));
          expect(opcodes().where((op) => op == 0x55), hasLength(1));
          expect(opcodes().where((op) => op == 0x22), hasLength(1));
          expect(device.requests.singleWhere((r) => r.opcode == 0x22).payload, [
            0,
            255,
          ]);
          expect(
            opcodes().lastIndexOf(0x41),
            lessThan(opcodes().indexOf(0x55)),
          );
          expect(controller.backups.where((b) => b.verified), hasLength(4));
          expect(device.values[0x2002], 0);
          expect(
            writes().map(
              (r) =>
                  ByteData.sublistView(r.payload).getUint16(0, Endian.little),
            ),
            isNot(contains(0x2004)),
          );
        },
      );

      test('unchanged manual profile skips every WRITE', () async {
        final next = manualDevice(ready: true);
        final p = profile(ServoSpeedPreset.rpm33);
        for (final e in p.values.entries) {
          next.values[e.key] = e.value.raw;
        }
        await connectWorkflow(next: next);
        await controller.playProductPreset(0, profile: p);
        expect(writes(), isEmpty);
        expect(opcodes().where((v) => v == 0x55), isEmpty);
        expect(opcodes().where((v) => v == 0x22), hasLength(1));
      });

      test(
        'automatic tuning preserves mode and ignores saved manual gains',
        () async {
          final next = manualDevice()..values[0x2002] = 0x11;
          await connectWorkflow(next: next);
          await controller.playProductPreset(
            0,
            profile: profile(ServoSpeedPreset.rpm33),
          );
          expect(writes(), isEmpty);
          expect(next.values[0x2002], 0x11);
          expect(next.values[0x2101], 1);
          expect(controller.speedProfileNote, contains('자동 튜닝'));
          final before = device.requests.length;
          await controller.playProductPreset(
            1,
            profile: profile(ServoSpeedPreset.rpm45, offset: 1),
          );
          expect(device.requests.skip(before).map((r) => r.opcode), [0x21]);
        },
      );

      test(
        'validates the whole fresh profile before the first WRITE',
        () async {
          await connectWorkflow(next: manualDevice());
          final p = profile(ServoSpeedPreset.rpm33);
          final bad = ServoSpeedProfile(
            preset: p.preset,
            values: {
              ...p.values,
              0x2104: const ServoSpeedProfileValue(raw: 30000, unit: 2),
            },
          );
          await expectLater(
            controller.playProductPreset(0, profile: bad),
            throwsA(anything),
          );
          expect(writes(), isEmpty);
          expect(opcodes(), isNot(contains(0x22)));
        },
      );

      test(
        'fresh unit change at the final pre-WRITE READ blocks the mutation',
        () async {
          await connectWorkflow(next: manualDevice());
          var reads = 0;
          device.handle = (r) {
            if (r.opcode == 0x40 &&
                ByteData.sublistView(r.payload).getUint16(0, Endian.little) ==
                    0x2101 &&
                ++reads == 3) {
              final m = ByteData(14)
                ..setInt32(0, 1, Endian.little)
                ..setInt32(4, 0, Endian.little)
                ..setInt32(8, 20000, Endian.little)
                ..setUint8(12, 3)
                ..setUint8(13, 1);
              device.respond(r, extra: m.buffer.asUint8List());
            } else {
              device.autoRespond(r);
            }
          };
          await expectLater(
            controller.playProductPreset(
              0,
              profile: profile(ServoSpeedPreset.rpm33),
            ),
            throwsA(anything),
          );
          expect(reads, 3);
          expect(writes(), isEmpty);
          expect(opcodes(), isNot(contains(0x22)));
        },
      );

      test(
        'more than ten round trips reuse bidirectional backups below the real 16-slot budget',
        () async {
          final next = manualDevice();
          await connectWorkflow(next: next);
          final a = profile(ServoSpeedPreset.rpm33),
              b = profile(ServoSpeedPreset.rpm45, offset: 1);
          await controller.playProductPreset(0, profile: a);
          await controller.playProductPreset(1, profile: b);
          await controller.playProductPreset(0, profile: a);
          expect(next.saved, hasLength(12));
          final before = writes().length;
          for (var i = 0; i < 12; i++) {
            await controller.playProductPreset(1, profile: b);
            await controller.playProductPreset(0, profile: a);
          }
          expect(next.saved, hasLength(12));
          expect(writes(), hasLength(before));
          expect(opcodes().where((v) => v == 0x44), hasLength(96));
          expect(opcodes().where((v) => v == 0x55), hasLength(1));
          expect(device.values[0x2101], 100);
        },
      );

      test(
        'same verified running profile uses SET_SPEED without STOP or SDO',
        () async {
          await connectWorkflow(next: manualDevice());
          final p = profile(ServoSpeedPreset.rpm33);
          await controller.playProductPreset(0, profile: p);
          final before = device.requests.length;
          await controller.playProductPreset(0, profile: p);
          expect(device.requests.skip(before).map((r) => r.opcode), [0x21]);
        },
      );

      for (final failureOpcode in [0x43, 0x44]) {
        test(
          'restore failure $failureOpcode does not fall back to WRITE or resume START',
          () async {
            await connectWorkflow(next: manualDevice());
            final a = profile(ServoSpeedPreset.rpm33),
                b = profile(ServoSpeedPreset.rpm45, offset: 1);
            await controller.playProductPreset(0, profile: a);
            await controller.playProductPreset(1, profile: b);
            await controller.playProductPreset(0, profile: a);
            final before = device.requests.length;
            device.handle = (r) {
              if (r.opcode == failureOpcode) {
                device.respond(r, kind: 3, code: 16);
              } else {
                device.autoRespond(r);
              }
            };
            await expectLater(
              controller.playProductPreset(1, profile: b),
              throwsA(isA<ServoCommandException>()),
            );
            final after = device.requests.skip(before).map((r) => r.opcode);
            expect(after, isNot(contains(0x41)));
            expect(after, isNot(contains(0x22)));
          },
        );
      }

      test(
        'STOP during store load cancels the future START and uses the captured device',
        () async {
          await connectWorkflow(next: manualDevice(ready: true));
          final store = _DeferredSpeedProfileStore();
          final playing = controller.playProductPreset(0, profilesStore: store);
          final cancelled = expectLater(playing, throwsA(anything));
          await Future<void>.delayed(Duration.zero);
          await controller.stop();
          store.pending.complete({
            ServoSpeedPreset.rpm33: profile(ServoSpeedPreset.rpm33),
          });
          await cancelled;
          expect(store.devices, ['test-device']);
          expect(writes(), isEmpty);
          expect(opcodes(), isNot(contains(0x22)));
          expect(controller.lastResult!.opcode, 0x23);
          expect(controller.error, isNull);
        },
      );

      test(
        'STOP during the final parameter READ prevents a later WRITE',
        () async {
          await connectWorkflow(next: manualDevice());
          var reads = 0;
          device.handle = (r) {
            if (r.opcode == 0x40 &&
                ByteData.sublistView(r.payload).getUint16(0, Endian.little) ==
                    0x2101) {
              reads++;
            }
            device.autoRespond(r);
          };
          Future<void>? stopped;
          var stopRequested = false;
          void listener() {
            if (reads == 3 && !stopRequested) {
              stopRequested = true;
              stopped = controller.stop();
            }
          }

          controller.addListener(listener);
          try {
            await expectLater(
              controller.playProductPreset(
                0,
                profile: profile(ServoSpeedPreset.rpm33),
              ),
              throwsA(anything),
            );
            await stopped;
            expect(stopped, isNotNull);
            expect(writes(), isEmpty);
            expect(opcodes(), isNot(contains(0x22)));
            expect(controller.lastResult!.opcode, 0x23);
            expect(controller.error, isNull);
          } finally {
            controller.removeListener(listener);
          }
        },
      );

      test(
        'late controlled STOP cannot replace the user STOP result or phase',
        () async {
          final next = manualDevice(ready: true)..state = 7;
          await connectWorkflow(next: next);
          ServoMessage? controlled;
          device.handle = (r) {
            if (r.opcode == 0x23 && controlled == null) {
              controlled = r;
              device.respond(r, kind: 1);
            } else {
              device.autoRespond(r);
            }
          };
          final playing = controller.playProductPreset(
            1,
            profile: profile(ServoSpeedPreset.rpm45, offset: 1),
          );
          final cancelled = expectLater(playing, throwsA(anything));
          for (var i = 0; i < 20 && controlled == null; i++) {
            await Future<void>.delayed(Duration.zero);
          }
          expect(controlled, isNotNull);
          await controller.stop();
          final userResult = controller.lastResult,
              userPhase = controller.phase;
          device.respond(controlled!, kind: 1);
          expect(controller.phase, userPhase);
          device.respond(controlled!);
          await cancelled;
          expect(controller.lastResult, same(userResult));
          expect(controller.phase, userPhase);
          expect(controller.error, isNull);
          expect(writes(), isEmpty);
          expect(opcodes(), isNot(contains(0x22)));
        },
      );

      test(
        'SDO demotion after a consumed PREPARE_OFF refuses a replay and does not START',
        () async {
          await connectWorkflow(next: manualDevice());
          await controller.playProductPreset(
            0,
            profile: profile(ServoSpeedPreset.rpm33),
          );
          final before = device.requests.length;
          device.handle = (r) {
            if (r.opcode == 0x40) {
              device.state = 2;
              device.evidence = 7;
            }
            device.autoRespond(r);
          };
          await expectLater(
            controller.playProductPreset(
              1,
              profile: profile(ServoSpeedPreset.rpm45, offset: 1),
            ),
            throwsA(anything),
          );
          final after = device.requests.skip(before).map((r) => r.opcode);
          expect(after, isNot(contains(0x55)));
          expect(after, isNot(contains(0x22)));
        },
      );

      test(
        'explicit settings READ initializes cold device and never prepares or drives',
        () async {
          await connectWorkflow(next: manualDevice());
          await controller.prepareSettingsForRead();
          expect(
            controller.parameters.keys,
            containsAll(ServoParameterDefinition.all.map((d) => d.index)),
          );
          expect(opcodes().where((v) => v == 0x10), hasLength(1));
          expect(opcodes(), isNot(contains(0x55)));
          expect(opcodes(), isNot(contains(0x22)));
          expect(writes(), isEmpty);
        },
      );

      test(
        'same profile reuses verified preparation after a definitive ARM rejection',
        () async {
          final next = _WorkflowTelemetryTransport()
            ..mode = 3
            ..displayedMode = 3
            ..legacyMapping = false;
          next.values.addAll({
            0x2002: 0,
            0x2101: 1,
            0x2102: 2,
            0x2103: 3,
            0x2104: 4,
          });
          await connectWorkflow(next: next);
          var reject = true;
          device.handle = (r) {
            if (r.opcode == 0x60 && reject) {
              reject = false;
              device.respond(r, kind: 3, code: 20);
            } else {
              device.autoRespond(r);
            }
          };
          final p = profile(ServoSpeedPreset.rpm33);
          await expectLater(
            controller.playProductPreset(0, profile: p),
            throwsA(isA<ServoCommandException>()),
          );
          expect(controller.preparedContextVerified, isTrue);
          final before = device.requests.length;
          await controller.playProductPreset(0, profile: p);
          final after = device.requests.skip(before).map((r) => r.opcode);
          for (final forbidden in [0x40, 0x41, 0x43, 0x44, 0x55]) {
            expect(after, isNot(contains(forbidden)));
          }
          expect(after.where((v) => v == 0x22), hasLength(1));
          expect(controller.unresolvedRequest, isNull);
        },
      );

      test(
        'STOP while RESTORE_CHECK is pending prevents RESTORE and profile resume',
        () async {
          await connectWorkflow(next: manualDevice());
          final a = profile(ServoSpeedPreset.rpm33),
              b = profile(ServoSpeedPreset.rpm45, offset: 1);
          await controller.playProductPreset(0, profile: a);
          await controller.playProductPreset(1, profile: b);
          await controller.playProductPreset(0, profile: a);
          ServoMessage? checking;
          device.handle = (r) {
            if (r.opcode == 0x43 && checking == null) {
              checking = r;
              device.respond(r, kind: 1);
            } else {
              device.autoRespond(r);
            }
          };
          final before = device.requests.length;
          final playing = controller.playProductPreset(1, profile: b);
          final cancelled = expectLater(playing, throwsA(anything));
          for (var i = 0; i < 20 && checking == null; i++) {
            await Future<void>.delayed(Duration.zero);
          }
          expect(checking, isNotNull);
          await controller.stop();
          device.autoRespond(checking!);
          await cancelled;
          final after = device.requests.skip(before).map((r) => r.opcode);
          expect(after, isNot(contains(0x44)));
          expect(after, isNot(contains(0x41)));
          expect(after, isNot(contains(0x22)));
          expect(controller.lastResult!.opcode, 0x23);
          expect(controller.error, isNull);
        },
      );
    });

    test(
      'default connection, STATUS and reconnect never issue automatic recovery commands',
      () async {
        final fault = _WorkflowTransport()
          ..state = 10
          ..driveError = 0x5441
          ..statusword = 0x06b8;
        await connectWorkflow(next: fault);
        expect(controller.automaticFaultRecovery, isFalse);
        expect(controller.automaticStopInitialization, isFalse);
        for (var index = 0; index < 3; ++index) {
          await controller.refreshStatus();
        }
        expect(device.requests, isEmpty);
        await controller.disconnect();
        final reconnected = _WorkflowTransport()..state = 10;
        device = reconnected;
        transport = reconnected;
        await controller.connectTransport(reconnected);
        await controller.refreshStatus();
        expect(reconnected.requests, isEmpty);
        expect(initialization.calls, isEmpty);
      },
    );

    test(
      'default STOP NOT_READY remains the actual STOP error without INITIALIZE',
      () async {
        await connectWorkflow(next: _WorkflowTransport()..state = 2);
        device.handle = (request) {
          if (request.opcode == 0x23) {
            device.respond(request, kind: 3, code: 11);
          } else {
            device.autoRespond(request);
          }
        };
        await expectLater(
          controller.stop(),
          throwsA(isA<ServoCommandException>()),
        );
        expect(opcodes(), [1, 0x23]);
        expect(controller.lastResult!.opcode, 0x23);
        expect(controller.lastResult!.status, 11);
        expect(controller.stopInitializationRecovered, isFalse);
        expect(controller.stopConfirmed, isFalse);
        expect(initialization.calls, isEmpty);
      },
    );

    group('cold STOP initialization, servo enable and zero speed', () {
      test(
        'initializes, prepares, enables servo, commands zero and closes with STOP',
        () async {
          await connectWorkflow();
          final originalParameters = Map<int, int>.of(device.values);
          await controller.stop();
          final commands = opcodes();
          expect(commands.indexOf(0x10), lessThan(commands.indexOf(0x52)));
          expect(commands.indexOf(0x55), lessThan(commands.indexOf(0x12)));
          expect(commands.indexOf(0x12), lessThan(commands.indexOf(0x20)));
          expect(commands.indexOf(0x20), lessThan(commands.indexOf(0x21)));
          expect(commands.indexOf(0x21), lessThan(commands.indexOf(0x23)));
          expect(device.requests.singleWhere((r) => r.opcode == 0x21).payload, [
            0,
            0,
            0,
            0,
          ]);
          for (final opcode in [0x10, 0x55, 0x12, 0x20, 0x21, 0x23]) {
            expect(commands.where((o) => o == opcode), hasLength(1));
          }
          expect(
            commands.where(
              (o) => [0x22, 0x40, 0x41, 0x50, 0x57, 0x60].contains(o),
            ),
            isEmpty,
          );
          expect(device.values, originalParameters);
          expect(controller.stopConfirmed, isTrue);
          expect(controller.lastResult!.opcode, 0x23);
          expect(controller.status!.state, 4);
          expect(controller.status!.evidence & 15, 15);
          expect(controller.preparationStatus!.journal, 2);
          expect(controller.error, isNull);
        },
      );

      for (final state in [2, 4, 5, 6, 7, 10]) {
        test(
          'state $state keeps direct STOP without initialization or OPEN_OFF',
          () async {
            await connectWorkflow(next: _WorkflowTransport()..state = state);
            await controller.stop();
            expect(opcodes(), [1, 0x23, 0x51]);
            expect(initialization.calls, isEmpty);
          },
        );
      }

      for (final opcode in [0x20, 0x21]) {
        for (final failure in ['device error', 'ATT error']) {
          test(
            'cold STOP $opcode $failure attempts cleanup without replay',
            () async {
              await connectWorkflow();
              device.handle = (request) {
                if (request.opcode == opcode) {
                  if (failure == 'ATT error') {
                    throw PlatformException(
                      code: 'writeCharacteristic',
                      message: 'GATT_UNLIKELY (14)',
                    );
                  }
                  device.respond(request, kind: 3, code: 13);
                } else {
                  device.autoRespond(request);
                }
              };
              await expectLater(controller.stop(), throwsA(isA<StateError>()));
              expect(opcodes().where((o) => o == opcode), hasLength(1));
              expect(opcodes().where((o) => o == 0x23), hasLength(1));
              if (opcode == 0x20) expect(opcodes(), isNot(contains(0x21)));
              expect(opcodes(), isNot(contains(0x22)));
              expect(controller.stopConfirmed, isTrue);
              expect(controller.error, contains('서보 활성화'));
              if (failure == 'ATT error') {
                expect(controller.unresolvedRequest!.opcode, opcode);
                expect(controller.lastCommandWriteFailure!.opcode, opcode);
              }
            },
          );
        }
      }

      for (final failure in [
        'disabled',
        'nonzero target',
        'invalid feedback',
      ]) {
        test(
          'failed SERVO_ON readback $failure prevents SET_SPEED and still stops',
          () async {
            await connectWorkflow();
            device.handle = (request) {
              device.autoRespond(request);
              if (request.opcode == 0x20) {
                if (failure == 'disabled') device.statusword = 0x40;
                if (failure == 'nonzero target') device.targetRaw = 1;
                if (failure == 'invalid feedback') {
                  device.feedbackAgeUs = 0xffffffff;
                }
              }
              if (request.opcode == 0x23) device.feedbackAgeUs = 0xffffffff;
            };
            await expectLater(controller.stop(), throwsA(isA<StateError>()));
            expect(opcodes().where((o) => o == 0x20), hasLength(1));
            expect(opcodes(), isNot(contains(0x21)));
            expect(opcodes().where((o) => o == 0x23), hasLength(1));
            expect(controller.error, contains('서보 활성화'));
          },
        );
      }

      test(
        'SET_SPEED nonzero echo cannot complete cold STOP preparation',
        () async {
          await connectWorkflow();
          device.handle = (request) {
            if (request.opcode == 0x21) {
              device.respond(
                request,
                extra: [
                  ...ServoPayload.i32(0),
                  ...ServoPayload.i32(0),
                  ...ServoPayload.i32(1),
                ],
              );
            } else {
              device.autoRespond(request);
            }
          };
          await expectLater(controller.stop(), throwsA(isA<StateError>()));
          expect(opcodes().where((o) => o == 0x21), hasLength(1));
          expect(opcodes().where((o) => o == 0x23), hasLength(1));
          expect(controller.error, contains('목표 raw'));
        },
      );

      test(
        'fresh running state replaces cached UNINIT and bypasses preparation',
        () async {
          await connectWorkflow();
          device.state = 7;
          await controller.stop();
          expect(opcodes(), [1, 0x23, 0x51]);
          expect(controller.stopConfirmed, isTrue);
        },
      );

      test(
        'failed STOP after OPEN_OFF remains a STOP failure without replay',
        () async {
          await connectWorkflow();
          device.handle = (request) {
            if (request.opcode == 0x23) {
              device.respond(request, kind: 3, code: 13);
            } else {
              device.autoRespond(request);
            }
          };
          await expectLater(
            controller.stop(),
            throwsA(isA<ServoCommandException>()),
          );
          expect(controller.stopConfirmed, isFalse);
          expect(controller.lastResult!.opcode, 0x23);
          expect(controller.lastResult!.status, 13);
          expect(opcodes().where((o) => o == 0x12), hasLength(1));
          expect(opcodes().where((o) => o == 0x23), hasLength(1));
        },
      );

      test(
        'disconnect during initialization prevents OPEN_OFF on the next connection',
        () async {
          await connectWorkflow();
          final held = Completer<ServoMessage>();
          device.handle = (request) {
            if (request.opcode == 0x10) {
              held.complete(request);
            } else {
              device.autoRespond(request);
            }
          };
          final stopped = controller.stop();
          final rejected = expectLater(stopped, throwsA(anything));
          final initializing = await held.future;
          final previous = device;
          await controller.disconnect();
          await rejected;
          final next = _WorkflowTransport();
          await controller.connectTransport(next);
          previous.respond(initializing);
          await Future<void>.delayed(Duration.zero);
          expect(next.requests, isEmpty);
          expect(
            previous.requests.where((r) => [0x12, 0x23].contains(r.opcode)),
            isEmpty,
          );
          expect(controller.stopConfirmed, isFalse);
        },
      );

      for (final failure in ['ACTIVE', 'quarantine', 'slots', 'frame fault']) {
        test(
          '$failure blocks cold initialization and never opens or starts',
          () async {
            final next = _WorkflowTransport();
            next.preparationExtra = _preparationData(
              journal: failure == 'ACTIVE' ? 1 : 2,
              phase: failure == 'ACTIVE' ? 17 : 13,
              quarantine: failure == 'quarantine' ? 1 : 0,
              slotCount: failure == 'slots' ? 1 : 0,
              slotBitmap: failure == 'slots' ? 1024 : 0,
              rawFrame: failure == 'frame fault' ? 1 : 0,
              seed: 1,
            );
            await connectWorkflow(next: next);
            await expectLater(controller.stop(), throwsA(isA<StateError>()));
            expect(opcodes(), [1, 0x51]);
            expect(controller.stopConfirmed, isFalse);
          },
        );
      }

      test(
        'initialization failure is not retried or followed by OPEN_OFF',
        () async {
          await connectWorkflow();
          device.handle = (request) {
            if (request.opcode == 0x10) {
              device.respond(request, kind: 3, code: 13);
            } else {
              device.autoRespond(request);
            }
          };
          await expectLater(
            controller.stop(),
            throwsA(isA<ServoCommandException>()),
          );
          await expectLater(controller.stop(), throwsA(isA<StateError>()));
          expect(opcodes().where((o) => o == 0x10), hasLength(1));
          expect(
            opcodes().where((o) => [0x12, 0x20, 0x21, 0x22, 0x23].contains(o)),
            isEmpty,
          );
        },
      );

      for (final failure in [
        'target',
        'CW',
        'WKC',
        'stale',
        'enabled',
        'alarm',
      ]) {
        test(
          'bad zero-output proof $failure still closes with STOP and reports failure',
          () async {
            await connectWorkflow();
            device.handle = (request) {
              device.autoRespond(request);
              if (request.opcode == 0x12) {
                if (failure == 'target') device.targetRaw = 10;
                if (failure == 'CW') device.controlword = 15;
                if (failure == 'WKC') device.wkcWire = 0;
                if (failure == 'stale') device.feedbackAgeUs = 0xffffffff;
                if (failure == 'enabled') device.statusword = 0x27;
                if (failure == 'alarm') device.driveError = 1;
              }
              if (request.opcode == 0x23) {
                device.feedbackAgeUs = 0xffffffff;
              }
            };
            await expectLater(controller.stop(), throwsA(isA<StateError>()));
            expect(opcodes().where((o) => o == 0x23), hasLength(1));
            expect(controller.stopConfirmed, isTrue);
            expect(controller.error, contains('0RPM'));
            expect(
              opcodes().where((o) => [0x20, 0x21, 0x22].contains(o)),
              isEmpty,
            );
          },
        );
      }
    });

    test(
      'real explicit methods initialize, verify 8 to 3, convert legacy PDO and prepare once without motion',
      () async {
        await beforePrepare();
        expect(controller.modeStatus!.modeAfter, 3);
        expect(controller.modeStatus!.modeDisplay, 3);
        expect(controller.pdoStatus!.mappingCode, 0);
        expect(controller.pdoStatus!.mappingWriteAttempts, 0);
        expect(
          device.requests
              .where((request) => request.opcode == 0x53)
              .single
              .payload,
          [8],
        );
        expect(
          device.requests
              .where((request) => request.opcode == 0x54)
              .map((request) => request.payload),
          [
            [0],
            [0],
            [1],
            [0],
          ],
        );
        await controller.prepareForOperation();
        expect(controller.preparationResult!.message.opcode, 0x55);
        expect(controller.preparationResult!.communicationPrepared, isTrue);
        expect(controller.preparedContextProtected, isTrue);
        expect(controller.status!.state, 4);
        expect(controller.status!.evidence & 7, 7);
        expect(controller.preparationStatus!.transport!.owner, 0);
        expect(controller.preparationStatus!.transport!.seedReady, isTrue);
        expect(initialization.completed, [('test-device', _boot)]);
        expect(initialization.attempted, isEmpty);
        expect(
          opcodes().where(
            (opcode) => [0x22, 0x23, 0x50, 0x57, 0x60].contains(opcode),
          ),
          isEmpty,
        );
        final readyCommands = device.requests.length;
        await controller.refreshStatus();
        await controller.refreshPreparationStatus();
        expect(
          device.requests.skip(readyCommands).map((request) => request.opcode),
          [0x51],
        );
      },
    );

    test(
      'offline approved method sequence preserves tuning and uses one explicit START and STOP',
      () async {
        await connectWorkflow();
        final originalParameters = Map<int, int>.of(device.values);
        await controller.initialize();
        await confirmModeAndMapping();
        expect(await controller.readRatio(), (10, 1));
        await controller.prepareForOperation();
        final afterReady = device.requests.length;
        await controller.startProductRpm(5);
        expect(controller.preparedContextProtected, isFalse);
        expect(
          device.requests
              .where((request) => request.opcode == 0x22)
              .single
              .payload,
          ServoPayload.i32(-5000000),
        );
        await controller.stop();
        expect(controller.stopConfirmed, isTrue);
        expect(controller.lastResult!.opcode, 0x23);
        expect(controller.status!.state, 4);
        expect(controller.status!.evidence & 15, 15);
        await controller.release();
        await controller.refreshStatus();
        expect(controller.status!.owner, 0);
        expect(controller.token, BigInt.zero);
        expect(device.values, originalParameters);
        expect(opcodes().where((opcode) => opcode == 0x41), isEmpty);
        expect(
          device.requests
              .skip(afterReady)
              .where(
                (request) => [
                  0x10,
                  0x40,
                  0x41,
                  0x50,
                  0x52,
                  0x53,
                  0x54,
                  0x55,
                  0x57,
                ].contains(request.opcode),
              ),
          isEmpty,
        );
        expect(opcodes().where((opcode) => opcode == 0x22), hasLength(1));
        expect(opcodes().where((opcode) => opcode == 0x23), hasLength(1));
      },
    );

    test(
      'bit14 FAULT INITIALIZE is one explicit request and tolerates invalid retained PDO history',
      () async {
        final fault = _WorkflowTransport()
          ..state = 10
          ..driveError = 0x5441
          ..statusword = 0x06b8
          ..controlword = 15
          ..targetRaw = 12345;
        fault.preparationExtra = _preparationData(
          journal: 1,
          phase: 17,
          generation: 40000,
          seed: 1,
        );
        await connectWorkflow(next: fault);
        await controller.initialize();
        expect(opcodes().where((opcode) => opcode == 0x10), hasLength(1));
        expect(
          opcodes().where((opcode) => [0x50, 0x57, 0x22].contains(opcode)),
          isEmpty,
        );
        expect(controller.lastResult!.opcode, 0x10);
        expect(controller.status!.state, 2);
        expect(controller.status!.feedbackValid, isFalse);
        expect(controller.preparationStatus!.journal, 2);
      },
    );

    test(
      'FAULT INITIALIZE without bit14 is rejected before INITIALIZE or RECOVER',
      () async {
        await connectWorkflow(
          next: _WorkflowTransport()
            ..state = 10
            ..features = 0x3fff,
        );
        await expectLater(controller.initialize(), throwsA(anything));
        expect(
          opcodes().where((opcode) => [0x10, 0x50, 0x57].contains(opcode)),
          isEmpty,
        );
        expect(initialization.calls, isEmpty);
      },
    );

    test(
      'explicit RECOVER preserves its own opcode and does not append INITIALIZE or START',
      () async {
        final fault = _WorkflowTransport()..state = 10;
        fault.preparationExtra = _preparationData(
          journal: 1,
          phase: 28,
          generation: 40000,
          seed: 1,
        );
        await connectWorkflow(next: fault);
        await controller.recover();
        expect(opcodes().where((opcode) => opcode == 0x50), hasLength(1));
        expect(
          opcodes().where((opcode) => [0x10, 0x22, 0x57].contains(opcode)),
          isEmpty,
        );
        expect(controller.lastResult!.opcode, 0x50);
        expect(controller.status!.state, 2);
        expect(initialization.calls, isEmpty);
      },
    );

    test(
      'DONE diagnostic skips explicit RECOVER without manufacturing a recovery result',
      () async {
        await connectWorkflow();
        await controller.recover();
        expect(
          opcodes().where(
            (opcode) => [0x10, 0x50, 0x57, 0x22].contains(opcode),
          ),
          isEmpty,
        );
        expect(controller.lastResult?.opcode, isNot(0x50));
        expect(controller.preparationStatus!.journal, 2);
      },
    );

    test(
      'failed INITIALIZE storage reservation prevents INITIALIZE transmission',
      () async {
        final store = _MemoryInitializationStore()
          ..failure = StateError('reservation disk failure');
        await connectWorkflow(store: store);
        await expectLater(controller.initialize(), throwsA(anything));
        expect(
          opcodes().where(
            (opcode) => [0x10, 0x50, 0x57, 0x22].contains(opcode),
          ),
          isEmpty,
        );
        expect(store.calls, [('test-device', _boot)]);
        expect(store.completed, isEmpty);
      },
    );

    test(
      'a failed initialization reservation belongs to its boot, not every later boot',
      () async {
        final store = _MemoryInitializationStore()
          ..attempted.add('test-device|$_boot');
        await connectWorkflow(store: store);
        await expectLater(controller.initialize(), throwsA(anything));
        await controller.disconnect();
        final nextBoot = _boot + BigInt.one;
        device = _WorkflowTransport()
          ..infoBoot = nextBoot
          ..statusBoot = nextBoot;
        transport = device;
        await controller.connectTransport(device);
        await controller.initialize();
        expect(opcodes().where((opcode) => opcode == 0x10), hasLength(1));
        expect(store.completed, [('test-device', nextBoot)]);
        expect(store.attempted, {'test-device|$_boot'});
      },
    );

    for (final fullError in [false, true]) {
      test(
        '${fullError ? "extended" : "short"} INITIALIZE error is preserved and its boot reservation survives reconnect and controller replacement',
        () async {
          final store = _MemoryInitializationStore();
          final failed = _WorkflowTransport()..state = 10;
          failed.handle = (request) {
            if (request.opcode == 0x10) {
              expect(store.attempted, contains('test-device|$_boot'));
              failed.respond(
                request,
                kind: 3,
                code: 13,
                extra: fullError
                    ? _workflowData(
                        dataKind: 1,
                        code: 4,
                        ttCode: 13,
                        journal: 2,
                      )
                    : const [],
              );
            } else {
              failed.autoRespond(request);
            }
          };
          await connectWorkflow(next: failed, store: store);
          await expectLater(
            controller.initialize(),
            throwsA(
              isA<ServoCommandException>().having(
                (error) => error.code,
                'code',
                13,
              ),
            ),
          );
          expect(controller.lastResult!.opcode, 0x10);
          expect(controller.lastResult!.payload.length, fullError ? 36 : 12);
          expect(store.completed, isEmpty);
          await expectLater(controller.initialize(), throwsA(anything));
          expect(
            failed.requests.where((request) => request.opcode == 0x10),
            hasLength(1),
          );
          await connectWorkflow(
            next: _WorkflowTransport()..state = 10,
            store: store,
          );
          await expectLater(controller.initialize(), throwsA(anything));
          expect(
            opcodes().where((opcode) => [0x10, 0x50, 0x57].contains(opcode)),
            isEmpty,
          );
        },
      );
    }

    for (final badProof in ['payload', 'prefix', 'STATUS', 'DONE', 'seed']) {
      test(
        'INITIALIZE $badProof mismatch cannot clear the persistent reservation',
        () async {
          final next = _WorkflowTransport();
          var initialized = false;
          next.handle = (request) {
            if (request.opcode == 0x10 && badProof == 'payload') {
              next.respond(request, extra: [0]);
              return;
            }
            if (request.opcode == 0x10 && badProof == 'prefix') {
              next
                ..state = 2
                ..evidence = 7;
              next.respond(request, responseEvidence: 3);
              return;
            }
            next.autoRespond(request);
            if (request.opcode == 0x10) {
              initialized = true;
              if (badProof == 'STATUS') next.state = 4;
            }
          };
          next.beforeStatusRead = () {
            if (initialized && (badProof == 'DONE' || badProof == 'seed')) {
              next.preparationExtra = _preparationData(
                journal: badProof == 'DONE' ? 1 : 2,
                phase: 13,
                seed: badProof == 'seed' ? 0 : 1,
              );
            }
          };
          await connectWorkflow(next: next);
          await expectLater(controller.initialize(), throwsA(anything));
          expect(initialization.attempted, contains('test-device|$_boot'));
          expect(initialization.completed, isEmpty);
          expect(opcodes().where((opcode) => opcode == 0x10), hasLength(1));
        },
      );
    }

    test(
      'INITIALIZE timeout remains unresolved and is never automatically repeated',
      () async {
        final next = _WorkflowTransport();
        next.handle = (request) {
          if (request.opcode == 0x10) {
            next.respond(request, kind: 1);
          } else {
            next.autoRespond(request);
          }
        };
        await connectWorkflow(
          next: next,
          timeoutFor: (opcode) =>
              Duration(milliseconds: opcode == 0x10 ? 20 : 500),
        );
        await expectLater(
          controller.initialize(),
          throwsA(isA<TimeoutException>()),
        );
        expect(controller.unresolvedRequest!.opcode, 0x10);
        await controller.refreshStatus();
        await expectLater(controller.initialize(), throwsA(anything));
        expect(opcodes().where((opcode) => opcode == 0x10), hasLength(1));
        expect(initialization.completed, isEmpty);
      },
    );

    test(
      'mode and PDO commands accept independently verified READY without a duplicate initialization',
      () async {
        await connectWorkflow();
        await controller.initialize();
        device.state = 4;
        await controller.refreshStatus();
        final before = device.requests.length;
        await confirmModeAndMapping();
        expect(controller.modeStatus!.modeDisplay, 3);
        expect(controller.pdoStatus!.mappingCode, 0);
        expect(controller.status!.state, 4);
        expect(
          device.requests
              .skip(before)
              .where((request) => [0x10, 0x22, 0x55].contains(request.opcode)),
          isEmpty,
        );
      },
    );

    test(
      'GET_RATIO independently reads numerator and denominator before preparation',
      () async {
        await connectWorkflow(
          next: _WorkflowTransport()
            ..queriedRatioN = 20
            ..queriedRatioD = 3,
        );
        final ratio = await controller.readRatio();
        expect(ratio, (20, 3));
        expect(
          device.requests
              .where((request) => request.opcode == 0x31)
              .single
              .payload,
          isEmpty,
        );
        expect(controller.status!.ratioN, 10);
        expect(controller.status!.ratioD, 1);
        expect(
          opcodes().where(
            (opcode) => [0x10, 0x30, 0x41, 0x50].contains(opcode),
          ),
          isEmpty,
        );
      },
    );

    for (final malformed in ['length', 'range']) {
      test(
        'GET_RATIO $malformed error cannot become a baseline ratio or trigger a write',
        () async {
          await connectWorkflow();
          device.handle = (request) {
            if (request.opcode == 0x31) {
              device.respond(
                request,
                extra: malformed == 'length'
                    ? ServoPayload.u32(10)
                    : [...ServoPayload.u32(0), ...ServoPayload.u32(1)],
              );
            } else {
              device.autoRespond(request);
            }
          };
          await expectLater(
            controller.readRatio(),
            throwsA(isA<FormatException>()),
          );
          expect(
            opcodes().where(
              (opcode) => [0x30, 0x41, 0x50, 0x22].contains(opcode),
            ),
            isEmpty,
          );
        },
      );
    }

    test(
      'MODE_PV uses fresh expected-current 8 rather than target 3 and verifies with separate MODE_READ',
      () async {
        await connectWorkflow();
        await controller.initialize();
        await controller.readOperatingMode();
        expect(controller.modeStatus!.modeAfter, 8);
        final before = device.requests.length;
        await controller.setVelocityOperatingMode(8);
        final modeRequests = device.requests
            .skip(before)
            .where((request) => [0x52, 0x53].contains(request.opcode))
            .toList();
        expect(modeRequests.map((request) => request.opcode), [
          0x52,
          0x53,
          0x52,
        ]);
        expect(modeRequests.map((request) => request.payload), [
          <int>[],
          [8],
          <int>[],
        ]);
        expect(controller.modeStatus!.modeDisplay, 3);
      },
    );

    test(
      'already matching mode and PDO do not write mode or mapping',
      () async {
        final next = _WorkflowTransport()
          ..mode = 3
          ..displayedMode = 3
          ..legacyMapping = false;
        await connectWorkflow(next: next);
        await controller.initialize();
        await controller.readOperatingMode();
        await controller.setVelocityOperatingMode(3);
        await controller.inspectPdoMapping();
        await controller.applyLegacyPdoMapping();
        expect(opcodes().where((opcode) => opcode == 0x53), isEmpty);
        expect(
          device.requests
              .where((request) => request.opcode == 0x54)
              .every((request) => request.payload.single == 0),
          isTrue,
        );
      },
    );

    for (final malformed in [
      'short',
      'kind',
      'read write-attempted',
      'invalid values',
    ]) {
      test(
        'MODE_READ $malformed cannot establish valid current mode for a write',
        () async {
          await connectWorkflow();
          await controller.initialize();
          device.handle = (request) {
            if (request.opcode == 0x52) {
              device.respond(
                request,
                extra: malformed == 'short'
                    ? const []
                    : _workflowData(
                        dataKind: malformed == 'kind' ? 3 : 2,
                        modeValid: malformed == 'read write-attempted'
                            ? 15
                            : (malformed == 'invalid values' ? 0 : 7),
                      ),
              );
            } else {
              device.autoRespond(request);
            }
          };
          await expectLater(controller.readOperatingMode(), throwsA(anything));
          await expectLater(
            controller.setVelocityOperatingMode(8),
            throwsA(anything),
          );
          expect(opcodes().where((opcode) => opcode == 0x53), isEmpty);
        },
      );
    }

    for (final failure in [
      'short error',
      'DISPLAY_PENDING',
      'independent readback',
    ]) {
      test('MODE_PV $failure is not verified or resent', () async {
        await connectWorkflow();
        await controller.initialize();
        await controller.readOperatingMode();
        device.handle = (request) {
          if (request.opcode == 0x53 && failure != 'independent readback') {
            device.respond(
              request,
              kind: 3,
              code: 18,
              extra: failure == 'short error'
                  ? const []
                  : _workflowData(
                      dataKind: 2,
                      code: 4,
                      ttCode: 18,
                      before: 8,
                      display: 8,
                      modeValid: 15,
                    ),
            );
          } else {
            device.autoRespond(request);
            if (request.opcode == 0x53) device.displayedMode = 8;
          }
        };
        await expectLater(
          controller.setVelocityOperatingMode(8),
          throwsA(anything),
        );
        expect(opcodes().where((opcode) => opcode == 0x53), hasLength(1));
        expect(controller.modeStatus?.modeDisplay, isNot(3));
        expect(
          opcodes().where((opcode) => [0x22, 0x55].contains(opcode)),
          isEmpty,
        );
      });
    }

    test(
      'UNKNOWN mapping query cannot authorize a legacy conversion',
      () async {
        await connectWorkflow();
        await controller.initialize();
        device.handle = (request) {
          if (request.opcode == 0x54) {
            device.respond(
              request,
              extra: _workflowData(dataKind: 3, flags: 2, mappingCode: 2),
            );
          } else {
            device.autoRespond(request);
          }
        };
        await controller.inspectPdoMapping();
        expect(controller.pdoStatus!.mappingCode, 2);
        await expectLater(
          controller.applyLegacyPdoMapping(),
          throwsA(anything),
        );
        expect(
          device.requests
              .where((request) => request.opcode == 0x54)
              .every((request) => request.payload.single == 0),
          isTrue,
        );
      },
    );

    for (final failure in [
      'write count',
      'write uncertain',
      'independent readback',
    ]) {
      test(
        'PDO conversion $failure cannot establish a verified mapping',
        () async {
          await connectWorkflow();
          await controller.initialize();
          await controller.inspectPdoMapping();
          var applied = false;
          device.handle = (request) {
            if (request.opcode == 0x54 &&
                request.payload.single == 1 &&
                failure != 'independent readback') {
              applied = true;
              device.respond(
                request,
                kind: failure == 'write uncertain' ? 3 : 2,
                code: failure == 'write uncertain' ? 13 : 0,
                extra: _workflowData(
                  dataKind: 3,
                  flags: 0x0a,
                  mappingCode: failure == 'write uncertain' ? 4 : 6,
                  mappingWrites: 19,
                  ttCode: failure == 'write uncertain' ? 13 : 0,
                  mismatchIndex: 0x1602,
                  mismatchSub: 1,
                ),
              );
            } else if (request.opcode == 0x54 &&
                request.payload.single == 0 &&
                applied) {
              device.respond(
                request,
                extra: _workflowData(dataKind: 3, flags: 0x12, mappingCode: 1),
              );
            } else {
              device.autoRespond(request);
              if (request.opcode == 0x54 && request.payload.single == 1) {
                applied = true;
              }
            }
          };
          await expectLater(
            controller.applyLegacyPdoMapping(),
            throwsA(anything),
          );
          expect(
            device.requests.where(
              (request) =>
                  request.opcode == 0x54 && request.payload.single == 1,
            ),
            hasLength(1),
          );
          expect(
            opcodes().where((opcode) => [0x22, 0x55].contains(opcode)),
            isEmpty,
          );
        },
      );
    }

    test(
      'verified PREPARE protects the single-use context from further SDO and repeated preparation',
      () async {
        await beforePrepare();
        await controller.prepareForOperation();
        final count = device.requests.length;
        final forbidden = <Future<void> Function()>[
          () async {
            await controller.readParameter(0x2103);
          },
          () => controller.writeParameter(0x2103, 15),
          controller.readRatio,
          controller.readOperatingMode,
          () => controller.setVelocityOperatingMode(3),
          controller.inspectPdoMapping,
          controller.applyLegacyPdoMapping,
        ];
        for (final operation in forbidden) {
          await expectLater(operation(), throwsA(anything));
        }
        final verified = controller.preparationResult;
        expect(await controller.prepareForOperation(), same(verified));
        expect(device.requests.length, count);
        expect(controller.canReadSettings, isFalse);
        expect(opcodes().where((opcode) => opcode == 0x55), hasLength(1));
      },
    );

    group('material playback boundaries', () {
      for (final change in ['FAULT', 'authority']) {
        test(
          'fresh $change after a held ARM prevents modern START without claiming again',
          () async {
            final next = _WorkflowTelemetryTransport()
              ..state = 4
              ..evidence = 7;
            await connectWorkflow(next: next);
            final held = Completer<ServoMessage>();
            next.handle = (request) {
              if (request.opcode == 0x60) {
                held.complete(request);
                next.respond(request, kind: 1);
              } else {
                next.autoRespond(request);
              }
            };
            final play = controller.startProductPreset(0);
            final blocked = expectLater(play, throwsA(anything));
            final arm = await held.future;
            if (change == 'FAULT') {
              next
                ..state = 10
                ..evidence = 0;
            } else {
              next
                ..owner = 0
                ..statusToken = BigInt.zero;
            }
            await controller.refreshStatus();
            next.autoRespond(arm);
            await blocked;
            expect(opcodes().where((opcode) => opcode == 0x22), isEmpty);
            expect(opcodes().where((opcode) => opcode == 0x60), hasLength(1));
            expect(opcodes().where((opcode) => opcode == 1), hasLength(1));
          },
        );
      }

      test(
        'STOP scheduled at START phase prevents every queued START packet and preserves STOP',
        () async {
          await connectWorkflow();
          Future<void>? stopping;
          var scheduled = false;
          void listener() {
            if (!scheduled && controller.phase == 'START 요청 중') {
              scheduled = true;
              scheduleMicrotask(() => stopping = controller.stop());
            }
          }

          controller.addListener(listener);
          try {
            await expectLater(
              controller.startProductPreset(0),
              throwsA(anything),
            );
            expect(scheduled, isTrue);
            await stopping;
            expect(
              device.rawPackets.where(
                (packet) =>
                    packet.length >= 15 &&
                    ByteData.sublistView(
                          Uint8List.fromList(packet),
                        ).getUint16(8, Endian.little) ==
                        0 &&
                    packet[14] == 0x22,
              ),
              isEmpty,
            );
            expect(opcodes().where((opcode) => opcode == 0x22), isEmpty);
            expect(controller.unresolvedRequest, isNull);
            expect(controller.lastResult!.opcode, 0x23);
            expect(controller.stopConfirmed, isTrue);
          } finally {
            controller.removeListener(listener);
          }
        },
      );

      test(
        'STOP during the first START fragment preserves partial-send uncertainty without another fragment or replay',
        () async {
          final next = _HookedWorkflowTransport();
          await connectWorkflow(next: next);
          Future<void>? stopping;
          int? startMessageId;
          next.afterPacket = (packet) {
            if (startMessageId != null || packet.length < 15) return;
            final header = ByteData.sublistView(Uint8List.fromList(packet));
            if (header.getUint16(8, Endian.little) == 0 && packet[14] == 0x22) {
              startMessageId = header.getUint32(4, Endian.little);
              // The fake peripheral discards its incomplete request, allowing a
              // successful STOP to independently test the host's uncertainty.
              next._assembly.reset();
              stopping = controller.stop();
            }
          };
          await expectLater(
            controller.startProductPreset(0),
            throwsA(anything),
          );
          await stopping;
          expect(startMessageId, isNotNull);
          expect(
            next.rawPackets.where(
              (packet) =>
                  ByteData.sublistView(
                    Uint8List.fromList(packet),
                  ).getUint32(4, Endian.little) ==
                  startMessageId,
            ),
            hasLength(1),
          );
          expect(controller.unresolvedRequest!.opcode, 0x22);
          expect(controller.lastResult!.opcode, 0x23);
          expect(opcodes().where((opcode) => opcode == 0x22), isEmpty);
          await controller.refreshStatus();
          await expectLater(
            controller.startProductPreset(0),
            throwsA(anything),
          );
          expect(
            next.rawPackets.where(
              (packet) =>
                  ByteData.sublistView(
                    Uint8List.fromList(packet),
                  ).getUint32(4, Endian.little) ==
                  startMessageId,
            ),
            hasLength(1),
          );
        },
      );

      test(
        'STOP queued by ARM capability inspection prevents every ARM packet without an unresolved marker',
        () async {
          final next = _WorkflowTelemetryTransport()
            ..state = 4
            ..evidence = 7;
          controller.dispose();
          device = next;
          transport = next;
          final hooked = _HighRateHookController(
            initializationStore: _MemoryInitializationStore(),
          );
          controller = hooked;
          await controller.connectTransport(next);
          Future<void>? stopping;
          var scheduled = false;
          hooked.onHighRateRead = () {
            if (scheduled) return;
            scheduled = true;
            scheduleMicrotask(() => stopping = controller.stop());
          };
          await expectLater(
            controller.startProductPreset(0),
            throwsA(anything),
          );
          await stopping;
          expect(scheduled, isTrue);
          expect(
            next.rawPackets.where(
              (packet) =>
                  packet.length >= 15 &&
                  ByteData.sublistView(
                        Uint8List.fromList(packet),
                      ).getUint16(8, Endian.little) ==
                      0 &&
                  packet[14] == 0x60,
            ),
            isEmpty,
          );
          expect(
            opcodes().where((opcode) => [0x60, 0x22].contains(opcode)),
            isEmpty,
          );
          expect(controller.unresolvedRequest, isNull);
          expect(controller.lastResult!.opcode, 0x23);
        },
      );

      for (final opcode in [0x10, 0x53, 0x54]) {
        test(
          'malformed 36-byte ERROR for ${opcode.toRadixString(16)} preserves the original command error',
          () async {
            await connectWorkflow();
            if (opcode != 0x10) await controller.initialize();
            if (opcode == 0x53) await controller.readOperatingMode();
            device.handle = (request) {
              if (request.opcode == opcode) {
                device.respond(
                  request,
                  kind: 3,
                  code: 13,
                  extra: List<int>.filled(24, 0),
                );
              } else {
                device.autoRespond(request);
              }
            };
            final operation = switch (opcode) {
              0x10 => controller.initialize(),
              0x53 => controller.setVelocityOperatingMode(8),
              _ => controller.inspectPdoMapping(),
            };
            await expectLater(
              operation,
              throwsA(
                isA<ServoCommandException>()
                    .having((error) => error.response.opcode, 'opcode', opcode)
                    .having((error) => error.code, 'status', 13)
                    .having(
                      (error) => error.response.payload.length,
                      'payload length',
                      36,
                    ),
              ),
            );
            expect(controller.lastResult!.opcode, opcode);
            expect(controller.lastResult!.status, 13);
          },
        );
      }

      for (final entry in {0x52: 30, 0x53: 30, 0x54: 60, 0x55: 90}.entries) {
        testWidgets(
          '${entry.key.toRadixString(16)} keeps its ${entry.value}-second final-result timeout',
          (tester) async {
            await connectWorkflow();
            await controller.initialize();
            if (entry.key == 0x53) await controller.readOperatingMode();
            if (entry.key == 0x55) await confirmModeAndMapping();
            final held = Completer<void>();
            device.handle = (request) {
              if (request.opcode == entry.key) {
                held.complete();
                device.respond(request, kind: 1);
              } else {
                device.autoRespond(request);
              }
            };
            var settled = false;
            Object? failure;
            final operation = switch (entry.key) {
              0x52 => controller.readOperatingMode(),
              0x53 => controller.setVelocityOperatingMode(8),
              0x54 => controller.inspectPdoMapping(),
              _ => controller.prepareForOperation(),
            };
            unawaited(
              operation.then<void>(
                (_) => settled = true,
                onError: (Object error) {
                  failure = error;
                  settled = true;
                },
              ),
            );
            await held.future;
            await tester.pump(Duration(seconds: entry.value - 1));
            expect(settled, isFalse);
            await tester.pump(const Duration(seconds: 1));
            expect(settled, isTrue);
            expect(failure, isA<TimeoutException>());
            expect(controller.unresolvedRequest!.opcode, entry.key);
            expect(
              opcodes().where((opcode) => opcode == entry.key),
              hasLength(1),
            );
          },
        );
      }
    });

    group('product playback preparation pipeline', () {
      test(
        'modern firmware raw START APIs retain their direct signed BLE semantics',
        () async {
          await connectWorkflow();
          await controller.startPreset(0);
          expect(opcodes(), [1, 0x22]);
          expect(device.requests.last.payload, [0, 1]);
          await connectWorkflow();
          await controller.startRpm(5);
          expect(opcodes(), [1, 0x22]);
          expect(device.requests.last.payload, ServoPayload.i32(5000000));
        },
      );

      for (final state in [0, 2]) {
        test(
          'product state $state with ACTIVE journal never implicitly initializes or recovers',
          () async {
            final next = _WorkflowTransport()..state = state;
            next.preparationExtra = _preparationData(
              journal: 1,
              phase: 17,
              generation: 40000,
              seed: 1,
            );
            await connectWorkflow(next: next);
            await expectLater(
              controller.startProductPreset(0),
              throwsA(anything),
            );
            expect(
              opcodes().where(
                (opcode) => [0x10, 0x22, 0x50, 0x57].contains(opcode),
              ),
              isEmpty,
            );
            expect(initialization.calls, isEmpty);
          },
        );
      }

      test(
        'reconnected formal READY proof reuses preparation without mode, mapping or PREPARE commands',
        () async {
          await connectWorkflow();
          await controller.disconnect();
          device = _WorkflowTransport()
            ..state = 4
            ..evidence = 7;
          transport = device;
          await controller.connectTransport(device);
          expect(device.requests, isEmpty);
          await controller.startProductPreset(0);
          expect(
            opcodes().where(
              (opcode) => [0x10, 0x52, 0x53, 0x54, 0x55].contains(opcode),
            ),
            isEmpty,
          );
          expect(
            device.requests
                .where((request) => request.opcode == 0x22)
                .single
                .payload,
            [0, 0xff],
          );
          expect(controller.lastResult!.opcode, 0x22);
        },
      );

      test(
        'strict STOP READY proof permits the next product preset without consuming PREPARE again',
        () async {
          await connectWorkflow();
          await controller.startProductPreset(0);
          await controller.stop();
          expect(controller.stopConfirmed, isTrue);
          expect(controller.status!.state, 4);
          expect(controller.status!.evidence & 15, 15);
          final before = device.requests.length;
          await controller.startProductPreset(1);
          final replay = device.requests.skip(before);
          expect(
            replay.where(
              (request) =>
                  [0x10, 0x52, 0x53, 0x54, 0x55].contains(request.opcode),
            ),
            isEmpty,
          );
          expect(
            replay.where((request) => request.opcode == 0x22).single.payload,
            [1, 0xff],
          );
          expect(opcodes().where((opcode) => opcode == 0x55), hasLength(1));
        },
      );

      test(
        'cold UNINIT preset prepares before exactly one original 33⅓ preset START',
        () async {
          await connectWorkflow();
          expect(device.requests, isEmpty);
          await controller.startProductPreset(0);
          final requests = device.requests;
          expect(
            requests.where((request) => request.opcode == 0x10),
            hasLength(1),
          );
          expect(
            requests.where((request) => request.opcode == 0x53).single.payload,
            [8],
          );
          expect(
            requests.where(
              (request) =>
                  request.opcode == 0x54 && request.payload.single == 1,
            ),
            hasLength(1),
          );
          expect(
            requests.where((request) => request.opcode == 0x55),
            hasLength(1),
          );
          expect(
            requests.where((request) => request.opcode == 0x22),
            hasLength(1),
          );
          expect(requests.last.opcode, 0x22);
          expect(requests.last.payload, [0, 0xff]);
          expect(opcodes().indexOf(0x10), lessThan(opcodes().indexOf(0x52)));
          expect(
            opcodes().lastIndexOf(0x54),
            lessThan(opcodes().indexOf(0x55)),
          );
          expect(opcodes().indexOf(0x55), lessThan(opcodes().indexOf(0x22)));
          expect(
            opcodes().where((opcode) => [0x41, 0x50, 0x57].contains(opcode)),
            isEmpty,
          );
          expect(controller.lastResult!.opcode, 0x22);
        },
      );

      for (final rpm in [5.0, -5.0]) {
        test(
          'IDLE custom product $rpm RPM prepares then applies the fixed sign exactly once',
          () async {
            await connectWorkflow(
              next: _WorkflowTransport()
                ..state = 2
                ..evidence = 7,
            );
            expect(device.requests, isEmpty);
            await controller.startProductRpm(rpm);
            expect(opcodes().where((opcode) => opcode == 0x10), isEmpty);
            expect(opcodes().where((opcode) => opcode == 0x55), hasLength(1));
            final start = device.requests
                .where((request) => request.opcode == 0x22)
                .single;
            expect(start.payload, ServoPayload.i32((-rpm * 1000000).round()));
            expect(
              opcodes().where((opcode) => [0x21, 0x50, 0x57].contains(opcode)),
              isEmpty,
            );
            expect(controller.lastResult!.opcode, 0x22);
          },
        );
      }

      for (final failedOpcode in [0x10, 0x52, 0x53, 0x54, 0x55]) {
        test(
          'preparation error at ${failedOpcode.toRadixString(16)} blocks product START without a retry',
          () async {
            await connectWorkflow();
            device.handle = (request) {
              if (request.opcode == failedOpcode) {
                device.respond(request, kind: 3, code: 13);
              } else {
                device.autoRespond(request);
              }
            };
            await expectLater(
              controller.startProductPreset(0),
              throwsA(
                isA<ServoCommandException>().having(
                  (error) => error.response.opcode,
                  'failed opcode',
                  failedOpcode,
                ),
              ),
            );
            expect(
              opcodes().where((opcode) => opcode == failedOpcode),
              hasLength(1),
            );
            expect(
              opcodes().where((opcode) => [0x22, 0x50, 0x57].contains(opcode)),
              isEmpty,
            );
            await controller.refreshStatus();
            expect(
              opcodes().where((opcode) => opcode == failedOpcode),
              hasLength(1),
            );
            expect(opcodes().where((opcode) => opcode == 0x22), isEmpty);
          },
        );
      }

      test(
        'product playback in FAULT requires a separate recovery decision and sends no recovery or START',
        () async {
          final next = _WorkflowTransport()
            ..state = 10
            ..evidence = 0
            ..preparationExtra = _preparationData(
              journal: 1,
              phase: 17,
              generation: 39411,
              quarantine: 1,
              slotCount: 0,
              slotBitmap: 0,
              rawFrame: 0,
              effectiveFault: 0,
            );
          await connectWorkflow(next: next);
          await expectLater(
            controller.startProductPreset(0),
            throwsA(anything),
          );
          expect(device.requests, isEmpty);
        },
      );

      test(
        'an actual START failure stays a START result and never replays preparation or speed',
        () async {
          await connectWorkflow();
          device.handle = (request) {
            if (request.opcode == 0x22) {
              device.respond(request, kind: 3, code: 13);
            } else {
              device.autoRespond(request);
            }
          };
          await expectLater(
            controller.startProductRpm(5),
            throwsA(
              isA<ServoCommandException>().having(
                (error) => error.response.opcode,
                'opcode',
                0x22,
              ),
            ),
          );
          await controller.refreshStatus();
          await controller.refreshStatus();
          expect(opcodes().where((opcode) => opcode == 0x22), hasLength(1));
          expect(opcodes().where((opcode) => opcode == 0x55), hasLength(1));
          expect(controller.lastResult!.opcode, 0x22);
          expect(controller.lastResult!.status, 13);
        },
      );

      for (final heldOpcode in [1, 0x55]) {
        test(
          'STOP while product preparation ${heldOpcode == 1 ? "claims" : "awaits PREPARE"} cancels the unsent original START',
          () async {
            await connectWorkflow();
            final held = Completer<ServoMessage>();
            device.handle = (request) {
              if (request.opcode == heldOpcode) {
                held.complete(request);
                device.respond(request, kind: 1);
              } else {
                device.autoRespond(request);
              }
            };
            final play = controller.startProductPreset(0);
            final cancelled = expectLater(play, throwsA(anything));
            final request = await held.future;
            final stop = controller.stop();
            if (heldOpcode == 1) {
              device.autoRespond(request);
              await stop;
            } else {
              await stop;
              device.autoRespond(request);
            }
            await cancelled;
            expect(opcodes().where((opcode) => opcode == 0x22), isEmpty);
            expect(opcodes().where((opcode) => opcode == 0x23), hasLength(1));
            expect(controller.lastResult!.opcode, 0x23);
            expect(controller.stopConfirmed, isTrue);
            if (heldOpcode == 1) {
              expect(
                opcodes().where(
                  (opcode) => [0x10, 0x52, 0x55].contains(opcode),
                ),
                isEmpty,
              );
            }
          },
        );
      }
    });

    for (final failure in [
      'flag',
      'closure',
      'READY',
      'evidence',
      'diagnostic',
      'SOEM',
      'owner',
      'seed',
      'slots',
      'bitmap',
      'quarantine',
      'raw fault',
      'effective fault',
    ]) {
      test(
        'PREPARE $failure mismatch cannot establish READY preparation',
        () async {
          await beforePrepare();
          var prepared = false;
          device.handle = (request) {
            if (request.opcode == 0x55 &&
                ['flag', 'closure'].contains(failure)) {
              device.state = 4;
              device.evidence = 7;
              device.respond(
                request,
                extra: _workflowData(
                  dataKind: 4,
                  flags: failure == 'flag' ? 0x0a : 0x28,
                ),
              );
            } else {
              device.autoRespond(request);
            }
            if (request.opcode == 0x55) {
              prepared = true;
              if (failure == 'READY') device.state = 2;
              if (failure == 'evidence') device.evidence = 3;
            }
          };
          device.beforeStatusRead = () {
            if (!prepared) return;
            device.preparationExtra = _preparationData(
              journal: 2,
              phase: 13,
              seed: failure == 'seed' ? 0 : 1,
              diagnosticValid: failure == 'diagnostic' ? 0 : 1,
              soemPresent: failure != 'SOEM',
              soemOwner: failure == 'owner' ? 1 : 0,
              slotCount: failure == 'slots' ? 1 : 0,
              slotBitmap: failure == 'bitmap' ? 1 : 0,
              quarantine: failure == 'quarantine' ? 1 : 0,
              rawFrame: failure == 'raw fault' ? 1 : 0,
              effectiveFault: failure == 'effective fault' ? 1 : 0,
            );
          };
          await expectLater(
            controller.prepareForOperation(),
            throwsA(anything),
          );
          expect(controller.preparedContextProtected, isTrue);
          await expectLater(
            controller.prepareForOperation(),
            throwsA(anything),
          );
          await expectLater(controller.startProductRpm(5), throwsA(anything));
          expect(opcodes().where((opcode) => opcode == 0x55), hasLength(1));
          expect(
            opcodes().where((opcode) => [0x22, 0x50, 0x57].contains(opcode)),
            isEmpty,
          );
        },
      );
    }
  });

  group('STOP NOT_READY initialization recovery', () {
    setUp(() async {
      controller.dispose();
      transport = _FakeTransport();
      controller = AcServoController(
        automaticFaultRecovery: false,
        automaticStopInitialization: true,
      );
      await controller.connectTransport(transport);
    });

    Matcher stopNotReady() => isA<ServoCommandException>()
        .having((error) => error.response.opcode, 'opcode', 0x23)
        .having((error) => error.code, 'code', 11);

    void rejectStop({
      int nextState = 0,
      int nextEvidence = 0,
      void Function()? afterStop,
      void Function(ServoMessage request)? initialize,
    }) {
      transport.handle = (request) {
        if (request.opcode == 0x23) {
          transport.state = nextState;
          transport.evidence = nextEvidence;
          transport.respond(request, kind: 3, code: 11);
          afterStop?.call();
        } else if (request.opcode == 0x10 && initialize != null) {
          initialize(request);
        } else {
          transport.autoRespond(request);
        }
      };
    }

    void expectNoMotionRecovery() {
      expect(
        transport.requests.map((request) => request.opcode),
        isNot(anyElement(isIn([0x11, 0x20, 0x21, 0x22, 0x24, 0x25, 0x50]))),
      );
    }

    for (final initialState in [0, 2]) {
      test(
        'NOT_READY in state $initialState initializes once and proves safe IDLE without replay',
        () async {
          rejectStop(nextState: initialState);
          await controller.stop();
          expect(transport.requests.map((request) => request.opcode), [
            1,
            0x23,
            0x10,
          ]);
          expect(controller.lastResult!.opcode, 0x10);
          expect(controller.lastResult!.kind, 2);
          expect(controller.stopConfirmed, isFalse);
          expect(controller.stopInitializationRecovered, isTrue);
          expect(controller.stopRecoveryStopError, stopNotReady());
          expect(controller.stopRecoveryNote, isNotEmpty);
          expect(controller.status!.state, 2);
          expect(controller.status!.evidence & 7, 7);
          expect(controller.error, isNull);
          expectNoMotionRecovery();
          final initIndex = transport.operations.lastIndexOf('readStatus');
          expect(initIndex, greaterThanOrEqualTo(3));
        },
      );
    }

    test(
      'control-only capability supports recovery and explicit initialization',
      () async {
        controller.dispose();
        transport = _FakeTransport()..features = 1;
        controller = AcServoController(
          automaticFaultRecovery: false,
          automaticStopInitialization: true,
        );
        await controller.connectTransport(transport);
        rejectStop(nextState: 2);
        await controller.stop();
        expect(controller.info!.supportsParameters, isFalse);
        expect(controller.stopInitializationRecovered, isTrue);
        expect(transport.requests.map((request) => request.opcode), [
          1,
          0x23,
          0x10,
        ]);
        transport.handle = transport.autoRespond;
        await controller.initialize();
        expect(
          transport.requests.where((request) => request.opcode == 0x10),
          hasLength(2),
        );
        expectNoMotionRecovery();
      },
    );

    for (final state in [4, 5, 6, 7, 8, 9, 10]) {
      test('state $state cannot be changed by automatic INITIALIZE', () async {
        rejectStop(nextState: state, nextEvidence: 7);
        await expectLater(controller.stop(), throwsA(stopNotReady()));
        expect(transport.requests.map((request) => request.opcode), [1, 0x23]);
        expect(controller.stopInitializationRecovered, isFalse);
        expect(controller.stopConfirmed, isFalse);
        expect(controller.stopRecoveryNote, isNotEmpty);
        expect(controller.error, contains('NOT_READY'));
      });
    }

    final blocked = <String, void Function()>{
      'USB ownership': () => transport.owner = 2,
      'changed STATUS token': () =>
          transport.statusToken = _authority + BigInt.one,
      'changed command token': () => controller.token = _authority + BigInt.one,
      'changed boot': () => transport.statusBoot = _boot + BigInt.one,
      'drive error': () => transport.driveError = 0x3210,
      'drive fault statusword': () => transport.statusword = 8,
    };
    for (final scenario in blocked.entries) {
      test(
        '${scenario.key} prevents automatic INITIALIZE after fresh STATUS',
        () async {
          rejectStop(afterStop: scenario.value);
          await expectLater(controller.stop(), throwsA(stopNotReady()));
          expect(
            transport.requests.where((request) => request.opcode == 0x10),
            isEmpty,
          );
          expect(controller.stopInitializationRecovered, isFalse);
          expect(controller.stopConfirmed, isFalse);
          expect(controller.stopRecoveryNote, isNotEmpty);
        },
      );
    }

    test(
      'an unresolved motion request prevents initialization even if STATUS is UNINIT',
      () async {
        controller.unresolvedRequest = ServoUnresolvedRequest(
          requestId: 99,
          opcode: 0x22,
          boot: _boot,
          token: _authority,
        );
        rejectStop();
        await expectLater(controller.stop(), throwsA(stopNotReady()));
        expect(controller.unresolvedRequest!.opcode, 0x22);
        expect(
          transport.requests.where((request) => request.opcode == 0x10),
          isEmpty,
        );
        expect(controller.stopInitializationRecovered, isFalse);
      },
    );

    test(
      'pending START is cancelled by STOP but never followed by automatic initialization',
      () async {
        ServoMessage? start;
        transport.handle = (request) {
          if (request.opcode == 0x22) {
            start = request;
            transport.respond(request, kind: 1, responseState: 3);
          } else if (request.opcode == 0x23) {
            transport.state = 0;
            transport.evidence = 0;
            transport.respond(request, kind: 3, code: 11);
          } else {
            transport.autoRespond(request);
          }
        };
        final starting = controller.startRpm(5);
        final cancelled = expectLater(
          starting,
          throwsA(isA<ServoCommandException>()),
        );
        await Future<void>.delayed(Duration.zero);
        await expectLater(controller.stop(), throwsA(stopNotReady()));
        expect(transport.requests.map((request) => request.opcode), [
          1,
          0x22,
          0x23,
        ]);
        expect(controller.stopInitializationRecovered, isFalse);
        transport.respond(start!, kind: 3, code: 22);
        await cancelled;
      },
    );

    for (final failure in [
      'error',
      'extra payload',
      'wrong state',
      'missing completion evidence',
      'missing STATUS evidence',
      'STATUS state mismatch',
      'STATUS read failure',
    ]) {
      test(
        'INITIALIZE $failure preserves original STOP error and never claims recovery',
        () async {
          rejectStop(
            initialize: (request) {
              if (failure == 'error') {
                transport.respond(request, kind: 3, code: 13);
              } else {
                transport.state = 2;
                transport.evidence = 7;
                transport.respond(
                  request,
                  responseState: failure == 'wrong state' ? 4 : 2,
                  responseEvidence: failure == 'missing completion evidence'
                      ? 3
                      : 7,
                  extra: failure == 'extra payload' ? [0] : const [],
                );
                if (failure == 'missing STATUS evidence') {
                  transport.evidence = 3;
                }
                if (failure == 'STATUS state mismatch') transport.state = 4;
                if (failure == 'STATUS read failure') {
                  transport.statusReadFailure = StateError(
                    'post-init STATUS failed',
                  );
                }
              }
            },
          );
          await expectLater(controller.stop(), throwsA(stopNotReady()));
          expect(transport.requests.map((request) => request.opcode), [
            1,
            0x23,
            0x10,
          ]);
          expect(controller.lastResult!.opcode, 0x10);
          expect(controller.stopRecoveryStopError, stopNotReady());
          expect(controller.stopInitializationRecovered, isFalse);
          expect(controller.stopConfirmed, isFalse);
          expect(controller.error, contains('NOT_READY'));
          expect(controller.stopRecoveryNote, isNotEmpty);
          expectNoMotionRecovery();
        },
      );
    }

    test('fresh STATUS failure before INITIALIZE does not send it', () async {
      rejectStop(
        afterStop: () =>
            transport.statusReadFailure = StateError('pre-init STATUS failed'),
      );
      await expectLater(controller.stop(), throwsA(stopNotReady()));
      expect(transport.requests.map((request) => request.opcode), [1, 0x23]);
      expect(controller.stopInitializationRecovered, isFalse);
      expect(controller.stopRecoveryNote, isNotEmpty);
    });

    test(
      'INITIALIZE timeout remains unresolved and blocks another automatic initialization',
      () async {
        controller.dispose();
        controller = AcServoController(
          automaticFaultRecovery: false,
          automaticStopInitialization: true,
          timeoutFor: (opcode) =>
              Duration(milliseconds: opcode == 0x10 ? 20 : 500),
        );
        transport = _FakeTransport();
        await controller.connectTransport(transport);
        rejectStop(
          initialize: (request) {
            transport.respond(request, kind: 1, responseState: 1);
          },
        );
        await expectLater(controller.stop(), throwsA(stopNotReady()));
        expect(controller.unresolvedRequest!.opcode, 0x10);
        expect(controller.stopInitializationRecovered, isFalse);
        expect(controller.stopConfirmed, isFalse);
        expect(controller.error, contains('NOT_READY'));
        await expectLater(controller.stop(), throwsA(stopNotReady()));
        expect(
          transport.requests.where((request) => request.opcode == 0x10),
          hasLength(1),
        );
        expect(
          transport.requests.where((request) => request.opcode == 0x23),
          hasLength(2),
        );
        expect(controller.unresolvedRequest!.opcode, 0x10);
      },
    );

    test(
      'a later explicit STOP may retry a known failed INITIALIZE, once per request',
      () async {
        var initCount = 0;
        rejectStop(
          initialize: (request) {
            ++initCount;
            if (initCount == 1) {
              transport.respond(request, kind: 3, code: 13);
            } else {
              transport.autoRespond(request);
            }
          },
        );
        await expectLater(controller.stop(), throwsA(stopNotReady()));
        expect(initCount, 1);
        await controller.stop();
        expect(initCount, 2);
        expect(controller.stopInitializationRecovered, isTrue);
        expect(
          transport.requests.where((request) => request.opcode == 0x23),
          hasLength(2),
        );
        expectNoMotionRecovery();
      },
    );

    test(
      'duplicate STOP cannot start another initialization while one is pending',
      () async {
        ServoMessage? init;
        rejectStop(
          initialize: (request) {
            init = request;
            transport.respond(request, kind: 1, responseState: 1);
          },
        );
        final stopping = controller.stop();
        await Future<void>.delayed(Duration.zero);
        expect(init, isNotNull);
        await expectLater(controller.stop(), throwsStateError);
        expect(transport.requests.map((request) => request.opcode), [
          1,
          0x23,
          0x10,
        ]);
        transport.state = 2;
        transport.evidence = 7;
        transport.respond(init!);
        await stopping;
        expect(controller.stopInitializationRecovered, isTrue);
      },
    );

    test(
      'disconnect during recovery cannot mark a new connection as recovered',
      () async {
        ServoMessage? init;
        rejectStop(
          initialize: (request) {
            init = request;
            transport.respond(request, kind: 1, responseState: 1);
          },
        );
        final stopping = controller.stop();
        final rejected = expectLater(stopping, throwsA(stopNotReady()));
        await Future<void>.delayed(Duration.zero);
        expect(init, isNotNull);
        await controller.disconnect();
        await rejected;
        expect(controller.stopInitializationRecovered, isFalse);
        final next = _FakeTransport();
        await controller.connectTransport(next);
        expect(controller.stopInitializationRecovered, isFalse);
        expect(next.requests, isEmpty);
      },
    );

    test(
      'successful recovery leaves telemetry summary and playback as explicit subsequent actions',
      () async {
        controller.telemetrySession = BigInt.from(9);
        controller.telemetryArmed = true;
        rejectStop();
        await controller.stop();
        expect(controller.stopInitializationRecovered, isTrue);
        expect(controller.telemetrySummaryPending, isFalse);
        expect(transport.requests.map((request) => request.opcode), [
          1,
          0x23,
          0x10,
        ]);
        transport.handle = transport.autoRespond;
        await controller.startProductPreset(0);
        expect(controller.stopInitializationRecovered, isFalse);
        expect(transport.requests.last.opcode, 0x22);
        expect(
          transport.requests.where((request) => request.opcode == 0x61),
          isEmpty,
        );
      },
    );

    test(
      'pending telemetry summary survives initialization without a manufactured query',
      () async {
        controller.telemetrySession = BigInt.from(9);
        controller.telemetrySummaryPending = true;
        rejectStop();
        await controller.stop();
        expect(controller.stopInitializationRecovered, isTrue);
        expect(controller.telemetrySummaryPending, isTrue);
        expect(controller.telemetrySession, BigInt.from(9));
        expect(controller.stopRecoveryNote, contains('계측 요약 확인 필요'));
        expect(transport.requests.map((request) => request.opcode), [
          1,
          0x23,
          0x10,
        ]);
        expect(controller.stopConfirmed, isFalse);
      },
    );

    test(
      'normal STOP success retains its own completed result and never initializes',
      () async {
        await controller.stop();
        expect(controller.stopConfirmed, isTrue);
        expect(controller.stopInitializationRecovered, isFalse);
        expect(controller.stopRecoveryStopError, isNull);
        expect(controller.lastResult!.opcode, 0x23);
        expect(transport.requests.map((request) => request.opcode), [1, 0x23]);
      },
    );

    test('other final STOP errors cannot trigger initialization', () async {
      transport.handle = (request) {
        if (request.opcode == 0x23) {
          transport.respond(request, kind: 3, code: 13);
        } else {
          transport.autoRespond(request);
        }
      };
      await expectLater(
        controller.stop(),
        throwsA(
          isA<ServoCommandException>().having(
            (error) => error.code,
            'code',
            13,
          ),
        ),
      );
      expect(transport.requests.map((request) => request.opcode), [1, 0x23]);
      expect(controller.stopInitializationRecovered, isFalse);
    });
  });

  group('fixed product direction', () {
    test('the app default is negative before and after connection', () {
      final idleController = AcServoController(automaticFaultRecovery: false);
      expect(idleController.cwMotorSign, kAcServoCwMotorSign);
      expect(idleController.cwMotorSign, -1);
      idleController.dispose();
      expect(controller.cwMotorSign, -1);
      expect(transport.requests, isEmpty);
    });

    for (final preset in [0, 1]) {
      test(
        'normal playback preset $preset sends negative BLE direction once',
        () async {
          await controller.startProductPreset(preset);
          expect(transport.requests.map((r) => r.opcode), [1, 0x22]);
          expect(transport.requests.last.payload, [preset, 0xff]);
          expect(controller.cwMotorSign, -1);
        },
      );
    }

    for (final rpm in [5.0, -5.0]) {
      test('product $rpm RPM applies the app negative default once', () async {
        await controller.startProductRpm(rpm);
        expect(transport.requests.map((r) => r.opcode), [1, 0x22]);
        expect(
          ByteData.sublistView(
            transport.requests.last.payload,
          ).getInt32(0, Endian.little),
          (-rpm * 1000000).round(),
        );
      });
    }

    test('running speed changes and zero use the same fixed mapping', () async {
      await controller.startProductPreset(1);
      expect(transport.requests.last.payload, [1, 0xff]);
      for (final rpm in [5.0, -5.0, 0.0]) {
        await controller.setProductSpeed(rpm);
        expect(transport.requests.last.opcode, 0x21);
        expect(
          ByteData.sublistView(
            transport.requests.last.payload,
          ).getInt32(0, Endian.little),
          (-rpm * 1000000).round(),
        );
      }
    });

    test(
      'default remains fixed while a product command waits for CLAIM',
      () async {
        ServoMessage? claim;
        transport.handle = (request) {
          if (request.opcode == 1) {
            claim = request;
            transport.respond(request, kind: 1);
          } else {
            transport.autoRespond(request);
          }
        };
        final start = controller.startProductRpm(5);
        await Future<void>.delayed(Duration.zero);
        expect(controller.busy, isTrue);
        expect(controller.cwMotorSign, -1);
        transport.respond(claim!);
        await start;
        expect(
          ByteData.sublistView(
            transport.requests.last.payload,
          ).getInt32(0, Endian.little),
          -5000000,
        );
      },
    );

    test(
      'reconnect retains the app default without replaying motion',
      () async {
        await controller.disconnect();
        expect(controller.cwMotorSign, -1);
        final next = _FakeTransport()..state = 7;
        await controller.connectTransport(next);
        expect(controller.cwMotorSign, -1);
        expect(next.requests, isEmpty);
        await controller.setProductSpeed(45);
        expect(next.requests.map((r) => r.opcode), [1, 0x21]);
        expect(
          ByteData.sublistView(
            next.requests.last.payload,
          ).getInt32(0, Endian.little),
          -45000000,
        );
      },
    );

    test('raw BLE APIs retain their signed semantics', () async {
      await controller.startPreset(1, direction: 1);
      expect(transport.requests.last.payload, [1, 1]);
      await controller.setSpeed(5);
      expect(
        ByteData.sublistView(
          transport.requests.last.payload,
        ).getInt32(0, Endian.little),
        5000000,
      );
      expect(controller.cwMotorSign, -1);
    });

    test('default does not mutate received motor feedback', () async {
      final raw = Uint8List.fromList(transport.statusBytes());
      ByteData.sublistView(raw)
        ..setInt32(56, -6990507, Endian.little)
        ..setInt32(60, -6990507, Endian.little)
        ..setInt64(68, -8388608, Endian.little);
      transport.statusOverride = raw;
      await controller.refreshStatus();
      expect(controller.status!.targetRaw, -6990507);
      expect(controller.status!.velocityRaw, -6990507);
      expect(controller.status!.unwrappedCounts, -8388608);
      expect(controller.status!.outputEstimatedRpm, lessThan(0));
      expect(controller.cwMotorSign, -1);
      expect(transport.requests, isEmpty);
    });

    test('STOP and status work without any direction confirmation', () async {
      await controller.refreshStatus();
      expect(controller.status, isNotNull);
      expect(transport.requests, isEmpty);
      await controller.stop();
      expect(transport.requests.map((r) => r.opcode), [1, 0x23]);
      expect(controller.stopConfirmed, isTrue);
    });

    test('invalid product preset direction sends no commands', () async {
      await expectLater(
        controller.startProductPreset(0, direction: 0),
        throwsArgumentError,
      );
      expect(transport.requests, isEmpty);
    });
  });

  Future<_TelemetryTransport> connectTelemetry({
    int features = 0x7f,
    int mtu = 185,
    bool available = true,
    int state = 2,
    bool failSubscribe = false,
    Duration Function(int)? timeoutFor,
  }) async {
    controller.dispose();
    final next = _TelemetryTransport()
      ..features = features
      ..mtu = mtu
      ..available = available
      ..state = state
      ..failSubscribe = failSubscribe;
    addTearDown(() => next.samples.close());
    transport = next;
    controller = AcServoController(
      automaticFaultRecovery: false,
      timeoutFor: timeoutFor,
    );
    await controller.connectTransport(next);
    return next;
  }

  Future<void> waitForSummary() async {
    for (var i = 0; i < 100 && controller.busy; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(controller.busy, isFalse);
  }

  group('legacy high-rate telemetry session', () {
    test(
      'connect subscribes the separate 1005 channel without CLAIM, ARM or START',
      () async {
        final next = await connectTelemetry();
        expect(next.notifyEnabled, isTrue);
        expect(controller.highRateAvailable, isTrue);
        expect(controller.telemetryArmed, isFalse);
        expect(next.requests, isEmpty);
        expect(
          next.operations,
          containsAllInOrder([
            'prepareStatusReads',
            'readStatus',
            'telemetry:true',
          ]),
        );
      },
    );

    for (final condition in [
      (0x77, 185, true),
      (0x7f, 184, true),
      (0x7f, 185, false),
    ]) {
      test(
        'capability/MTU/characteristic guard $condition keeps STATUS fallback',
        () async {
          final next = await connectTelemetry(
            features: condition.$1,
            mtu: condition.$2,
            available: condition.$3,
          );
          expect(controller.connected, isTrue);
          expect(controller.highRateAvailable, isFalse);
          expect(next.notifyEnabled, isFalse);
          await controller.startRpm(5);
          expect(next.requests.map((r) => r.opcode), [1, 0x22]);
        },
      );
    }

    test(
      'optional telemetry subscribe failure does not break the control connection',
      () async {
        await connectTelemetry(failSubscribe: true);
        expect(controller.connected, isTrue);
        expect(controller.highRateAvailable, isFalse);
        expect(controller.telemetryNote, contains('구독 실패'));
        expect(controller.error, isNull);
      },
    );

    test(
      'an explicit user START arms legacy telemetry before START and never sends proposed commands',
      () async {
        final next = await connectTelemetry(features: 0x7ff);
        await controller.startPreset(0);
        expect(next.requests.map((r) => r.opcode), [1, 0x60, 0x22]);
        expect(next.requests[1].payload, [1]);
        expect(controller.telemetryArmed, isTrue);
        expect(controller.telemetrySession, BigInt.from(9));
      },
    );

    test(
      'ARM rejection prevents rotation rather than silently starting without high-rate data',
      () async {
        final next = await connectTelemetry();
        next.handle = (request) {
          if (request.opcode == 0x60) {
            next.respond(request, kind: 3, code: 20);
          } else {
            next.autoRespond(request);
          }
        };
        await expectLater(
          controller.startRpm(5),
          throwsA(isA<ServoCommandException>()),
        );
        expect(next.requests.map((r) => r.opcode), [1, 0x60]);
        expect(controller.telemetryArmed, isFalse);
      },
    );

    for (final rejected in [false, true]) {
      test(
        'STOP while ARM is pending cancels the unsent START (ARM rejected=$rejected)',
        () async {
          final next = await connectTelemetry();
          ServoMessage? arm;
          next.handle = (request) {
            if (request.opcode == 0x60) {
              arm = request;
              next.respond(request, kind: 1);
            } else {
              next.autoRespond(request);
            }
          };
          final start = controller.startRpm(5);
          final cancelled = expectLater(
            start,
            throwsA(isA<ServoStartCancelled>()),
          );
          await Future<void>.delayed(Duration.zero);
          await controller.stop();
          final stoppedPhase = controller.phase;
          next.respond(
            arm!,
            responseState: 4,
            kind: rejected ? 3 : 2,
            code: rejected ? 20 : 0,
          );
          await cancelled;
          expect(next.requests.map((r) => r.opcode), [1, 0x60, 0x23]);
          expect(controller.stopConfirmed, isTrue);
          expect(controller.phase, stoppedPhase);
          expect(controller.lastResult?.opcode, 0x23);
          expect(controller.telemetryArmed, !rejected);
          expect(controller.error, isNull);
        },
      );
    }

    test(
      'ARM timeout after confirmed STOP preserves STOP and leaves control usable',
      () async {
        final next = await connectTelemetry(
          timeoutFor: (opcode) =>
              Duration(milliseconds: opcode == 0x60 ? 40 : 1000),
        );
        final armWritten = Completer<void>();
        next.handle = (request) {
          if (request.opcode == 0x60) {
            next.respond(request, kind: 1);
            armWritten.complete();
          } else {
            next.autoRespond(request);
          }
        };
        final cancelled = expectLater(
          controller.startRpm(5),
          throwsA(isA<ServoStartCancelled>()),
        );
        await armWritten.future;
        await controller.stop();
        final stoppedPhase = controller.phase;
        await cancelled;
        expect(controller.stopConfirmed, isTrue);
        expect(controller.phase, stoppedPhase);
        expect(controller.unresolvedRequest, isNull);
        expect(controller.error, isNull);
        expect(controller.telemetryNote, contains('계측 준비 응답'));
        expect(next.requests.map((r) => r.opcode), [1, 0x60, 0x23]);
        await controller.setRatio(10, 1);
      },
    );

    test('confirmed STOP clears an earlier ARM-only unknown result', () async {
      final next = await connectTelemetry(
        timeoutFor: (opcode) =>
            Duration(milliseconds: opcode == 0x60 ? 20 : 1000),
      );
      next.handle = (request) {
        if (request.opcode != 0x60) next.autoRespond(request);
      };
      await expectLater(
        controller.startRpm(5),
        throwsA(isA<TimeoutException>()),
      );
      expect(controller.unresolvedRequest?.opcode, 0x60);
      await controller.stop();
      expect(controller.stopConfirmed, isTrue);
      expect(controller.unresolvedRequest, isNull);
      expect(controller.error, isNull);
      await controller.setRatio(10, 1);
    });

    test(
      'STOP preempts an ARM ATT failure without leaving an unknown motor command',
      () async {
        final next = await connectTelemetry();
        next.failArmWrite = PlatformException(code: 'gatt_write_failed');
        Future<void>? stopping;
        next.handle = (request) {
          if (request.opcode == 0x60) {
            next.respond(request, kind: 1);
            stopping = controller.stop();
          } else {
            next.autoRespond(request);
          }
        };
        await expectLater(
          controller.startRpm(5),
          throwsA(isA<ServoStartCancelled>()),
        );
        await stopping!;
        expect(controller.stopConfirmed, isTrue);
        expect(controller.unresolvedRequest, isNull);
        expect(controller.error, isNull);
        expect(controller.telemetryNote, contains('gatt_write_failed'));
        expect(next.requests.map((r) => r.opcode), [1, 0x60, 0x23]);
      },
    );

    test(
      'already-open OP and reconnected RUNNING do not ARM or replay START',
      () async {
        final next = await connectTelemetry(state: 5);
        await controller.startRpm(5);
        expect(next.requests.map((r) => r.opcode), [1, 0x22]);
        await controller.disconnect();
        final running = _TelemetryTransport()..state = 7;
        addTearDown(() => running.samples.close());
        await controller.connectTransport(running);
        expect(running.requests, isEmpty);
        expect(controller.telemetryNote, contains('다음 운전'));
      },
    );

    test(
      'samples preserve invalid WKC and ordering diagnostics without refreshing stale readouts',
      () async {
        final next = await connectTelemetry();
        await controller.startRpm(5);
        final samples = <ServoTelemetrySample>[];
        final subscription = controller.telemetrySamples.listen(samples.add);
        addTearDown(subscription.cancel);
        var notifications = 0;
        controller.addListener(() => notifications++);
        next.samples.add(_telemetryPacket());
        next.samples.add(_telemetryPacket(cycle: 2, beginUs: 1020000, wkc: -1));
        expect(controller.telemetryFresh, isFalse);
        final invalidAt = controller.telemetryReceivedAt;
        next.samples.add(_telemetryPacket(cycle: 2, beginUs: 1020000));
        expect(controller.telemetryReceivedAt, invalidAt);
        expect(controller.lastTelemetry?.feedbackValid, isFalse);
        next.samples.add(
          _telemetryPacket(boot: BigInt.one, cycle: 3, beginUs: 1040000),
        );
        next.samples.add(
          _telemetryPacket(session: 10, cycle: 4, beginUs: 1060000),
        );
        next.samples.add(
          _telemetryPacket(cycle: 5, beginUs: 1080000, driveError: 42),
        );
        expect(samples.map((s) => s.cycle), [1, 2, 2, 5]);
        expect(samples[1].feedbackValid, isFalse);
        expect(samples.last.feedbackValid, isTrue);
        expect(samples.last.normalOperation, isFalse);
        expect(controller.telemetryFresh, isTrue);
        final staleAt = DateTime.now().subtract(const Duration(seconds: 1));
        controller.telemetryReceivedAt = staleAt;
        next.samples.add(_telemetryPacket(cycle: 5, beginUs: 1080000));
        next.samples.add(_telemetryPacket(cycle: 4, beginUs: 1060000));
        expect(samples.map((s) => s.cycle), [1, 2, 2, 5, 5, 4]);
        expect(controller.telemetryReceivedAt, staleAt);
        expect(controller.lastTelemetry?.cycle, 5);
        expect(controller.telemetryFresh, isFalse);
        expect(notifications, 0);
      },
    );

    test(
      'increasing cycles with regressing effective sample time do not refresh the readout',
      () async {
        final next = await connectTelemetry();
        await controller.startRpm(5);
        final samples = <ServoTelemetrySample>[];
        final subscription = controller.telemetrySamples.listen(samples.add);
        addTearDown(subscription.cancel);
        next.samples.add(_telemetryPacket(rxUs: 1030000));
        final staleAt = DateTime.now().subtract(const Duration(seconds: 1));
        controller.telemetryReceivedAt = staleAt;
        // begin_us increases, but the effective measurement time moves backward.
        next.samples.add(
          _telemetryPacket(cycle: 2, beginUs: 1020000, rxUs: 1025000),
        );
        expect(samples.map((s) => s.cycle), [1, 2]);
        expect(controller.lastTelemetry?.cycle, 1);
        expect(controller.telemetryReceivedAt, staleAt);
        expect(controller.telemetryFresh, isFalse);
        next.samples.add(_telemetryPacket(cycle: 3, beginUs: 1040000));
        expect(controller.lastTelemetry?.cycle, 3);
        expect(controller.telemetryFresh, isTrue);
        // An invalid reply still uses its increasing begin_us as a visible gap.
        next.samples.add(
          _telemetryPacket(cycle: 4, beginUs: 1060000, rxUs: 1050000),
        );
        expect(samples.map((s) => s.cycle), [1, 2, 3, 4]);
        expect(controller.lastTelemetry?.cycle, 4);
        expect(controller.telemetryFresh, isFalse);
      },
    );

    test(
      'START confirms buffered first samples before STATUS catches up',
      () async {
        final next = await connectTelemetry();
        final samples = <ServoTelemetrySample>[];
        final subscription = controller.telemetrySamples.listen(samples.add);
        addTearDown(subscription.cancel);
        next.handle = (request) {
          if (request.opcode == 0x22) {
            next.samples.add(_telemetryPacket(session: 8));
            next.samples.add(_telemetryPacket(session: 10));
            expect(
              samples,
              isEmpty,
              reason: 'Unconfirmed sessions stay buffered',
            );
            next.respond(
              request,
              responseState: 7,
              responseSession: 10,
              extra: [...ServoPayload.i32(50000), ...ServoPayload.i32(1)],
            );
          } else {
            next.autoRespond(request);
          }
        };
        await controller.startRpm(5);
        expect(controller.status?.session, BigInt.from(9));
        expect(controller.status?.state, 2);
        expect(controller.telemetrySession, BigInt.from(10));
        expect(samples.map((s) => (s.session.toInt(), s.cycle)), [(10, 1)]);
        next.samples.add(
          _telemetryPacket(session: 10, cycle: 2, beginUs: 1020000),
        );
        next.samples.add(
          _telemetryPacket(session: 9, cycle: 3, beginUs: 1040000),
        );
        expect(samples.map((s) => s.cycle), [1, 2]);
        expect(controller.lastTelemetry?.cycle, 2);
        expect(controller.telemetryFresh, isTrue);
      },
    );

    test(
      'STOP summary retries BUSY a bounded number and keeps the STOP outcome',
      () async {
        final next = await connectTelemetry();
        await controller.startRpm(5);
        next.summaryBusyReplies = 2;
        await controller.stop();
        expect(controller.stopping, isFalse);
        await waitForSummary();
        expect(next.requests.where((r) => r.opcode == 0x61), hasLength(3));
        expect(controller.telemetrySummary?.received, 10);
        expect(controller.telemetrySummaryPending, isFalse);
        expect(controller.stopConfirmed, isTrue);
        expect(controller.error, isNull);
      },
    );

    test(
      'failed summary preserves STOP and blocks re-ARM until an explicit retry succeeds',
      () async {
        final next = await connectTelemetry();
        await controller.startRpm(5);
        next.summaryBusyReplies = 10;
        await controller.stop();
        await waitForSummary();
        expect(next.requests.where((r) => r.opcode == 0x61), hasLength(3));
        expect(controller.telemetrySummaryPending, isTrue);
        expect(controller.stopConfirmed, isTrue);
        expect(controller.error, isNull);
        await expectLater(controller.startRpm(5), throwsStateError);
        expect(next.requests.where((r) => r.opcode == 0x22), hasLength(1));
        next.summaryBusyReplies = 0;
        await controller.refreshTelemetrySummary();
        expect(controller.telemetrySummaryPending, isFalse);
        await controller.startRpm(5);
        expect(next.requests.where((r) => r.opcode == 0x60), hasLength(2));
      },
    );
  });

  group('ATT command failure diagnostics', () {
    Future<void> connectDiagnostic(_DiagnosticWriteTransport next) async {
      controller.dispose();
      transport = next;
      controller = AcServoController(pollStatus: false);
      await controller.connectTransport(next);
    }

    test(
      'cold STOP identifies its own ATT failure after successful CLAIM without initialization or replay',
      () async {
        final next = _DiagnosticWriteTransport()
          ..state = 0
          ..evidence = 0
          ..failOpcode = 0x23;
        await connectDiagnostic(next);
        await expectLater(controller.stop(), throwsA(same(next.failure)));
        final failure = controller.lastCommandWriteFailure!;
        expect(failure.opcode, 0x23);
        expect(failure.commandLabel, 'STOP (0x23)');
        expect(failure.requestId, 2);
        expect(failure.boot, _boot);
        expect(failure.token, _authority);
        expect(failure.packetIndex, 1);
        expect(failure.packetCount, 1);
        expect(failure.packetLength, 40);
        expect(failure.maxPacketLength, 232);
        expect(failure.fragmentOffset, 0);
        expect(failure.fragmentTotal, 28);
        expect(failure.cause, contains('GATT_UNLIKELY'));
        expect(failure.finalResultAlreadyReceived, isFalse);
        expect(failure.summary, contains('request 2'));
        expect(controller.unresolvedRequest!.opcode, 0x23);
        expect(next.requests.map((r) => r.opcode), [1]);
        expect(next.rawPackets.map((p) => p.length), [40, 40]);
        await controller.refreshStatus();
        expect(controller.lastCommandWriteFailure, same(failure));
        expect(next.rawPackets.map((p) => p.length), [40, 40]);
      },
    );

    test('a CLAIM write failure is not attributed to an unsent STOP', () async {
      final next = _DiagnosticWriteTransport()
        ..state = 0
        ..evidence = 0
        ..failOpcode = 1;
      await connectDiagnostic(next);
      await expectLater(controller.stop(), throwsA(same(next.failure)));
      final failure = controller.lastCommandWriteFailure!;
      expect(failure.opcode, 1);
      expect(failure.commandLabel, 'CLAIM (0x01)');
      expect(failure.requestId, 1);
      expect(failure.token, BigInt.zero);
      expect(failure.packetLength, 40);
      expect(controller.unresolvedRequest!.opcode, 1);
      expect(next.rawPackets, hasLength(1));
      expect(next.requests, isEmpty);
    });

    test(
      'same-token QUERY_RESULT resolves STOP NOT_READY without losing the original ATT diagnostic or replaying STOP',
      () async {
        final next = _DiagnosticWriteTransport()
          ..state = 0
          ..evidence = 0
          ..failOpcode = 0x23;
        await connectDiagnostic(next);
        await expectLater(controller.stop(), throwsA(same(next.failure)));
        final failure = controller.lastCommandWriteFailure!;
        final original = controller.unresolvedRequest!;
        next.handle = (request) {
          expect(request.opcode, 5);
          expect(request.token, original.token);
          expect(request.payload, ServoPayload.u32(original.requestId));
          next.respond(request, extra: [3, ...ServoPayload.u16(11), 0, 0]);
        };
        await controller.queryUnresolved();
        expect(controller.unresolvedRequest, isNull);
        expect(controller.error, contains('NOT_READY'));
        expect(controller.lastCommandWriteFailure, same(failure));
        expect(controller.token, original.token);
        expect(next.requests.map((r) => r.opcode), [1, 5]);
        expect(next.rawPackets.map((p) => p.length), [40, 40, 44]);
      },
    );

    test(
      'a failed QUERY_RESULT preserves the original STOP write failure and unresolved identity with separate query evidence',
      () async {
        final next = _DiagnosticWriteTransport()
          ..state = 0
          ..evidence = 0
          ..failOpcode = 0x23;
        await connectDiagnostic(next);
        await expectLater(controller.stop(), throwsA(same(next.failure)));
        final originalFailure = controller.lastCommandWriteFailure!;
        final originalRequest = controller.unresolvedRequest!;
        next.failOpcode = 5;
        await expectLater(
          controller.queryUnresolved(),
          throwsA(same(next.failure)),
        );
        expect(controller.lastCommandWriteFailure, same(originalFailure));
        expect(controller.unresolvedRequest, same(originalRequest));
        final queryFailure = controller.lastQueryWriteFailure!;
        expect(queryFailure.opcode, 5);
        expect(queryFailure.requestId, greaterThan(originalRequest.requestId));
        expect(queryFailure.boot, originalRequest.boot);
        expect(queryFailure.token, originalRequest.token);
        expect(queryFailure.packetLength, 44);
        expect(queryFailure.cause, contains('GATT_UNLIKELY'));
        expect(queryFailure.finalResultAlreadyReceived, isFalse);
        expect(next.requests.map((r) => r.opcode), [1]);
        expect(next.rawPackets.map((p) => p.length), [40, 40, 44]);
        await controller.disconnect();
        expect(controller.lastCommandWriteFailure, isNull);
        expect(controller.lastQueryWriteFailure, isNull);
      },
    );

    for (final capacity in [20, 232]) {
      test(
        'capacity $capacity records the exact failed fragment and never retries with a smaller packet',
        () async {
          final next =
              _DiagnosticWriteTransport(maxCommandPacketLength: capacity)
                ..state = 0
                ..evidence = 0
                ..failOpcode = 0x23
                ..failFragment = capacity == 20 ? 2 : 1;
          await connectDiagnostic(next);
          await expectLater(controller.stop(), throwsA(same(next.failure)));
          final failure = controller.lastCommandWriteFailure!;
          expect(failure.packetIndex, capacity == 20 ? 2 : 1);
          expect(failure.packetCount, capacity == 20 ? 4 : 1);
          expect(failure.packetLength, capacity == 20 ? 20 : 40);
          expect(failure.fragmentOffset, capacity == 20 ? 8 : 0);
          expect(failure.fragmentTotal, 28);
          expect(
            next.rawPackets.map((p) => p.length),
            capacity == 20 ? [20, 20, 20, 16, 20, 20] : [40, 40],
          );
          expect(next.requests.map((r) => r.opcode), [1]);
          final writes = next.rawPackets.length;
          await controller.refreshStatus();
          expect(next.rawPackets.length, writes);
        },
      );
    }

    test(
      'a late ATT failure is diagnosed without replacing an authoritative STOP completion',
      () async {
        final next = _DiagnosticWriteTransport();
        await connectDiagnostic(next);
        next.handle = (request) {
          next.autoRespond(request);
          if (request.opcode == 0x23) throw next.failure;
        };
        await controller.stop();
        final failure = controller.lastCommandWriteFailure!;
        expect(failure.opcode, 0x23);
        expect(failure.finalResultAlreadyReceived, isTrue);
        expect(controller.lastResult!.opcode, 0x23);
        expect(controller.stopConfirmed, isTrue);
        expect(controller.unresolvedRequest, isNull);
        expect(controller.error, isNull);
        expect(next.requests.map((r) => r.opcode), [1, 0x23]);
      },
    );

    test(
      'opcode0 request0 ERROR is retained only as unmatched evidence and cannot complete a pending STOP',
      () async {
        final next = _DiagnosticWriteTransport();
        await connectDiagnostic(next);
        ServoMessage? stopped;
        next.handle = (request) {
          if (request.opcode == 0x23) {
            stopped = request;
            next.respond(request, kind: 1);
            next.respond(
              request,
              opcode: 0,
              requestId: 0,
              token: BigInt.zero,
              kind: 3,
              code: 2,
            );
          } else {
            next.autoRespond(request);
          }
        };
        var completed = false;
        final stop = controller.stop().then((_) => completed = true);
        await Future<void>.delayed(Duration.zero);
        expect(stopped, isNotNull);
        expect(completed, isFalse);
        expect(controller.stopping, isTrue);
        final evidence = controller.lastUnmatchedCommandError!;
        expect(evidence.opcode, 0);
        expect(evidence.requestId, 0);
        expect(evidence.status, 2);
        expect(evidence.boot, _boot);
        expect(evidence.payloadLength, 12);
        expect(evidence.rawHex, startsWith('02030000'));
        expect(controller.lastResult!.opcode, 1);
        next.autoRespond(stopped!);
        await stop;
        expect(controller.lastUnmatchedCommandError, same(evidence));
        expect(controller.stopConfirmed, isTrue);
        expect(controller.lastResult!.opcode, 0x23);
      },
    );

    test(
      'foreign boot and malformed or non-ERROR messages cannot replace an unmatched ERROR snapshot',
      () async {
        final next = _DiagnosticWriteTransport();
        await connectDiagnostic(next);
        final dummy = ServoMessage(
          kind: 0,
          opcode: 0,
          requestId: 0,
          boot: _boot,
          token: BigInt.zero,
          payload: const [],
        );
        next.respond(dummy, kind: 3, code: 2);
        final evidence = controller.lastUnmatchedCommandError!;
        next.respond(dummy, kind: 3, code: 4, boot: BigInt.one);
        next.respond(dummy, kind: 2);
        next.respond(dummy, kind: 3, code: 0);
        for (final packet in ServoFragmenter.fragment(
          ServoMessage(
            kind: 3,
            opcode: 0,
            requestId: 0,
            boot: _boot,
            token: BigInt.zero,
            status: 2,
            payload: const [],
          ).encode(),
          messageId: 77,
        )) {
          next._results.add(packet);
        }
        expect(controller.lastUnmatchedCommandError, same(evidence));
        expect(controller.lastResult, isNull);
        expect(controller.unresolvedRequest, isNull);
        expect(next.requests, isEmpty);
      },
    );

    test(
      'connection invalidation clears diagnostics from the prior boot',
      () async {
        final next = _DiagnosticWriteTransport()..failOpcode = 1;
        await connectDiagnostic(next);
        await expectLater(controller.stop(), throwsA(same(next.failure)));
        expect(controller.lastCommandWriteFailure, isNotNull);
        await controller.disconnect();
        expect(controller.lastCommandWriteFailure, isNull);
        expect(controller.lastUnmatchedCommandError, isNull);
      },
    );
  });

  group('negotiated command packet capacity', () {
    Future<void> useTransport(_FakeTransport next) async {
      controller.dispose();
      transport = next;
      controller = AcServoController(pollStatus: false);
      await controller.connectTransport(next);
      await controller.claim();
      next.rawPackets.clear();
    }

    test(
      'MTU23 capacity20 and transports without a capacity retain contiguous legacy fragments',
      () async {
        for (final next in <_FakeTransport>[
          _PacketCapTransport(20),
          _FakeTransport(),
        ]) {
          await useTransport(next);
          final value = await controller.readParameter(0x2101);
          expect(value.value, 1150);
          expect(next.rawPackets.map((packet) => packet.length), [
            20,
            20,
            20,
            19,
          ]);
          expect(
            next.rawPackets.map(
              (packet) => ByteData.sublistView(
                Uint8List.fromList(packet),
              ).getUint16(8, Endian.little),
            ),
            [0, 8, 16, 24],
          );
          expect(
            next.requests.where((request) => request.opcode == 0x40),
            hasLength(1),
          );
          expect(next.requests.last.payload, [0x01, 0x21, 0]);
        }
      },
    );

    test(
      'MTU185 capacity182 sends the 31-byte parameter READ in one 43-byte packet',
      () async {
        final next = _PacketCapTransport(182);
        await useTransport(next);
        final value = await controller.readParameter(0x2101);
        expect(value.value, 1150);
        expect(next.rawPackets, hasLength(1));
        expect(next.rawPackets.single, hasLength(43));
        final fragment = ByteData.sublistView(
          Uint8List.fromList(next.rawPackets.single),
        );
        expect(fragment.getUint8(3), 3);
        expect(fragment.getUint16(8, Endian.little), 0);
        expect(fragment.getUint16(10, Endian.little), 31);
        expect(
          next.requests.where((request) => request.opcode == 0x40),
          hasLength(1),
        );
      },
    );

    test(
      'a negotiated packet write error is reported once without smaller fallback or resend',
      () async {
        final next = _PacketCapTransport(182);
        await useTransport(next);
        next
          ..writeAttempts = 0
          ..writeFailure = PlatformException(code: 'gatt_write_failed');
        await expectLater(
          controller.readParameter(0x2101),
          throwsA(
            isA<PlatformException>().having(
              (error) => error.code,
              'code',
              'gatt_write_failed',
            ),
          ),
        );
        expect(next.writeAttempts, 1);
        expect(next.rawPackets.map((packet) => packet.length), [43]);
        expect(
          next.requests.where((request) => request.opcode == 0x40),
          isEmpty,
        );
        await controller.refreshStatus();
        expect(next.writeAttempts, 1);
        expect(next.rawPackets.map((packet) => packet.length), [43]);
      },
    );
  });

  testWidgets(
    'pollStatus false retains initial and explicit STATUS reads without periodic polling',
    (tester) async {
      controller.dispose();
      transport = _FakeTransport();
      controller = AcServoController(pollStatus: false);
      await controller.connectTransport(transport);
      expect(controller.info!.boot, _boot);
      expect(controller.status!.state, 2);
      expect(
        transport.operations.where((operation) => operation == 'readStatus'),
        hasLength(1),
      );
      await tester.pump(const Duration(milliseconds: 1000));
      expect(
        transport.operations.where((operation) => operation == 'readStatus'),
        hasLength(1),
      );
      transport.state = 4;
      await controller.refreshStatus();
      expect(controller.status!.state, 4);
      expect(
        transport.operations.where((operation) => operation == 'readStatus'),
        hasLength(2),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        transport.operations.where((operation) => operation == 'readStatus'),
        hasLength(2),
      );
      expect(transport.requests, isEmpty);
    },
  );

  test(
    'connect reads INFO/STATUS without claiming or replaying motor commands',
    () async {
      expect(controller.connected, isTrue);
      expect(controller.info!.boot, _boot);
      expect(controller.feedbackFresh, isTrue);
      expect(transport.operations.take(2), [
        'prepareStatusReads',
        'readStatus',
      ]);
      expect(transport.requests, isEmpty);
      await controller.startRpm(5);
      await controller.disconnect();
      final next = _FakeTransport()..state = 7;
      await controller.connectTransport(next);
      expect(next.requests, isEmpty);
      expect(controller.token, BigInt.zero);
      expect(controller.status!.state, 7);
      expect(controller.parameters, isEmpty);
    },
  );

  test(
    'malformed STATUS read reports length/header and a later valid read clears only that error',
    () async {
      transport.statusOverride = ServoFragmenter.fragment(
        transport.statusBytes(),
        messageId: 12,
        maxPacketLength: 104,
      ).single;
      await expectLater(
        controller.refreshStatus(),
        throwsA(isA<ServoCommunicationException>()),
      );
      expect(controller.error, contains('수신 104 bytes / 기대 92 bytes'));
      expect(controller.error, contains('42 54'));
      transport.statusOverride = null;
      await controller.refreshStatus();
      expect(controller.error, isNull);
      controller.error = '원래 명령의 오류';
      await controller.refreshStatus();
      expect(controller.error, '원래 명령의 오류');
    },
  );

  test(
    'initial STATUS platform failure identifies the handshake step',
    () async {
      await controller.disconnect();
      final next = _FakeTransport()
        ..statusReadFailure = PlatformException(
          code: 'readCharacteristic',
          message: 'gatt busy',
        );
      await expectLater(
        controller.connectTransport(next),
        throwsA(isA<ServoCommunicationException>()),
      );
      expect(controller.connected, isFalse);
      expect(controller.error, contains('STATUS 초기 조회'));
      expect(controller.error, contains('readCharacteristic'));
      expect(controller.error, contains('gatt busy'));
      expect(next.closed, isTrue);
    },
  );

  test(
    'claim preserves unsigned 64-bit token and release accepts token zero',
    () async {
      await controller.claim();
      expect(controller.token, _authority);
      await controller.release();
      expect(controller.token, BigInt.zero);
      await controller.claim();
      expect(transport.requests.map((m) => m.requestId), [1, 2, 3]);
      expect(transport.requests[1].token, _authority);
      expect(transport.requests[2].token, BigInt.zero);
    },
  );

  test('accepted and mismatched replies cannot complete a START', () async {
    ServoMessage? start;
    transport.handle = (request) {
      if (request.opcode == 1) {
        transport.autoRespond(request);
        return;
      }
      start = request;
      transport.respond(request, kind: 1, responseState: 3);
      transport.respond(request, boot: BigInt.one, responseState: 7);
      transport.respond(request, token: BigInt.one, responseState: 7);
      transport.respond(request, opcode: 0x21, responseState: 7);
      transport.respond(request, requestId: 999, responseState: 7);
    };
    var completed = false;
    final future = controller.startRpm(5).then((_) {
      completed = true;
    });
    await Future<void>.delayed(Duration.zero);
    expect(start, isNotNull);
    expect(controller.busy, isTrue);
    expect(controller.phase, contains('접수'));
    expect(completed, isFalse);
    transport.state = 7;
    transport.respond(start!, responseState: 7);
    await future;
    expect(completed, isTrue);
  });

  test('STOP is sent while START awaits its final indication', () async {
    ServoMessage? start;
    transport.handle = (request) {
      if (request.opcode == 0x22) {
        start = request;
        transport.respond(request, kind: 1, responseState: 3);
      } else if (request.opcode == 0x23) {
        transport.respond(start!, kind: 3, code: 22, responseState: 3);
        transport.autoRespond(request);
      } else {
        transport.autoRespond(request);
      }
    };
    final startFuture = controller.startRpm(5);
    final startCheck = expectLater(
      startFuture,
      throwsA(isA<ServoCommandException>()),
    );
    await Future<void>.delayed(Duration.zero);
    await controller.stop();
    await startCheck;
    expect(transport.requests.map((m) => m.opcode), [1, 0x22, 0x23]);
    expect(controller.stopConfirmed, isTrue);
    expect(controller.status!.state, 4);
    expect(controller.error, isNull);
  });

  test(
    'timeout remains unknown, QUERY_RESULT does not retry the original START',
    () async {
      controller.dispose();
      controller = AcServoController(
        automaticFaultRecovery: false,
        timeoutFor: (_) => const Duration(milliseconds: 20),
      );
      transport = _FakeTransport();
      await controller.connectTransport(transport);
      transport.handle = (request) {
        if (request.opcode != 0x22) transport.autoRespond(request);
      };
      await expectLater(
        controller.startRpm(5),
        throwsA(isA<TimeoutException>()),
      );
      expect(controller.unresolvedRequest!.opcode, 0x22);
      expect(controller.phase, contains('미확정'));
      await controller.queryUnresolved();
      expect(controller.unresolvedRequest, isNull);
      expect(transport.requests.where((m) => m.opcode == 0x22), hasLength(1));
      expect(transport.requests.last.opcode, 5);
    },
  );

  test(
    'settings initialization never enables the servo or starts rotation',
    () async {
      transport.state = 0;
      await controller.refreshStatus();
      await controller.initialize();
      expect(transport.requests.map((m) => m.opcode), [1, 0x10]);
      expect(controller.status!.state, 2);
    },
  );

  test('unsupported inertia capability blocks all 0x2004 requests', () async {
    controller.dispose();
    transport = _FakeTransport()..features = 0x3f;
    controller = AcServoController(automaticFaultRecovery: false);
    await controller.connectTransport(transport);
    await expectLater(controller.readParameter(0x2004), throwsStateError);
    expect(transport.requests, isEmpty);
  });

  test(
    'auto/manual mode preserves load nibble and independently reads the write',
    () async {
      await controller.setAutomaticMode(false);
      expect(transport.values[0x2002], 0x10);
      final write = transport.requests.singleWhere((m) => m.opcode == 0x41);
      final p = ByteData.sublistView(write.payload);
      expect(p.getUint32(3, Endian.little), 0x11);
      expect(p.getUint32(7, Endian.little), 0x10);
      final writePosition = transport.requests.indexOf(write);
      expect(transport.requests[writePosition + 1].opcode, 0x40);
      expect(controller.backups.single.verified, isTrue);
      expect(controller.parameters[0x2002]!.value, 0x10);
    },
  );

  group('load type selection', () {
    for (final mode in [0, 1, 2]) {
      for (final type in ServoLoadType.values) {
        test(
          'setting ${type.name} preserves tuning mode $mode with verified WRITE',
          () async {
            final previousType = (type.code + 1) % 3;
            final original = (previousType << 4) | mode;
            transport.values[0x2002] = original;
            await controller.setLoadType(type);
            final expected = (type.code << 4) | mode;
            final write = transport.requests.singleWhere(
              (r) => r.opcode == 0x41,
            );
            final payload = ByteData.sublistView(write.payload);
            expect(payload.getUint16(0, Endian.little), 0x2002);
            expect(payload.getUint32(3, Endian.little), original);
            expect(payload.getUint32(7, Endian.little), expected);
            expect(transport.values[0x2002], expected);
            expect(controller.parameters[0x2002]!.value, expected);
            expect(controller.backups.single.verified, isTrue);
            final afterWrite = transport.requests.skip(
              transport.requests.indexOf(write) + 1,
            );
            expect(
              afterWrite.any(
                (r) =>
                    r.opcode == 0x40 &&
                    ByteData.sublistView(
                          r.payload,
                        ).getUint16(0, Endian.little) ==
                        0x2002,
              ),
              isTrue,
            );
            expect(
              transport.requests.where(
                (r) => const [0x10, 0x22, 0x23].contains(r.opcode),
              ),
              isEmpty,
            );
          },
        );
      }
      test('already selected load type in mode $mode skips WRITE', () async {
        transport.values[0x2002] = 0x20 | mode;
        await controller.setLoadType(ServoLoadType.softBody);
        expect(transport.requests.where((r) => r.opcode == 0x41), isEmpty);
        expect(controller.backups, isEmpty);
      });
    }

    test(
      'unsupported current mode is rejected without a load-type WRITE',
      () async {
        transport.values[0x2002] = 3;
        await expectLater(
          controller.setLoadType(ServoLoadType.highInertia),
          throwsA(anything),
        );
        expect(transport.requests.where((r) => r.opcode == 0x41), isEmpty);
      },
    );

    test(
      'a mode change after the initial READ is not overwritten by a load-type request',
      () async {
        transport.values[0x2002] = 1;
        var reads = 0;
        transport.handle = (r) {
          if (r.opcode == 0x40 &&
              ByteData.sublistView(r.payload).getUint16(0, Endian.little) ==
                  0x2002) {
            reads++;
            if (reads == 2) transport.values[0x2002] = 2;
          }
          transport.autoRespond(r);
        };
        await expectLater(
          controller.setLoadType(ServoLoadType.highInertia),
          throwsStateError,
        );
        expect(transport.values[0x2002], 2);
        expect(transport.requests.where((r) => r.opcode == 0x41), isEmpty);
      },
    );

    test(
      'STOP while the load-type READ is pending cancels the unsent WRITE',
      () async {
        ServoMessage? read;
        transport.handle = (r) {
          if (r.opcode == 0x40 && read == null) {
            read = r;
            transport.respond(r, kind: 1);
          } else {
            transport.autoRespond(r);
          }
        };
        final changing = controller.setLoadType(ServoLoadType.softBody);
        final cancelled = expectLater(changing, throwsA(anything));
        for (var i = 0; i < 20 && read == null; i++) {
          await Future<void>.delayed(Duration.zero);
        }
        expect(read, isNotNull);
        await controller.stop();
        transport.autoRespond(read!);
        await cancelled;
        expect(transport.requests.where((r) => r.opcode == 0x41), isEmpty);
        expect(controller.lastResult!.opcode, 0x23);
        expect(controller.stopConfirmed, isTrue);
        expect(controller.error, isNull);
      },
    );
  });

  test(
    'manual gain write is rejected while automatic mode is current',
    () async {
      await expectLater(
        controller.writeParameter(0x2101, 1149),
        throwsStateError,
      );
      expect(transport.requests.where((m) => m.opcode == 0x41), isEmpty);
    },
  );

  test(
    'WRITE failure preserves RAM backup without claiming verification',
    () async {
      transport.failWriteWithBackup = true;
      await expectLater(
        controller.writeParameter(0x2004, 74),
        throwsA(isA<ServoCommandException>()),
      );
      expect(controller.backups, hasLength(1));
      expect(controller.backups.single.index, 0x2004);
      expect(controller.backups.single.before, 73);
      expect(controller.backups.single.verified, isFalse);
    },
  );

  test(
    'restore kind2 does not overwrite a setting changed by another source',
    () async {
      await controller.writeParameter(0x2004, 74);
      transport.values[0x2004] = 75;
      await expectLater(
        controller.restoreBackup(controller.backups.single),
        throwsStateError,
      );
      expect(transport.requests.where((m) => m.opcode == 0x44), isEmpty);
      expect(transport.values[0x2004], 75);
    },
  );

  test(
    'restore checks RAM identity and independently verifies the old value',
    () async {
      await controller.writeParameter(0x2004, 74);
      await controller.restoreBackup(controller.backups.single);
      expect(transport.values[0x2004], 73);
      expect(controller.parameters[0x2004]!.value, 73);
      expect(
        transport.requests.map((m) => m.opcode),
        containsAllInOrder([0x41, 0x40, 0x43, 0x44, 0x40]),
      );
    },
  );

  test(
    'SET_SPEED zero leaves the session enabled and is not represented as STOP',
    () async {
      transport.state = 7;
      await controller.refreshStatus();
      await controller.setSpeed(0);
      expect(transport.requests.map((m) => m.opcode), [1, 0x21]);
      expect(controller.stopConfirmed, isFalse);
    },
  );

  test('STOP during CLAIM cancels the unsent START', () async {
    ServoMessage? claim;
    transport.handle = (request) {
      if (request.opcode == 1) {
        claim = request;
      } else {
        transport.autoRespond(request);
      }
    };
    final start = controller.startRpm(5);
    final cancelled = expectLater(start, throwsA(isA<ServoStartCancelled>()));
    await Future<void>.delayed(Duration.zero);
    final stop = controller.stop();
    transport.autoRespond(claim!);
    await stop;
    await cancelled;
    expect(transport.requests.map((m) => m.opcode), [1, 0x23]);
    expect(controller.stopConfirmed, isTrue);
  });

  test(
    'STOP waits for RELEASE and claims a new token before sending STOP',
    () async {
      await controller.claim();
      ServoMessage? releaseRequest;
      final newAuthority = _authority + BigInt.one;
      transport.handle = (request) {
        if (request.opcode == 2) {
          releaseRequest = request;
          transport.respond(request, kind: 1, token: request.token);
        } else if (request.opcode == 1) {
          transport.respond(
            request,
            token: newAuthority,
            extra: ServoPayload.u32(0),
          );
        } else {
          transport.autoRespond(request);
        }
      };
      final release = controller.release();
      await Future<void>.delayed(Duration.zero);
      final stop = controller.stop();
      await Future<void>.delayed(Duration.zero);
      expect(transport.requests.map((m) => m.opcode), [1, 2]);
      transport.respond(releaseRequest!, token: BigInt.zero);
      await release;
      await stop;
      expect(transport.requests.map((m) => m.opcode), [1, 2, 1, 0x23]);
      expect(transport.requests.last.token, newAuthority);
      expect(controller.stopConfirmed, isTrue);
    },
  );

  test(
    'late write failure from an old connection cannot remove a new request with the same ID',
    () async {
      final oldWrite = Completer<void>();
      transport.blockedWrite = oldWrite;
      final oldClaim = controller.claim();
      final disconnected = expectLater(oldClaim, throwsStateError);
      await Future<void>.delayed(Duration.zero);
      await controller.disconnect();
      await disconnected;
      final next = _FakeTransport();
      ServoMessage? newRequest;
      next.handle = (request) {
        newRequest = request;
      };
      await controller.connectTransport(next);
      final newClaim = controller.claim();
      await Future<void>.delayed(Duration.zero);
      expect(newRequest!.requestId, 1);
      oldWrite.completeError(StateError('Old ATT failure'));
      await Future<void>.delayed(Duration.zero);
      expect(controller.busy, isTrue);
      next.autoRespond(newRequest!);
      await newClaim;
      expect(controller.token, _authority);
      expect(controller.unresolvedRequest, isNull);
    },
  );

  test('stale STATUS blocks START and SET_SPEED before any write', () async {
    controller.statusReceivedAt = DateTime.now().subtract(
      const Duration(seconds: 3),
    );
    await expectLater(controller.startRpm(5), throwsStateError);
    transport.state = 7;
    await controller.refreshStatus();
    controller.statusReceivedAt = DateTime.now().subtract(
      const Duration(seconds: 3),
    );
    await expectLater(controller.setSpeed(5), throwsStateError);
    expect(transport.requests, isEmpty);
  });

  test(
    'QUERY_RESULT recovers a timed-out WRITE backup and verifies by independent READ',
    () async {
      controller.dispose();
      controller = AcServoController(
        automaticFaultRecovery: false,
        timeoutFor: (opcode) =>
            Duration(milliseconds: opcode == 0x41 ? 20 : 500),
      );
      transport = _FakeTransport();
      await controller.connectTransport(transport);
      transport.handle = (request) {
        if (request.opcode == 0x41) {
          transport.values[0x2004] = 74;
          transport.saved[BigInt.one] = (0x2004, 73, 74);
        } else if (request.opcode == 5) {
          transport.respond(
            request,
            extra: [
              2,
              0,
              0,
              16,
              0,
              ...ServoPayload.u64(BigInt.one),
              ...ServoPayload.u32(73),
              ...ServoPayload.u32(74),
            ],
          );
        } else {
          transport.autoRespond(request);
        }
      };
      await expectLater(
        controller.writeParameter(0x2004, 74),
        throwsA(isA<TimeoutException>()),
      );
      expect(controller.unresolvedRequest!.opcode, 0x41);
      await controller.queryUnresolved();
      expect(controller.unresolvedRequest, isNull);
      expect(controller.backups.single.verified, isTrue);
      expect(controller.parameters[0x2004]!.value, 74);
      expect(transport.requests.where((m) => m.opcode == 0x41), hasLength(1));
      expect(transport.requests.last.opcode, 0x40);
    },
  );
}
