import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:GMTTurnTableBLE/ac_servo_controller.dart';
import 'package:GMTTurnTableBLE/ac_servo_preparation.dart';
import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';
import 'package:GMTTurnTableBLE/ble_adapter.dart';
import 'package:GMTTurnTableBLE/ble_permissions.dart';

const stage = String.fromEnvironment(
  'VALIDATION_STAGE',
  defaultValue: 'baseline',
);
const baselineKey = 'acServoV059ValidationBaselineV1';
const executionProfile = stage == 'postpower' || stage == 'resume';
final elapsed = Stopwatch()..start();
String hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
void emit(String event, [Map<String, Object?> fields = const {}]) {
  debugPrintSynchronously(
    'ACV059 ${jsonEncode({'event': event, 'stage': stage, 'host': DateTime.now().toIso8601String(), 'elapsed_us': elapsed.elapsedMicroseconds, ...fields})}',
  );
}

/// Omits ServoTelemetryTransport deliberately: approved STATUS-only trial.
/// Entire logical commands are audited before any fragment reaches the device.
class AuditedTransport implements ServoTransport, ServoCommandPacketTransport {
  AuditedTransport(this.delegate);
  final ServoTransport delegate;
  final assembly = ServoReassembler();
  final buffered = <List<int>>[];
  final commands = <ServoMessage>[];
  BigInt? boot;
  int starts = 0, stops = 0, initializations = 0;
  int modeWrites = 0, mappingWrites = 0, preparations = 0;
  @override
  String get deviceId => delegate.deviceId;
  @override
  String get deviceName => delegate.deviceName;
  @override
  int get maxCommandPacketLength => delegate is ServoCommandPacketTransport
      ? (delegate as ServoCommandPacketTransport).maxCommandPacketLength
      : 20;
  @override
  Stream<List<int>> get results => delegate.results;
  @override
  Stream<void> get disconnections => delegate.disconnections;
  @override
  Future<void> open() => delegate.open();
  @override
  Future<void> close() => delegate.close();
  @override
  Future<void> prepareStatusReads() => delegate.prepareStatusReads();
  @override
  Future<void> subscribeResults() => delegate.subscribeResults();
  @override
  Future<List<int>> readInfo() async {
    final bytes = await delegate.readInfo();
    final info = ServoInfo.parse(bytes);
    boot = info.boot;
    emit('info', {
      'raw': hex(bytes),
      'boot': '${info.boot}',
      'features': info.features,
      'protocol': '${info.major}.${info.minor}',
      'max_command_packet_bytes': maxCommandPacketLength,
      'negotiated_mtu': delegate is BluetoothServoTransport
          ? (delegate as BluetoothServoTransport).device.mtuNow
          : null,
    });
    return bytes;
  }

  @override
  Future<List<int>> readStatus() async {
    final bytes = await delegate.readStatus();
    emit('status', {'raw': hex(bytes)});
    return bytes;
  }

  @override
  Future<void> writeCommand(List<int> packet) async {
    buffered.add(List.of(packet));
    List<int>? raw;
    try {
      raw = assembly.add(packet);
    } catch (_) {
      buffered.clear();
      assembly.reset();
      rethrow;
    }
    if (raw == null) return;
    final packets = List<List<int>>.of(buffered);
    buffered.clear();
    final request = ServoMessage.decode(raw);
    final allowed = <int>{1, 2, 0x31, 0x40, 0x51, 0x52, 0x54, 0x56};
    if (stage == 'cache') {
      allowed.removeWhere((op) => !{1, 2, 0x51}.contains(op));
    }
    if (executionProfile) allowed.addAll({0x22, 0x23, 0x55});
    if (stage == 'postpower') allowed.addAll({0x10, 0x53});
    if (!allowed.contains(request.opcode) || request.boot != boot) {
      buffered.clear();
      throw StateError('Audited command denied: ${request.opcode}');
    }
    if (stage != 'postpower' &&
        request.opcode == 0x54 &&
        request.payload.single != 0) {
      buffered.clear();
      throw StateError('Baseline must not apply mapping');
    }
    if ({
          1,
          2,
          0x10,
          0x23,
          0x31,
          0x51,
          0x52,
          0x55,
          0x56,
        }.contains(request.opcode) &&
        request.payload.isNotEmpty) {
      throw StateError('Nonempty payload on empty command denied');
    }
    if (request.opcode == 0x53 &&
        (hex(request.payload) != '08' || ++modeWrites > 1)) {
      throw StateError('Only one expected-current8 PV3 write allowed');
    }
    if (request.opcode == 0x54) {
      if (!{'00', '01'}.contains(hex(request.payload))) {
        throw StateError('Mapping payload denied');
      }
      if (hex(request.payload) == '01' && ++mappingWrites > 1) {
        throw StateError('Repeated mapping application denied');
      }
    }
    if (request.opcode == 0x55 && ++preparations > 1) {
      throw StateError('Repeated preparation denied');
    }
    if (request.opcode == 0x40 &&
        (request.payload.length != 3 ||
            request.payload[2] != 0 ||
            !{
              0x6083,
              0x6084,
              0x2002,
              0x2101,
              0x2102,
              0x2103,
              0x2104,
              0x2004,
            }.contains(request.payload[0] | request.payload[1] << 8))) {
      throw StateError('Parameter READ outside approved eight objects denied');
    }
    if (request.opcode == 0x10 && ++initializations > 1) {
      throw StateError('Repeated INITIALIZE denied');
    }
    if (request.opcode == 0x22) {
      if (++starts > 1 || hex(request.payload) != 'c0b4b3ff') {
        throw StateError(
          'Only one approved normal-CW output5rpm START allowed',
        );
      }
    }
    if (request.opcode == 0x23 && ++stops > 1) {
      throw StateError('Repeated STOP denied');
    }
    commands.add(request);
    emit('command', {
      'opcode': request.opcode,
      'request_id': request.requestId,
      'boot': '${request.boot}',
      'token': '${request.token}',
      'raw': hex(raw),
    });
    for (var index = 0; index < packets.length; index++) {
      if (index == 0) {
        emit('att_send_begin', {
          'opcode': request.opcode,
          'request_id': request.requestId,
        });
      }
      final fragment = packets[index];
      emit('att_fragment_begin', {
        'opcode': request.opcode,
        'request_id': request.requestId,
        'index': index,
        'bytes': fragment.length,
      });
      try {
        await delegate.writeCommand(fragment);
        emit('att_fragment_done', {
          'request_id': request.requestId,
          'index': index,
        });
      } catch (error) {
        emit('att_fragment_error', {
          'request_id': request.requestId,
          'index': index,
          'error': '$error',
        });
        rethrow;
      }
    }
  }
}

Map<String, Object?> prep(ServoPreparationResult? value) => value == null
    ? {}
    : {
        'opcode': value.message.opcode,
        'kind': value.message.kind,
        'status': value.message.status,
        'journal': value.journal,
        'generation': value.generation,
        'phase': value.phase,
        'flags': value.flags,
        'quarantine': value.quarantine,
        'frame_fault': value.frameFault,
        'mode_before': value.modeBefore,
        'mode_after': value.modeAfter,
        'mode_display': value.modeDisplay,
        'mapping_code': value.mappingCode,
        'mapping_writes': value.mappingWriteAttempts,
        'payload': hex(value.message.payload),
      };

void main() => runApp(const MaterialApp(home: ValidationProbe()));

class ValidationProbe extends StatefulWidget {
  const ValidationProbe({super.key});
  @override
  State<ValidationProbe> createState() => _ValidationProbeState();
}

class _ValidationProbeState extends State<ValidationProbe> {
  final c = AcServoController(
    automaticFaultRecovery: false,
    automaticStopInitialization: false,
    pollStatus: false,
  );
  final t = AuditedTransport(
    BluetoothServoTransport(
      BluetoothDevice.fromId('44:BD:8D:D0:9D:2A'),
      statusReadTimeoutSeconds: 1,
    ),
  );
  StreamSubscription<List<int>>? resultSubscription;
  final resultAssembly = ServoReassembler();
  String report = '승인된 Android 검증: $stage';
  bool movingRequestSent = false, stopRequested = false, safeStopped = false;
  bool releaseVerified = false;
  Timer? stopTimer;
  Stopwatch? runClock;
  Completer<void>? timedStopDone;
  Future<void>? stopFuture;

  Future<void> requestStop(String reason) {
    final existing = stopFuture;
    if (existing != null) return existing;
    stopRequested = true;
    emit('stop_requested', {
      'reason': reason,
      'running_elapsed_us': runClock?.elapsedMicroseconds,
    });
    final pending = () async {
      await c.stop();
      safeStopped =
          c.stopConfirmed &&
          [2, 4].contains(c.status?.state) &&
          (c.status!.evidence & 7) == 7;
    }();
    stopFuture = pending;
    unawaited(pending.then<void>((_) {}, onError: (Object _, StackTrace _) {}));
    return pending;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => run());
  }

  void note(String message) {
    emit('step', {'text': message});
    if (mounted) setState(() => report = message);
  }

  void require(bool condition, String message) {
    if (!condition) throw StateError(message);
  }

  Future<void> connect() async {
    final permission = await BlePermissions().check();
    require(permission.granted, permission.message);
    require(
      await readBleAdapterState() == BluetoothAdapterState.on,
      'Bluetooth is not on',
    );
    await c.connectTransport(t).timeout(const Duration(seconds: 35));
    resultSubscription = t.results.listen((packet) {
      final logical = resultAssembly.add(packet);
      if (logical != null) {
        emit('result', {'raw': hex(logical)});
        final result = ServoMessage.decode(logical);
        if (executionProfile &&
            result.opcode == 0x22 &&
            result.kind == 2 &&
            result.status == 0 &&
            result.boot == c.info!.boot &&
            result.token == c.token &&
            result.payload.isNotEmpty &&
            result.payload[0] == 7 &&
            runClock == null &&
            t.commands.any(
              (m) => m.opcode == 0x22 && m.requestId == result.requestId,
            )) {
          runClock = Stopwatch()..start();
          timedStopDone = Completer<void>();
          unawaited(
            timedStopDone!.future.then<void>(
              (_) {},
              onError: (Object _, StackTrace _) {},
            ),
          );
          stopTimer = Timer(const Duration(seconds: 3), () {
            requestStop('RUNNING-final +3s deadline').then(
              (_) => timedStopDone!.complete(),
              onError: (Object e, StackTrace s) =>
                  timedStopDone!.completeError(e, s),
            );
          });
          emit('stop_deadline_armed', {'delay_ms': 3000});
        }
      }
    });
    require(
      c.info!.supportsPreparationDiagnostics,
      'bit9 diagnostics required',
    );
    await c.refreshPreparationStatus();
    emit('preparation', prep(c.preparationStatus));
  }

  Future<Map<String, dynamic>> settings(String label) async {
    await c.readAllParameters();
    require(
      c.parameters.length == 8 && c.parameters.values.every((v) => v.valid),
      'All8 valid parameter READs required',
    );
    final ratio = await c.readRatio();
    final values = <String, dynamic>{
      'parameters': {
        for (final entry in c.parameters.entries)
          entry.key.toRadixString(16): entry.value.value,
      },
      'ratio_n': ratio.$1,
      'ratio_d': ratio.$2,
    };
    emit(label, values);
    return values;
  }

  void sameSettings(
    Map<String, dynamic> baseline,
    Map<String, dynamic> current,
    String label,
  ) {
    require(
      jsonEncode(baseline['parameters']) == jsonEncode(current['parameters']) &&
          baseline['ratio_n'] == current['ratio_n'] &&
          baseline['ratio_d'] == current['ratio_d'],
      '$label settings differ: baseline=$baseline actual=$current',
    );
    emit('settings_match', {'label': label});
  }

  Future<void> run() async {
    emit('begin');
    bool success = false;
    try {
      note('INFO·STATUS·저널 확인');
      await connect();
      if (stage == 'cache') {
        require(
          t.maxCommandPacketLength >= 43,
          'Negotiated capacity does not fit a single READ',
        );
        emit('cache_framing_check', prep(c.preparationStatus));
        note('새 저널·40바이트 단일 캐시 조회 확인 · 구동 없음');
        success = true;
      } else if (stage == 'baseline') {
        require(
          [2, 4].contains(c.status!.state) && c.preparationStatus?.journal == 2,
          'B0 requires safe IDLE/READY and DONE; no initialization is attempted in baseline stage',
        );
        final values = await settings('B0');
        final mode = await c.readOperatingMode();
        final mapping = await c.inspectPdoMapping();
        emit('baseline_mode', prep(mode));
        emit('baseline_mapping', prep(mapping));
        final saved = {
          'boot': '${c.info!.boot}',
          'values': values,
          'mode': prep(mode),
          'mapping': prep(mapping),
        };
        require(
          await (await SharedPreferences.getInstance()).setString(
            baselineKey,
            jsonEncode(saved),
          ),
          'B0 persistence failed',
        );
        note('B0 설정 기준선 저장 완료 · 전체 전원 재인가 안내 대기');
        success = true;
      } else if (executionProfile) {
        final savedText = (await SharedPreferences.getInstance()).getString(
          baselineKey,
        );
        require(savedText != null, 'B0 is missing');
        final saved = jsonDecode(savedText!) as Map<String, dynamic>;
        require(
          saved['boot'] != '${c.info!.boot}',
          'P4 boot did not change; full power cycle unverified',
        );
        require(c.info!.supportsConditionalInitialization, 'bit14 is absent');
        final baseline = saved['values'] as Map<String, dynamic>;
        if (stage == 'postpower') {
          note('명시적 비구동 INITIALIZE 1회');
          require(
            [0, 2, 10].contains(c.status!.state),
            'Unexpected initial state; no forced reinitialization',
          );
          await c.initialize();
          emit('initialized', prep(c.preparationStatus));
        } else {
          require(
            '${c.info!.boot}' == '8067382496472907145',
            'Resume boot changed',
          );
          final p = c.preparationStatus!;
          final transport = p.transport;
          require(
            c.status!.state == 2 &&
                (c.status!.evidence & 7) == 7 &&
                p.journal == 2 &&
                !p.quarantine &&
                !p.frameFault &&
                !p.bootJournalLocked &&
                !p.siiFault &&
                transport?.valid == true &&
                transport?.soemPresent == true &&
                transport?.owner == 0 &&
                transport?.usedSlotCount == 0 &&
                transport?.slotBitmap == 0 &&
                transport?.frameFaultLatched == false &&
                transport?.effectiveFrameFault == false,
            'Resume requires independently confirmed safe DONE/IDLE transport',
          );
          emit('resume_checkpoint', {
            'prior_missing_result_request': 36,
            'boot': '${c.info!.boot}',
            'journal': prep(p),
            'initialization_repeated': false,
          });
        }
        if (stage == 'postpower') {
          final b1 = await settings('B1');
          sameSettings(baseline, b1, 'B0-B1');
        }
        note('운전 모드 확인·필요한 PV3 적용');
        var mode = await c.readOperatingMode();
        emit('mode_read', prep(mode));
        if (mode.modeAfter == 8 && mode.modeDisplay == 8) {
          require(stage == 'postpower', 'Resume must not repeat mode writes');
          mode = await c.setVelocityOperatingMode(8);
          emit('mode_updated', prep(mode));
        }
        require(
          mode.modeAfter == 3 && mode.modeDisplay == 3,
          'Mode3 not independently verified',
        );
        note('PDO 조회·지원되는 기존 구성만 승인 전환');
        var mapping = await c.inspectPdoMapping();
        emit('mapping_read', prep(mapping));
        if (mapping.mappingCode == 1 && mapping.legacyMappingConfirmed) {
          require(
            stage == 'postpower',
            'Resume must not repeat mapping writes',
          );
          mapping = await c.applyLegacyPdoMapping();
          emit('mapping_updated', prep(mapping));
        }
        require(
          mapping.mappingCode == 0 && mapping.targetMappingMatched,
          'Target PDO not independently verified',
        );
        final b2 = await settings('B2');
        sameSettings(baseline, b2, 'B0-B2');
        final n = b2['ratio_n'] as int, d = b2['ratio_d'] as int;
        require(
          5 * n / d * 1000 <= c.info!.motorLimitMrpm,
          'Approved5rpm exceeds actual motor limit',
        );
        final preferences = await SharedPreferences.getInstance();
        final trialKey = 'acServoV059SingleDriveAttempt:${c.info!.boot}';
        require(
          preferences.getBool(trialKey) != true,
          'This boot already reserved the single approved preparation/motion trial',
        );
        require(
          await preferences.setBool(trialKey, true),
          'Could not durably reserve the single approved trial',
        );
        emit('single_trial_reserved', {'boot': '${c.info!.boot}'});
        note('PREPARE_OFF · 이후 START 전 SDO 없음');
        final prepared = await c.prepareForOperation();
        emit('prepared', prep(prepared));
        require(
          c.status!.state == 4 && (c.status!.evidence & 7) == 7,
          'READY/evidence7 required',
        );
        note('제품 정상 CW5rpm START 1회');
        movingRequestSent = true;
        await c.startProductRpm(5);
        final motionBoot = c.info!.boot, motionSession = c.status!.session;
        require(
          runClock != null && timedStopDone != null,
          'START final did not arm independent STOP',
        );
        final running = runClock!;
        int validSamples = 0;
        BigInt? lastTime;
        int? firstPosition, lastPosition;
        // No new native read after1.7s: its1s timeout leaves headroom before
        // the independent3s STOP. Periodic controller polling is disabled.
        while (!stopRequested && running.elapsedMilliseconds < 1700) {
          await c.refreshStatus();
          final s = c.status!;
          require(
            s.boot == motionBoot &&
                s.session == motionSession &&
                s.state == 7 &&
                c.feedbackFresh &&
                s.wkcSigned == 3 &&
                s.driveError == 0 &&
                (s.statusword & 0x006f) == 0x0027 &&
                s.controlword == 0x000f &&
                s.targetRaw < 0 &&
                s.velocityRaw < 0,
            'Invalid running feedback; stopping early',
          );
          if (lastTime != s.feedbackUs) {
            require(
              lastTime == null || s.feedbackUs > lastTime,
              'Feedback time moved backwards',
            );
            lastTime = s.feedbackUs;
            validSamples++;
            firstPosition ??= s.unwrappedCounts;
            lastPosition = s.unwrappedCounts;
          }
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        note('STOP 1회');
        await timedStopDone!.future;
        final stop = c.lastResult;
        safeStopped =
            c.stopConfirmed &&
            [2, 4].contains(c.status!.state) &&
            (c.status!.evidence & 7) == 7;
        emit('stop_result', {
          'raw': stop == null ? null : hex(stop.encode()),
          'valid_running_samples': validSamples,
          'position_delta': firstPosition == null || lastPosition == null
              ? null
              : lastPosition - firstPosition,
        });
        require(
          stop?.opcode == 0x23 &&
              stop?.kind == 2 &&
              stop?.status == 0 &&
              c.status!.state == 4 &&
              (c.status!.evidence & 0x0f) == 0x0f,
          'STOP READY/evidence0F unverified',
        );
        await c.refreshPreparationStatus();
        emit('stopped_journal', prep(c.preparationStatus));
        require(
          c.preparationStatus?.journal == 2 &&
              !c.preparationStatus!.quarantine &&
              !c.preparationStatus!.frameFault,
          'STOP DONE/protection proof missing',
        );
        require(
          validSamples >= 3 &&
              firstPosition != null &&
              lastPosition != null &&
              lastPosition < firstPosition,
          'Running direction/sample proof missing',
        );
        final b3 = await settings('B3');
        sameSettings(baseline, b3, 'B0-B3');
        final finalMode = await c.readOperatingMode();
        final finalMapping = await c.inspectPdoMapping();
        emit('final_mode', prep(finalMode));
        emit('final_mapping', prep(finalMapping));
        require(
          finalMode.modeAfter == 3 &&
              finalMode.modeDisplay == 3 &&
              finalMapping.mappingCode == 0 &&
              finalMapping.targetMappingMatched &&
              finalMapping.mappingWriteAttempts == 0,
          'Final mode/PDO differs from approved preparation',
        );
        note('소프트웨어 종료·설정 보존 확인 · 실물 정지 확인 대기');
        success = true;
      } else {
        throw StateError('Unknown validation stage');
      }
    } catch (error, stack) {
      emit('error', {'error': '$error', 'stack': '$stack'});
      note('검증 중단: $error');
    } finally {
      stopTimer?.cancel();
      if (movingRequestSent &&
          !stopRequested &&
          t.commands.any((m) => m.opcode == 0x22)) {
        try {
          await requestStop('failure safety termination');
          emit('failure_stop', {'confirmed': safeStopped});
        } catch (error) {
          emit('failure_stop_error', {'error': '$error'});
        }
      }
      final pendingStop = stopFuture;
      if (pendingStop != null) {
        try {
          await pendingStop;
        } catch (error) {
          emit('termination_wait_error', {'error': '$error'});
          success = false;
        }
      }
      final retainConnection =
          t.commands.any((m) => m.opcode == 0x22) && !safeStopped;
      if (!retainConnection &&
          c.connected &&
          !c.busy &&
          c.unresolvedRequest == null &&
          [0, 2, 4, 10].contains(c.status?.state)) {
        try {
          await c.release();
          await c.refreshStatus();
          emit('released', {
            'owner': c.status?.owner,
            'token': '${c.status?.token}',
          });
          require(
            c.status?.owner == 0 && c.status?.token == BigInt.zero,
            'Final owner/token not released',
          );
          releaseVerified = true;
        } catch (error) {
          emit('release_error', {'error': '$error'});
          success = false;
        }
      }
      emit('end', {
        'software_success': success && releaseVerified && !retainConnection,
        'release_verified': releaseVerified,
        'physical_stop': stage == 'baseline'
            ? 'no_motion_requested'
            : 'awaiting_operator',
        'connection_retained_for_unknown_stop': retainConnection,
        'opcodes': t.commands.map((m) => m.opcode).toList(),
      });
      await resultSubscription?.cancel();
      if (!retainConnection) await c.disconnect();
    }
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('AC서보 승인 절차 검증')),
    body: Padding(padding: const EdgeInsets.all(24), child: Text(report)),
  );
}
