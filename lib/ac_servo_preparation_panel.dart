import 'package:flutter/material.dart';

import 'ac_servo_controller.dart';
import 'ac_servo_preparation.dart';

/// Explicit non-driving steps. Opening this panel never sends a command.
class AcServoPreparationPanel extends StatefulWidget {
  const AcServoPreparationPanel({super.key, required this.controller});

  final AcServoController controller;

  @override
  State<AcServoPreparationPanel> createState() =>
      _AcServoPreparationPanelState();
}

class _AcServoPreparationPanelState extends State<AcServoPreparationPanel> {
  String? _action, _error, _message;
  String? _outcomeDevice;
  BigInt? _outcomeBoot;

  AcServoController get c => widget.controller;

  Future<void> _run(String label, Future<void> Function() operation) async {
    if (_action != null || c.busy || c.unresolvedRequest != null) return;
    final device = c.deviceId, boot = c.info?.boot;
    setState(() {
      _action = label;
      _error = null;
      _message = null;
      _outcomeDevice = device;
      _outcomeBoot = boot;
    });
    try {
      await operation();
      if (mounted && c.deviceId == device && c.info?.boot == boot) {
        setState(
          () => _message = '$label 결과 확인 · ${c.status?.stateLabel ?? "상태 미확인"}',
        );
      }
    } catch (error) {
      if (mounted && c.deviceId == device && c.info?.boot == boot) {
        setState(() => _error = error.toString());
      }
    } finally {
      if (mounted) setState(() => _action = null);
    }
  }

  Widget _button(
    String key,
    String label,
    bool enabled,
    Future<void> Function() action,
  ) => OutlinedButton(
    key: ValueKey(key),
    onPressed: enabled ? () => _run(label, action) : null,
    child: Text(label),
  );

  String _mode(ServoPreparationResult? result) {
    if (result == null) return '미조회';
    final failure = result.message.kind == 2 && result.message.status == 0
        ? ''
        : '최근 요청 실패 · 오류 ${result.message.status} · ';
    return '${failure}6060 ${result.modeAfter ?? "미확인"} / '
        '6061 ${result.modeDisplay ?? "미확인"}';
  }

  bool _succeeded(ServoPreparationResult? result) =>
      result != null &&
      result.message.kind == 2 &&
      result.message.status == 0 &&
      result.journal == 2 &&
      result.initClosed &&
      !result.quarantine &&
      !result.frameFault &&
      !result.bootJournalLocked &&
      !result.siiFault;

  String _mapping(ServoPreparationResult? result) {
    if (result != null &&
        (result.message.kind != 2 || result.message.status != 0)) {
      return '최근 요청 실패 · 오류 ${result.message.status} · 코드 ${result.mappingCode}';
    }
    return switch (result?.mappingCode) {
      null => '미조회',
      0 when result!.targetMappingMatched => '목표 구성 일치 · 추가 쓰기 없음',
      1 when result!.legacyMappingConfirmed => '지원되는 기존 구성 · 전환 가능',
      2 => '지원하지 않는 구성 · 중단',
      3 => '읽기 실패 · 중단',
      4 => '쓰기 결과 미확정 · 재실행 금지',
      5 => '검증 불일치 · 중단',
      6 when result!.targetMappingMatched => '목표 구성 전환 완료 · 재조회 확인 필요',
      _ => '보호 조건 또는 결과 확인 필요',
    };
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (context, _) {
      final info = c.info;
      if (!c.connected || info == null) return const SizedBox.shrink();
      final state = c.status?.state;
      final working = _action != null || c.busy;
      final available =
          c.statusFresh &&
          !working &&
          c.unresolvedRequest == null &&
          const [0, 2, 4, 10].contains(state);
      final protected = c.preparedContextProtected;
      final currentOutcome =
          _outcomeDevice == c.deviceId && _outcomeBoot == info.boot;
      final supportsPreparation = info.supportsPreparation;
      final canInspect = available && supportsPreparation && !protected;
      final canInitialize =
          available &&
          info.supportsControl &&
          (const [0, 2].contains(state) ||
              (state == 10 && info.supportsConditionalInitialization));
      final mode = c.modeStatus;
      final pdo = c.pdoStatus;
      final modeReady =
          _succeeded(mode) &&
          mode!.modeCode == 0 &&
          mode.modeBefore == 3 &&
          mode.modeAfter == 3 &&
          mode.modeDisplay == 3;
      final pdoReady =
          _succeeded(pdo) && pdo!.mappingCode == 0 && pdo.targetMappingMatched;
      final preparation = c.preparationStatus;
      final prepareResult = c.preparationResult;
      return Card(
        key: const ValueKey('servo-preparation-panel'),
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '초기화 및 운전 준비',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              const Text('RPM 버튼을 누르면 필요한 초기화·모드·PDO·운전 준비를 확인한 뒤 재생합니다.'),
              const Text('아래 버튼은 각 단계를 개별 확인할 때 사용합니다.'),
              const SizedBox(height: 12),
              if (working) ...[
                const LinearProgressIndicator(
                  key: ValueKey('servo-preparation-progress'),
                ),
                const SizedBox(height: 8),
                Text(_action ?? c.phase),
              ],
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _button(
                    'servo-preparation-status',
                    '복구 상태 조회',
                    available && supportsPreparation,
                    c.refreshPreparationStatus,
                  ),
                  _button(
                    'servo-initialize',
                    '초기화',
                    canInitialize,
                    c.initialize,
                  ),
                  _button(
                    'servo-recover',
                    '미완료 작업 복구',
                    canInspect &&
                        info.supportsRecovery &&
                        preparation?.journal == 1,
                    c.recover,
                  ),
                ],
              ),
              if (state == 10 && !info.supportsConditionalInitialization)
                const Text('이 펌웨어는 FAULT에서 명시적 초기화를 지원하지 않습니다.'),
              if (supportsPreparation) ...[
                const Divider(height: 24),
                Text(
                  '운전 모드: ${_mode(mode)}',
                  key: const ValueKey('servo-operating-mode-value'),
                ),
                const Text(
                  '속도 제어는 PV3(6060/6061=3/3)을 사용합니다. 자동/수동 튜닝과 별개입니다.',
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _button(
                      'servo-mode-read',
                      '운전 모드 조회',
                      canInspect && const [2, 4].contains(state),
                      () async {
                        await c.readOperatingMode();
                      },
                    ),
                    _button(
                      'servo-mode-pv3',
                      'PV3 적용',
                      canInspect &&
                          const [2, 4].contains(state) &&
                          _succeeded(mode) &&
                          mode?.modeCode == 0 &&
                          mode?.modeBefore == 8 &&
                          mode?.modeAfter == 8 &&
                          mode?.modeDisplay == 8,
                      () async {
                        await c.setVelocityOperatingMode(mode!.modeAfter!);
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'PDO: ${_mapping(pdo)}',
                  key: const ValueKey('servo-pdo-value'),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _button(
                      'servo-pdo-read',
                      'PDO 구성 조회',
                      canInspect && const [2, 4].contains(state),
                      () async {
                        await c.inspectPdoMapping();
                      },
                    ),
                    _button(
                      'servo-pdo-apply',
                      '기존 PDO를 속도 제어 구성으로 전환',
                      canInspect &&
                          const [2, 4].contains(state) &&
                          _succeeded(pdo) &&
                          pdo?.mappingCode == 1 &&
                          pdo?.legacyMappingConfirmed == true,
                      () async {
                        await c.applyLegacyPdoMapping();
                      },
                    ),
                  ],
                ),
                const Divider(height: 24),
                const Text(
                  '운전 준비 전에 파라미터·감속비를 확인하세요. 준비 후 START 전에는 추가 SDO 조회를 하지 않습니다.',
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _button(
                      'servo-preparation-read-settings',
                      '설정 현재값 전체 조회',
                      available && c.canReadSettings,
                      c.readAllParameters,
                    ),
                    _button(
                      'servo-prepare-off',
                      '운전 준비 · 모터 OFF',
                      canInspect && state == 2 && modeReady && pdoReady,
                      () async {
                        await c.prepareForOperation();
                      },
                    ),
                  ],
                ),
                if (prepareResult != null)
                  Text(
                    '최근 준비 응답: ${_succeeded(prepareResult) && prepareResult.communicationPrepared ? "완료" : "미완료"} · '
                    '${prepareResult.journalLabel}${prepareResult.generation}',
                    key: const ValueKey('servo-preparation-result'),
                  ),
              ],
              if (protected)
                Text(
                  c.preparedContextVerified
                      ? '운전 준비 완료 · 재생 대기. 준비 상태를 보호하기 위해 설정 조회·변경을 잠갔습니다.'
                      : '운전 준비 결과 확인 필요 · 추가 설정 조회·변경과 준비 재실행을 잠갔습니다.',
                  key: const ValueKey('servo-prepared-context'),
                ),
              if (c.unresolvedRequest != null)
                const Text('이전 요청의 결과가 미확정입니다. 결과 확인 후 다음 단계를 진행하세요.'),
              if (currentOutcome && _message != null)
                Text(_message!, key: const ValueKey('servo-preparation-note')),
              if (c.initializationResult case final result?)
                Text(
                  '최근 초기화 응답: ${result.kind == 2 && result.status == 0 ? "완료" : "미완료 · 오류 ${result.status}"}',
                  key: const ValueKey('servo-initialization-result'),
                ),
              if (c.initializationRecoveryDetail case final detail?)
                Text(
                  '초기화 중 복구 기록: ${detail.journalLabel}${detail.generation} · 단계 ${detail.stage} · 결과 ${detail.ttCode}',
                ),
              if (currentOutcome && _error != null)
                Text(
                  _error!,
                  key: const ValueKey('servo-preparation-error'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      );
    },
  );
}
