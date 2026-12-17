import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ac_servo_controller.dart';
import 'ac_servo_drive_alarm.dart';
import 'ac_servo_preparation.dart';
import 'ac_servo_protocol.dart';
import 'ac_servo_sameboot.dart';

String _hex(int value, [int width = 4]) =>
    '0x${value.toRadixString(16).toUpperCase().padLeft(width, '0')}';

String _resultDescription(ServoMessage result) =>
    '명령 ${_hex(result.opcode, 2)} · request ${result.requestId} · '
    'kind ${result.kind} · ${servoErrorLabel(result.status)} (${result.status})';

String _known(Object? value) => value?.toString() ?? 'unknown';

bool _needsSameBootResynchronization(ServoPreparationResult? preparation) {
  if (preparation == null ||
      preparation.journal != 1 ||
      preparation.phase != 28) {
    return false;
  }
  final transport = preparation.transport;
  return preparation.quarantine ||
      preparation.frameFault ||
      preparation.bootJournalLocked ||
      preparation.siiFault ||
      (transport?.valid == true &&
          (transport!.owner != 0 ||
              transport.seedReady == true ||
              transport.usedSlotCount != 0 ||
              transport.slotBitmap != 0 ||
              transport.frameFaultLatched == true ||
              transport.effectiveFrameFault == true));
}

String _blockedRecoveryTitle(
  AcServoController controller,
  ServoStatus status,
  bool feedbackFresh,
) {
  final alarmReported = status.driveError != 0 || (status.statusword & 8) != 0;
  if (feedbackFresh && alarmReported) {
    return status.driveError == 0x5441 ? '외부 정지 입력 확인 필요' : '드라이브 알람 확인 필요';
  }
  final info = controller.info;
  final preparation = controller.preparationStatus;
  if (_needsSameBootResynchronization(preparation) &&
      info != null &&
      !info.supportsSameBootResynchronization) {
    return 'P4 재동기화 기능 미지원';
  }
  if (info?.supportsSameBootResynchronization == true) {
    if (info!.maxMessage < 208) return 'P4 복구 응답 길이 미지원';
    final sameBoot = controller.sameBootStatus;
    if (sameBoot != null) {
      if (!sameBoot.terminationValid ||
          !sameBoot.previousOwnerReleased ||
          sameBoot.reason == 1) {
        return '동일 boot 종료 근거 없음';
      }
      if (sameBoot.reason == 2) return 'P4 복구 결속 불일치';
    }
  }
  if (preparation?.journal == 1) return 'P4 자동 복구 보류';
  if (alarmReported) return 'P4 복구 상태 확인 필요';
  return 'FAULT 자동 복구 보류';
}

String? _sameBootCapabilityNote(ServoInfo info) {
  if ((info.features & 0x800) == 0) {
    return '현재 INFO에 동일 boot 재동기화 기능(bit11)이 광고되지 않아 앱에서 0x56/0x57을 실행할 수 없습니다. INFO만으로 탑재 펌웨어 버전을 확정할 수 없습니다.';
  }
  if (!info.supportsSameBootResynchronization) {
    return '동일 boot 재동기화에는 BLE 2.3 이상의 지원 프로토콜과 bit11이 필요합니다. 현재 INFO의 프로토콜 조건을 충족하지 않습니다.';
  }
  if (info.maxMessage < 208) {
    return '현재 INFO의 최대 메시지 길이는 ${info.maxMessage}바이트로 동일 boot 복구 응답에 필요한 208바이트보다 작습니다. 앱에서 복구 단계를 실행할 수 없습니다.';
  }
  return null;
}

String _failureDescription(ServoPreparationFailureRecord? record) {
  if (record == null) return '미지원/unknown';
  if (!record.observed) {
    return record.recordState == 2 ? '과거 원인 unknown' : '미관찰/unknown';
  }
  return '명령 ${_hex(record.opcode!, 2)} · request ${record.requestId} · '
      'status ${record.status} · stage ${_known(record.stage)} · detail ${_known(record.detail)}';
}

List<String> _preparationDiagnosticLines(AcServoController controller) {
  final result = controller.preparationStatus;
  if (result == null) return [];
  final transport = result.transport;
  return [
    'p4_preparation_received_at: ${controller.preparationStatusReceivedAt?.toIso8601String() ?? "unknown"}',
    'p4_snapshot_observed_at: unknown',
    'p4_journal: ${result.journalLabel}',
    'p4_generation: ${result.generation}',
    'p4_phase: ${result.phase}',
    'p4_quarantine: ${result.quarantine}',
    'p4_frame_fault: ${result.frameFault}',
    'p4_boot_journal_locked: ${result.bootJournalLocked}',
    'p4_sii_fault: ${result.siiFault}',
    'p4_mode_before: ${_known(result.modeBefore)}',
    'p4_mode_after: ${_known(result.modeAfter)}',
    'p4_mode_display: ${_known(result.modeDisplay)}',
    'p4_transport_valid: ${_known(transport?.valid)}',
    'p4_soem_present: ${_known(transport?.soemPresent)}',
    'p4_internal_owner: ${_known(transport?.owner)}',
    'p4_seed_ready: ${_known(transport?.seedReady)}',
    'p4_raw_frame_fault: ${_known(transport?.frameFaultLatched)}',
    'p4_effective_frame_fault: ${_known(transport?.effectiveFrameFault)}',
    'p4_transport_slots: ${_known(transport?.usedSlotCount)}',
    'p4_transport_slot_bitmap: ${transport?.slotBitmap == null ? "unknown" : _hex(transport!.slotBitmap!, 8)}',
    'p4_observation_used: ${_known(transport?.observationUsed)}',
    'p4_observation_reason: ${_known(transport?.observationReason)}',
    'p4_active_recovery_attempted: unknown',
    'p4_first_failure: ${_failureDescription(result.firstFailure)}',
    'p4_last_recovery_failure: ${_failureDescription(result.lastRecoveryFailure)}',
    'p4_preparation_payload_hex: ${result.message.payload.map((b) => b.toRadixString(16).padLeft(2, "0")).join()}',
  ];
}

List<String> _sameBootDiagnosticLines(AcServoController controller) {
  final result = controller.sameBootStatus;
  if (result == null) return [];
  return [
    'sameboot_received_at: ${controller.sameBootStatusReceivedAt?.toIso8601String() ?? "unknown"}',
    'sameboot_boot: ${result.message.boot}',
    'sameboot_stage: ${result.stage} / ${result.stageLabel}',
    'sameboot_reason: ${result.reason} / ${result.reasonLabel}',
    'sameboot_stored_failure: ${result.storedFailureReason} / ${result.storedFailureReasonLabel}',
    'sameboot_failed_session: ${result.failedSession}',
    'sameboot_active_generation: ${result.generation}',
    'sameboot_epoch: ${result.epoch}',
    'sameboot_nic_epoch: ${result.nicEpoch}',
    'sameboot_action_started_p4_us: ${result.actionStartedUs}',
    'sameboot_termination_valid: ${result.terminationValid}',
    'sameboot_previous_owner_released: ${result.previousOwnerReleased}',
    'sameboot_pending: ${result.pending} / slot ${result.pendingSlot}',
    'sameboot_attempted: ${result.attempted}',
    'sameboot_proof: ${result.proof}',
    'sameboot_quarantine: ${result.quarantine}',
    'sameboot_frame_fault: ${result.frameFault}',
    'sameboot_lower_stage: ${result.lowerStage}',
    'sameboot_original_protection_flags: ${_known(result.originalProtectionFlags)}',
    'sameboot_observations: stored sequential; device timestamp unavailable; current freshness unknown',
    for (final value in result.observations)
      'sameboot_${value.name}: valid=${value.valid} raw=${_known(value.raw)} value=${_known(value.value)} error=${value.error} source=${value.source} p4_us=${_known(value.observedUs)}',
    'sameboot_payload_hex: ${result.message.payload.map((b) => b.toRadixString(16).padLeft(2, "0")).join()}',
  ];
}

List<String> _writeFailureDiagnosticLines(
  String prefix,
  ServoCommandWriteFailure failure,
) => [
  '${prefix}_command: ${failure.commandLabel}',
  '${prefix}_opcode: ${_hex(failure.opcode, 2)}',
  '${prefix}_request_id: ${failure.requestId}',
  '${prefix}_boot: ${failure.boot}',
  '${prefix}_token: ${failure.token}',
  '${prefix}_received_at: ${failure.receivedAt.toIso8601String()}',
  '${prefix}_packet: ${failure.packetIndex}/${failure.packetCount}',
  '${prefix}_packet_length: ${failure.packetLength}',
  '${prefix}_max_packet_length: ${failure.maxPacketLength}',
  '${prefix}_fragment_offset: ${failure.fragmentOffset}',
  '${prefix}_fragment_total: ${failure.fragmentTotal}',
  '${prefix}_final_result_already_received: ${failure.finalResultAlreadyReceived}',
  '${prefix}_cause: ${failure.cause}',
  '${prefix}_semantics: ATT/GATT write failure; not a device command result code',
];

/// Reports observed values only. Zero-valued stale feedback is not evidence of
/// a healthy drive, physical standstill, or a completed shutdown.
String servoFaultDiagnosticReport(AcServoController controller) {
  final info = controller.info;
  final status = controller.status;
  final result = controller.lastResult;
  final originalStop = controller.stopRecoveryStopError?.response;
  final feedbackFresh = controller.feedbackFresh && status?.wkcSigned == 3;
  return [
    'AC서보 장치 진단',
    'device: ${controller.deviceName} / ${controller.deviceId}',
    'connected: ${controller.connected}',
    if (info != null) ...[
      'protocol: ${info.major}.${info.minor}',
      'features: ${_hex(info.features, 8)}',
      'boot: ${info.boot}',
    ],
    'app_token: ${controller.token}',
    'status_received_at: ${controller.statusReceivedAt?.toIso8601String() ?? "없음"}',
    'status_fresh: ${controller.statusFresh}',
    'fault_recovery_state: ${controller.faultRecoveryState.name}',
    'fault_recovery_attempted: ${controller.faultRecoveryAttempted}',
    'fault_recovery_succeeded: ${controller.faultRecoverySucceeded}',
    if (controller.faultRecoveryNote != null)
      'fault_recovery_note: ${controller.faultRecoveryNote}',
    if (controller.faultRecoveryResult case final recoveryResult?)
      'fault_recovery_result: ${_resultDescription(recoveryResult)}',
    ..._preparationDiagnosticLines(controller),
    ..._sameBootDiagnosticLines(controller),
    if (controller.sameBootStatusError case final error?)
      'sameboot_error: $error',
    if (controller.preparationStatusError case final error?)
      'p4_preparation_error: $error',
    if (controller.initializationDiagnosticError case final error?)
      'initialization_detail_parse_error: $error',
    if (controller.preparationDiagnosticError case final error?)
      'preparation_detail_parse_error: $error',
    if (controller.lastCommandWriteFailure case final failure?)
      ..._writeFailureDiagnosticLines('write_failure', failure),
    if (controller.lastQueryWriteFailure case final failure?)
      ..._writeFailureDiagnosticLines('query_write_failure', failure),
    if (controller.lastUnmatchedCommandError case final unmatched?) ...[
      'unmatched_error_opcode: ${_hex(unmatched.opcode, 2)}',
      'unmatched_error_request_id: ${unmatched.requestId}',
      'unmatched_error_boot: ${unmatched.boot}',
      'unmatched_error_token: ${unmatched.token}',
      'unmatched_error_status: ${unmatched.status}',
      'unmatched_error_payload_length: ${unmatched.payloadLength}',
      'unmatched_error_received_at: ${unmatched.receivedAt.toIso8601String()}',
      'unmatched_error_raw: ${unmatched.rawHex}',
      'unmatched_error_semantics: ERROR did not match a pending request; not a completion or success',
    ],
    if (status != null) ...[
      'state: ${status.stateLabel} (${status.state})',
      'owner: ${status.ownerLabel} (${status.owner})',
      'status_token: ${status.token}',
      'session: ${status.session}',
      'evidence: ${_hex(status.evidence)}',
      'OFF/INIT/DONE: ${status.offConfirmed}/${status.initConfirmed}/${status.doneConfirmed}',
      'feedback_valid: ${status.feedbackValid}',
      'feedback_fresh: ${controller.feedbackFresh && status.wkcSigned == 3}',
      'feedback_us: ${status.feedbackUs}',
      'age_us: ${status.ageUs}',
      'Controlword: ${_hex(status.controlword)}',
      'Statusword: ${_hex(status.statusword)}',
      'drive_error: ${_hex(status.driveError)}',
      'drive_alarm_current: ${feedbackFresh ? (status.driveError != 0 || (status.statusword & 8) != 0 ? "present" : "absent") : "unknown"}',
      if (servoDriveAlarmLabel(status.driveError) case final alarm?)
        'drive_alarm: $alarm',
      if (feedbackFresh && servoDriveAlarmAction(status.driveError) != null)
        'drive_alarm_action: ${servoDriveAlarmAction(status.driveError)}',
      'WKC: ${status.wkcSigned}',
      'target_raw: ${status.targetRaw}',
      'velocity_raw: ${status.velocityRaw}',
      'position_raw: ${status.positionRaw}',
    ],
    if (result != null) ...[
      'last_result: ${_resultDescription(result)}',
      'last_result_payload_hex: ${result.payload.map((b) => b.toRadixString(16).padLeft(2, "0")).join()}',
    ],
    if (originalStop != null)
      'original_STOP: ${_resultDescription(originalStop)}',
    if (controller.unresolvedRequest case final unresolved?) ...[
      'unresolved: ${_hex(unresolved.opcode, 2)} / request ${unresolved.requestId}',
      'unresolved_boot: ${unresolved.boot}',
      'unresolved_token: ${unresolved.token}',
    ],
    if (controller.stopRecoveryNote != null)
      'initialization: ${controller.stopRecoveryNote}',
    if (controller.error != null) 'app_error: ${controller.error}',
    if (status?.state == 10)
      'FAULT 원인은 현재 BLE STATUS만으로 확정할 수 없습니다.'
    else
      '통신 오류와 장치 보고 상태는 구분합니다. 수신하지 못한 실행·정지 결과는 미확정입니다.',
  ].join('\n');
}

class AcServoFaultPanel extends StatelessWidget {
  const AcServoFaultPanel({super.key, required this.controller});

  final AcServoController controller;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) {
      final c = controller;
      final status = c.status;
      final recovery = c.faultRecoveryState;
      if (!c.connected ||
          status == null ||
          (status.state != 10 && recovery == ServoFaultRecoveryState.idle)) {
        return const SizedBox.shrink();
      }
      final colors = Theme.of(context).colorScheme;
      final feedbackFresh = c.feedbackFresh && status.wkcSigned == 3;
      final recovered = c.faultRecoverySucceeded;
      final preparation = c.preparationStatus;
      final working =
          c.faultRecoveryInProgress || c.preparationBusy || c.sameBootBusy;
      final title = c.sameBootBusy
          ? c.faultRecoveryInProgress
                ? 'P4 동일 boot 자동 복구 중'
                : 'P4 동일 boot 복구 상태 확인 중'
          : c.preparationBusy
          ? 'P4 복구 상태 조회 중'
          : status.state != 10 && !recovered
          ? 'P4 복구 기록 · ${status.stateLabel}'
          : switch (recovery) {
              ServoFaultRecoveryState.idle => '장치 FAULT · 원인 확인 필요',
              ServoFaultRecoveryState.recovering => 'FAULT 자동 복구 중',
              ServoFaultRecoveryState.succeeded => 'FAULT 자동 복구 완료 · 재생 대기',
              ServoFaultRecoveryState.failed => 'FAULT 자동 복구 실패',
              ServoFaultRecoveryState.unresolved => 'FAULT 복구 결과 미확정',
              ServoFaultRecoveryState.alreadyAttempted => '현재 부팅의 복구 시도 확인 필요',
              ServoFaultRecoveryState.blocked => _blockedRecoveryTitle(
                c,
                status,
                feedbackFresh,
              ),
            };
      return Card(
        key: const ValueKey('servo-fault-panel'),
        color: recovered || working
            ? colors.primaryContainer
            : colors.errorContainer,
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: recovered || working
                      ? colors.onPrimaryContainer
                      : colors.onErrorContainer,
                ),
              ),
              const SizedBox(height: 8),
              if (working) ...[
                const LinearProgressIndicator(
                  key: ValueKey('servo-fault-recovery-progress'),
                ),
                const SizedBox(height: 8),
              ],
              if (c.faultRecoveryNote case final note?)
                Text(note, key: const ValueKey('servo-fault-recovery-note')),
              if (c.info case final info?) ...[
                Text(
                  'BLE ${info.major}.${info.minor} · features ${_hex(info.features, 8)} · '
                  '동일 boot 재동기화 ${info.supportsSameBootResynchronization ? "광고됨" : "미지원"} · '
                  '최대 메시지 ${info.maxMessage}바이트',
                  key: const ValueKey('servo-p4-capability'),
                ),
                if (_sameBootCapabilityNote(info) case final note?) Text(note),
              ],
              if (recovered)
                const Text('복구를 확인했습니다. RPM 버튼을 누르면 재생합니다.')
              else if (!working && status.state == 10)
                const Text('장치가 FAULT를 보고해 재생과 일반 초기화를 진행할 수 없습니다.'),
              if (!working && !recovered && status.state != 10)
                Text('현재 장치 상태는 ${status.stateLabel}입니다. 아래 내용은 저장된 복구 기록입니다.'),
              if (preparation != null) ..._preparationWidgets(c, preparation),
              if (c.sameBootStatus case final result?)
                ..._sameBootWidgets(c, result),
              if (c.sameBootStatusError case final error?)
                Text('동일 boot 확인·복구 안내: $error'),
              if (c.preparationStatusError case final error?)
                Text('P4 복구 상태 조회 실패: $error'),
              if (servoDriveAlarmLabel(status.driveError)
                  case final alarm?) ...[
                Text(
                  feedbackFresh ? alarm : '마지막 보고: $alarm',
                  key: const ValueKey('servo-drive-alarm-label'),
                ),
                if (feedbackFresh &&
                    servoDriveAlarmAction(status.driveError) != null)
                  Text(
                    servoDriveAlarmAction(status.driveError)!,
                    key: const ValueKey('servo-drive-alarm-action'),
                  ),
                if (!feedbackFresh)
                  const Text(
                    '현재 드라이브 알람 여부는 미확인입니다. P4의 미완료 세션·보호 상태와 새로운 AL·603F·6041 조회가 필요합니다.',
                  ),
              ],
              Text(
                status.owner == 0
                    ? '제어권 없음은 현재 BLE 명령권이 없는 상태입니다. 명령권 확보와 FAULT 해제는 별개입니다.'
                    : '현재 제어권: ${status.ownerLabel} · 제어권 확보만으로 FAULT가 해제되지는 않습니다.',
              ),
              if (status.driveError == 0)
                Text(
                  feedbackFresh
                      ? '드라이브 오류 코드가 0이어도 장치 FAULT의 원인은 별도 확인이 필요합니다.'
                      : '드라이브 오류 코드는 0이지만 유효한 최신 피드백이 없어 드라이브 정상 여부를 확인할 수 없습니다.',
                ),
              const SizedBox(height: 8),
              Text(
                'Controlword ${_hex(status.controlword)} · '
                'Statusword ${_hex(status.statusword)} · '
                '드라이브 오류 ${_hex(status.driveError)} · WKC ${status.wkcSigned}',
              ),
              Text(
                '종료 증거 ${_hex(status.evidence)} · '
                '피드백 ${feedbackFresh ? "유효" : "미확인"}',
              ),
              if (!c.statusFresh)
                const Text('마지막 상태 수신이 오래되었습니다. 상태를 새로고침하세요.'),
              if (c.lastResult case final result?)
                Text('마지막 응답: ${_resultDescription(result)}'),
              if (c.faultRecoveryResult case final result?)
                Text('자동 복구 응답: ${_resultDescription(result)}'),
              if (c.stopRecoveryNote != null) Text(c.stopRecoveryNote!),
              const SizedBox(height: 8),
              if (!recovered && !working)
                const Text(
                  '복구되지 않으면 진단 정보를 복사해 펌웨어 담당자에게 전달하세요. 장치의 보호·통신·초기화 원인 확인이 필요합니다.',
                ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (c.info?.supportsSameBootResynchronization == true)
                    OutlinedButton.icon(
                      key: const ValueKey('servo-sameboot-refresh'),
                      onPressed:
                          c.busy ||
                              c.unresolvedRequest != null ||
                              c.info!.maxMessage < 208
                          ? null
                          : () async {
                              try {
                                await c.refreshSameBootStatus();
                              } catch (error) {
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('동일 boot 기록 조회 실패: $error'),
                                  ),
                                );
                              }
                            },
                      icon: const Icon(Icons.history),
                      label: const Text('동일 boot 기록 조회'),
                    ),
                  if (c.info?.supportsPreparation == true)
                    OutlinedButton.icon(
                      key: const ValueKey('servo-preparation-refresh'),
                      onPressed: c.busy || c.unresolvedRequest != null
                          ? null
                          : () async {
                              try {
                                await c.refreshPreparationStatus();
                              } catch (error) {
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('P4 상태 조회 실패: $error'),
                                  ),
                                );
                              }
                            },
                      icon: const Icon(Icons.manage_search),
                      label: const Text('P4 복구 상태 조회'),
                    ),
                  OutlinedButton.icon(
                    key: const ValueKey('servo-fault-refresh'),
                    onPressed: c.busy
                        ? null
                        : () async {
                            try {
                              await c.refreshStatus();
                            } catch (error) {
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('상태 조회 실패: $error')),
                              );
                            }
                          },
                    icon: const Icon(Icons.refresh),
                    label: const Text('상태 새로고침'),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('servo-fault-copy'),
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(text: servoFaultDiagnosticReport(c)),
                      );
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('장치 진단 정보를 복사했습니다.')),
                      );
                    },
                    icon: const Icon(Icons.copy),
                    label: const Text('진단 정보 복사'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );

  List<Widget> _sameBootWidgets(
    AcServoController controller,
    ServoSameBootResult result,
  ) => [
    const SizedBox(height: 8),
    Text(
      '동일 boot: ${result.stageLabel}',
      key: const ValueKey('servo-sameboot-stage'),
    ),
    if (!result.terminationValid || !result.previousOwnerReleased)
      const Text('동일 boot 종료·제어권 반환 근거가 없어 인수할 수 없습니다. 보호 상태를 유지합니다.'),
    Text(
      '실패 session ${result.failedSession} · ACTIVE 세대 ${result.generation} · epoch ${result.epoch}',
    ),
    Text(
      '인수 시도 ${result.attempted ? "사용" : "미사용"} · 완료 증거 ${result.proof} · 하위 단계 ${result.lowerStage}',
    ),
    if (result.reason != 0) Text('요청 결과: ${result.reasonLabel}'),
    if (result.storedFailureReason != 0)
      Text('저장된 실행 실패: ${result.storedFailureReasonLabel}'),
    const Text('저장된 순차 관찰이며 현재 드라이브 상태를 보장하지 않습니다.'),
    Column(
      key: const ValueKey('servo-sameboot-observations'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final value in result.observations)
          Text(
            '${value.name}: ${_known(value.value)} · valid ${value.valid ? 1 : 0} · '
            'source ${value.source} · P4 ${_known(value.observedUs)} us · error ${value.error}',
          ),
      ],
    ),
    Text('마지막 action 시작 P4 ${result.actionStartedUs} us · 장치 자체 시각 미제공'),
    if (controller.sameBootStatusReceivedAt case final time?)
      Text('동일 boot 응답 수신: ${time.toIso8601String()}'),
  ];

  List<Widget> _preparationWidgets(
    AcServoController controller,
    ServoPreparationResult result,
  ) {
    final transport = result.transport;
    final slots = transport?.usedSlotIndices;
    return [
      const SizedBox(height: 8),
      Text(
        '${result.journalLabel}${result.generation} · phase${result.phase}',
        key: const ValueKey('servo-p4-journal'),
      ),
      Text(
        'P4 보호: quarantine=${result.quarantine ? 1 : 0} · '
        'frame fault=${result.frameFault ? 1 : 0} · '
        'boot lock=${result.bootJournalLocked ? 1 : 0} · SII=${result.siiFault ? 1 : 0}',
      ),
      Text(
        'SOEM 내부 제어권 ${_known(transport?.owner)} · '
        'seed ${_known(transport?.seedReady)} · '
        'transport 유효 ${_known(transport?.valid)}',
      ),
      Text(
        transport?.usedSlotCount == null
            ? '사용 슬롯: unknown'
            : '사용 슬롯 ${transport!.usedSlotCount}개 · 슬롯 번호 ${slots!.isEmpty ? "없음" : slots.join(", ")}',
        key: const ValueKey('servo-p4-slots'),
      ),
      const Text('P4 일회성 복구 사용 여부: unknown'),
      Text('최초 오류: ${_failureDescription(result.firstFailure)}'),
      Text('마지막 복구 실패: ${_failureDescription(result.lastRecoveryFailure)}'),
      const Text('P4 진단은 저널·보호 상태 기록이며 현재 드라이브 AL·603F·6041 실측값과 구분합니다.'),
      if (controller.preparationStatusReceivedAt case final time?)
        Text('P4 응답 수신: ${time.toIso8601String()} · snapshot 관찰 시각 unknown'),
    ];
  }
}
