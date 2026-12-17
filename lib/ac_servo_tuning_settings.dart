import 'dart:async';

import 'package:flutter/material.dart';

import 'ac_servo_controller.dart';
import 'ac_servo_button_speeds.dart';
import 'ac_servo_protocol.dart';
import 'ac_servo_speed_profiles.dart';
import 'ac_servo_tuning.dart';

class _TuningRequestNotSent implements Exception {
  const _TuningRequestNotSent(this.reason);
  final String reason;
  @override
  String toString() => reason;
}

/// Drive tuning uses the existing validated READ/WRITE and RAM backup path.
class AcServoTuningSettings extends StatefulWidget {
  const AcServoTuningSettings({
    super.key,
    required this.controller,
    required this.active,
    this.autoRead = true,
    this.speedControl,
    this.speedProfilesStore,
    this.buttonSpeedsStore,
    this.onReadCurrent,
  });

  final AcServoController controller;
  final bool active;
  final bool autoRead;
  final Widget? speedControl;
  final ServoSpeedProfilesStore? speedProfilesStore;
  final ServoButtonSpeedsStore? buttonSpeedsStore;
  final Future<void> Function()? onReadCurrent;

  @override
  State<AcServoTuningSettings> createState() => _AcServoTuningSettingsState();
}

class _AcServoTuningSettingsState extends State<AcServoTuningSettings> {
  bool _connected = false, _working = false, _scheduled = false;
  bool _readAttempted = false, _operationSeen = false;
  String? _deviceId, _error;
  BigInt? _boot;
  int _connectionRevision = 0, _editorRevision = 0;

  AcServoController get c => widget.controller;
  bool get _canRead =>
      widget.active &&
      c.canConfigure &&
      c.canReadSettings &&
      !c.busy &&
      !_working &&
      c.unresolvedRequest == null;

  bool get _canPrepareRead =>
      widget.onReadCurrent != null &&
      widget.active &&
      c.connected &&
      c.statusFresh &&
      c.info?.supportsParameters == true &&
      const [0, 2, 4].contains(c.status?.state) &&
      !c.preparedContextProtected &&
      !c.busy &&
      !_working &&
      c.unresolvedRequest == null;

  @override
  void initState() {
    super.initState();
    c.addListener(_changed);
    _synchronizeConnection();
    _scheduleRead();
  }

  @override
  void didUpdateWidget(covariant AcServoTuningSettings oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != c) {
      oldWidget.controller.removeListener(_changed);
      c.addListener(_changed);
      _connected = false;
      _deviceId = null;
      _boot = null;
    }
    _synchronizeConnection();
    _scheduleRead();
  }

  void _synchronizeConnection() {
    final changed =
        _connected != c.connected ||
        (c.connected && (_deviceId != c.deviceId || _boot != c.info?.boot));
    if (changed) {
      _connected = c.connected;
      _deviceId = c.deviceId;
      _boot = c.info?.boot;
      ++_connectionRevision;
      ++_editorRevision;
      _readAttempted = false;
      _operationSeen = false;
      _scheduled = false;
      _working = false;
      _error = null;
    }
    if (c.connected && const [5, 6, 7, 8, 9].contains(c.status?.state)) {
      _operationSeen = true;
    } else if (_operationSeen && const [2, 4].contains(c.status?.state)) {
      // Refresh the drive-managed values once after returning from operation.
      _operationSeen = false;
      _readAttempted = false;
    }
  }

  void _changed() {
    if (!mounted) return;
    _synchronizeConnection();
    setState(() {});
    _scheduleRead();
  }

  void _scheduleRead() {
    if (widget.speedProfilesStore != null ||
        !widget.autoRead ||
        _readAttempted ||
        _scheduled ||
        !_canRead) {
      return;
    }
    final revision = _connectionRevision;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || revision != _connectionRevision) return;
      _scheduled = false;
      if (_canRead && !_readAttempted) unawaited(_readAll());
    });
  }

  String get _guardReason {
    if (!c.connected) return '장치 연결을 확인하세요.';
    if (!widget.active) return '설정화면에서 요청하세요.';
    if (c.unresolvedRequest != null) return '이전 요청의 결과를 먼저 확인하세요.';
    if (c.preparedContextProtected) {
      return c.preparedContextVerified
          ? '운전 준비가 완료되었습니다. START 전에는 추가 설정 조회·변경을 하지 않습니다.'
          : '운전 준비 결과를 먼저 확인하세요. 추가 설정 조회·변경을 잠갔습니다.';
    }
    if (c.busy || _working) return '다른 요청을 처리 중입니다.';
    return '현재 상태는 ${c.status?.stateLabel ?? "미확인"}입니다. 정지 완료 후 IDLE / READY에서 설정하세요.';
  }

  Future<bool> _operate(
    Future<void> Function() action, {
    bool propagateError = false,
    bool allowPreparation = false,
  }) async {
    if (!(allowPreparation ? _canRead || _canPrepareRead : _canRead)) {
      if (propagateError) throw _TuningRequestNotSent(_guardReason);
      return false;
    }
    final revision = _connectionRevision;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      await action();
      final current = mounted && revision == _connectionRevision;
      if (!current && propagateError) {
        throw StateError('연결이 변경되어 요청 결과를 현재 장치에서 확인할 수 없습니다.');
      }
      return current;
    } catch (error) {
      if (mounted && revision == _connectionRevision) {
        setState(() => _error = error.toString());
      }
      if (propagateError) rethrow;
      return false;
    } finally {
      if (mounted && revision == _connectionRevision) {
        setState(() => _working = false);
      }
    }
  }

  Future<void> _readAll() async {
    if (!_canRead && !_canPrepareRead) return;
    // Mark before READ: a failure waits for an explicit retry, not STATUS ticks.
    _readAttempted = true;
    await _operate(
      widget.onReadCurrent ?? c.readAllParameters,
      allowPreparation: widget.onReadCurrent != null,
    );
  }

  Future<Map<int, ServoParameterValue>> _captureProfileParameters() async {
    _readAttempted = true;
    await _operate(
      widget.onReadCurrent ?? c.readAllParameters,
      propagateError: true,
      allowPreparation: widget.onReadCurrent != null,
    );
    return Map<int, ServoParameterValue>.unmodifiable(c.parameters);
  }

  Future<void> _changeMode(ServoTuningMode mode) async {
    final revision = _connectionRevision;
    final success = await _operate(() async {
      await c.setAutomaticMode(mode == ServoTuningMode.automatic);
      if (mounted && revision == _connectionRevision && c.canConfigure) {
        await c.readAllParameters();
      }
    });
    if (success && mounted) {
      setState(() => ++_editorRevision);
    }
  }

  Future<void> _changeLoadType(ServoLoadType type) async {
    final revision = _connectionRevision;
    final success = await _operate(() async {
      await c.setLoadType(type);
      if (mounted && revision == _connectionRevision && c.canConfigure) {
        await c.readAllParameters();
      }
    });
    if (success && mounted) setState(() => ++_editorRevision);
  }

  Future<ServoParameterValue> _write(int index, int value) async {
    final previous = c.parameters[index];
    await _operate(() => c.writeParameter(index, value), propagateError: true);
    final updated = c.parameters[index];
    if (updated == null || identical(previous, updated)) {
      throw StateError('쓰기 후 새 장치 조회 결과가 확인되지 않았습니다. 현재값을 다시 조회하세요.');
    }
    return updated;
  }

  Future<ServoParameterValue> _refresh(int index) async {
    late ServoParameterValue updated;
    await _operate(() async {
      updated = await c.readParameter(index);
    }, propagateError: true);
    return updated;
  }

  Widget _card(String title, List<Widget> children) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    ),
  );

  Widget _editor(int index, {required bool writable}) {
    final definition = ServoParameterDefinition.byIndex(index);
    final supported =
        !definition.requiresInertia || c.info?.supportsInertia == true;
    return _ServoParameterEditor(
      key: ValueKey((_connectionRevision, _editorRevision, index)),
      definition: definition,
      label: index == 0x2004 ? '관성비 설정' : null,
      value: c.parameters[index],
      supported: supported,
      canRead: _canRead && supported,
      canWrite: _canRead && writable && supported,
      unavailableReason: definition.manualOnly && !writable
          ? '수동 모드에서 변경할 수 있습니다.'
          : _guardReason,
      onApply: (raw) => _write(index, raw),
      onRead: () => _refresh(index),
    );
  }

  @override
  Widget build(BuildContext context) {
    final modeValue = c.parameters[0x2002];
    final mode = servoTuningMode(modeValue);
    final manual = mode == ServoTuningMode.manual;
    final modeValid = modeValue?.valid == true && mode != null;
    final loadType = servoLoadType(modeValue);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _card('튜닝 모드', [
          Text(
            widget.speedProfilesStore == null
                ? '자동/수동 튜닝(0x2002) · 운전 모드 6060(PV3)과 별개입니다.'
                : '자동/수동 튜닝 방식은 모든 속도에 공통으로 적용합니다.',
          ),
          const SizedBox(height: 8),
          SegmentedButton<ServoTuningMode>(
            key: const ValueKey('servo-tuning-mode'),
            showSelectedIcon: false,
            emptySelectionAllowed: true,
            segments: const [
              ButtonSegment(
                value: ServoTuningMode.automatic,
                label: Text('자동'),
              ),
              ButtonSegment(value: ServoTuningMode.manual, label: Text('수동')),
            ],
            selected: mode == null ? {} : {mode},
            onSelectionChanged: _canRead && modeValid
                ? (selected) {
                    if (selected.isNotEmpty && selected.first != mode) {
                      unawaited(_changeMode(selected.first));
                    }
                  }
                : null,
          ),
          const SizedBox(height: 10),
          Text(
            modeValue?.valid == true
                ? '장치 현재값: ${modeValue!.formattedValue}'
                : '장치 현재값: 미조회',
          ),
          const SizedBox(height: 8),
          Text(
            mode == null
                ? '현재 튜닝 모드를 먼저 조회하세요.'
                : manual
                ? '수동 모드에서는 속도 게인·적분 시간·필터를 직접 조정합니다.'
                : '자동 모드에서는 드라이브가 정상 운전 중 게인·필터를 조정합니다. 부하 관성비는 별도로 입력하세요.',
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const ValueKey('servo-tuning-read'),
            onPressed: _canRead || _canPrepareRead ? _readAll : null,
            icon: const Icon(Icons.sync),
            label: Text(_working ? '처리 중…' : '현재값 전체 조회'),
          ),
          if (!c.connected) const Text('장치 연결 후 현재값을 조회합니다.'),
          if (c.connected && c.status?.state == 0)
            Text(
              widget.onReadCurrent == null
                  ? '설정 조회 준비로 초기화한 뒤 현재값을 조회하세요.'
                  : '현재값 조회를 누르면 필요한 초기화와 조회를 자동으로 처리합니다.',
            ),
          if (c.connected && !const [0, 2, 4].contains(c.status?.state))
            const Text('운전 중에는 마지막 조회값을 표시합니다. 정지 후 직접 조회하세요.'),
          if (c.preparedContextProtected)
            Text(
              c.preparedContextVerified
                  ? '운전 준비 완료 · 현재값 조회는 START 전 준비 상태를 보호하기 위해 잠겨 있습니다.'
                  : '운전 준비 결과 확인 필요 · 추가 현재값 조회는 잠겨 있습니다.',
            ),
          if (c.connected && c.info?.supportsParameters != true)
            const Text('연결한 장치의 파라미터 지원 여부를 확인하세요.'),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ]),
        _card('부하 설정 타입', [
          const Text('부하 구조에 맞는 타입을 선택합니다. 관성비 수치와 별개이며 두 속도에 공통으로 적용합니다.'),
          const SizedBox(height: 10),
          SegmentedButton<ServoLoadType>(
            key: const ValueKey('servo-load-type'),
            showSelectedIcon: false,
            emptySelectionAllowed: true,
            segments: [
              for (final type in ServoLoadType.values)
                ButtonSegment(value: type, label: Text(type.label)),
            ],
            selected: loadType == null ? {} : {loadType},
            onSelectionChanged: _canRead && loadType != null
                ? (selection) {
                    if (selection.isNotEmpty && selection.first != loadType) {
                      unawaited(_changeLoadType(selection.first));
                    }
                  }
                : null,
          ),
          const SizedBox(height: 8),
          Text(
            '장치 최근 조회 타입: ${loadType?.label ?? "미조회"}',
            key: const ValueKey('servo-load-type-current'),
          ),
          const Text('타입 변경 시 현재 자동/수동 튜닝 방식은 유지합니다.'),
        ]),
        if (widget.speedControl != null) widget.speedControl!,
        _card('부하 관성비', [
          _editor(0x2004, writable: true),
          if (c.info?.supportsInertia != true)
            const Text('관성비 설정은 관성비 기능을 지원하는 펌웨어가 필요합니다.'),
          const Text('드라이브에 설정할 부하 관성비입니다. 자동 모드에서도 이 값을 직접 설정합니다.'),
          if (widget.speedProfilesStore != null)
            const Text('관성비는 33.3 RPM과 45 RPM에 공통으로 적용합니다.'),
        ]),
        if (widget.speedProfilesStore == null)
          _card('수동 게인 / 필터', [
            if (mode == ServoTuningMode.automatic)
              const Text('자동 모드에서 게인·필터는 드라이브가 관리합니다.'),
            for (final index in [0x2101, 0x2102, 0x2103, 0x2104])
              _editor(index, writable: manual),
          ]),
        if (widget.speedProfilesStore != null ||
            widget.buttonSpeedsStore != null)
          _ServoSpeedProfileSettings(
            controller: c,
            store: widget.speedProfilesStore,
            buttonSpeedsStore: widget.buttonSpeedsStore,
            active: widget.active,
            canReadCurrent: _canRead || _canPrepareRead,
            onReadCurrent: _captureProfileParameters,
          ),
        _card('가감속', [
          if (widget.speedProfilesStore != null)
            const Text('가감속 값은 두 속도에 공통으로 적용합니다.'),
          _editor(0x6083, writable: true),
          _editor(0x6084, writable: true),
        ]),
      ],
    );
  }

  @override
  void dispose() {
    c.removeListener(_changed);
    super.dispose();
  }
}

const _speedProfileIndices = [0x2101, 0x2102, 0x2103, 0x2104];

String _profileInputText(ServoSpeedProfileValue value, int index) {
  if (index == 0x2102 && value.unit == 3 && value.raw == 10000) return '';
  final digits = switch (value.unit) {
    2 || 3 => 1,
    5 => 2,
    _ => 0,
  };
  if (digits == 0) return '${value.raw}';
  final scale = digits == 1 ? 10 : 100;
  final magnitude = value.raw.abs();
  return '${value.raw < 0 ? "-" : ""}${magnitude ~/ scale}.'
      '${(magnitude % scale).toString().padLeft(digits, '0')}';
}

String _profileSavedText(ServoSpeedProfileValue value, int index) {
  if (index == 0x2102 && value.unit == 3 && value.raw == 10000) {
    return '적분 비활성화';
  }
  final unit = switch (value.unit) {
    2 => 'Hz',
    3 || 5 => 'ms',
    4 => '코드',
    _ => 'raw',
  };
  return '${_profileInputText(value, index)} $unit';
}

class _SpeedProfileDraft {
  final inputs = {
    for (final index in _speedProfileIndices) index: TextEditingController(),
  };
  final units = <int, int>{};
  bool integralDisabled = false, dirty = false;
  int revision = 0;
  String? error, message;

  void load(ServoSpeedProfile? profile) {
    units.clear();
    for (final index in _speedProfileIndices) {
      final value = profile?.values[index];
      inputs[index]!.text = value == null
          ? ''
          : _profileInputText(value, index);
      if (value != null) units[index] = value.unit;
    }
    final integral = profile?.values[0x2102];
    integralDisabled = integral?.unit == 3 && integral?.raw == 10000;
    dirty = false;
    error = null;
    message = null;
    ++revision;
  }

  void changed(int index, int unit) {
    units.putIfAbsent(index, () => unit);
    dirty = true;
    error = null;
    message = null;
    ++revision;
  }

  void dispose() {
    for (final input in inputs.values) {
      input.dispose();
    }
  }
}

class _ButtonSpeedDraft {
  final input = TextEditingController();
  bool dirty = false;
  int revision = 0;
  String? error, message;

  void load(int? microRpm) {
    input.text = microRpm == null ? '' : formatServoButtonRpm(microRpm);
    dirty = false;
    error = null;
    message = null;
    ++revision;
  }

  void changed() {
    dirty = true;
    error = null;
    message = null;
    ++revision;
  }
}

/// App-local drafts. Device values are imported only by the explicit button;
/// profile selection, preference loading and saving never issue BLE commands.
class _ServoSpeedProfileSettings extends StatefulWidget {
  const _ServoSpeedProfileSettings({
    required this.controller,
    required this.store,
    this.buttonSpeedsStore,
    required this.active,
    required this.canReadCurrent,
    required this.onReadCurrent,
  });
  final AcServoController controller;
  final ServoSpeedProfilesStore? store;
  final ServoButtonSpeedsStore? buttonSpeedsStore;
  final bool active, canReadCurrent;
  final Future<Map<int, ServoParameterValue>> Function() onReadCurrent;
  @override
  State<_ServoSpeedProfileSettings> createState() =>
      _ServoSpeedProfileSettingsState();
}

class _ServoSpeedProfileSettingsState
    extends State<_ServoSpeedProfileSettings> {
  ServoSpeedPreset _selected = ServoSpeedPreset.rpm33;
  String? _device, _loadError;
  String? _targetLoadError;
  int _deviceRevision = 0;
  bool _loading = false, _saving = false, _capturing = false;
  bool _targetLoading = false, _targetSaving = false;
  final _drafts = {
    for (final preset in ServoSpeedPreset.values) preset: _SpeedProfileDraft(),
  };
  final _saved = <ServoSpeedPreset, ServoSpeedProfile>{};
  final _targetDrafts = {
    for (final preset in ServoSpeedPreset.values) preset: _ButtonSpeedDraft(),
  };
  final _savedTargets = <ServoSpeedPreset, int>{};
  final _metadata = <int, ServoParameterValue>{};
  AcServoController get c => widget.controller;
  _SpeedProfileDraft get draft => _drafts[_selected]!;
  _ButtonSpeedDraft get targetDraft => _targetDrafts[_selected]!;

  @override
  void initState() {
    super.initState();
    c.addListener(_changed);
    _synchronizeDevice();
  }

  @override
  void didUpdateWidget(covariant _ServoSpeedProfileSettings oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != c) {
      oldWidget.controller.removeListener(_changed);
      c.addListener(_changed);
    }
    if (oldWidget.store != widget.store ||
        oldWidget.buttonSpeedsStore != widget.buttonSpeedsStore) {
      _device = null;
    }
    _synchronizeDevice();
  }

  void _synchronizeDevice() {
    final device = c.deviceId;
    if (device.isNotEmpty && device != _device) {
      _device = device;
      ++_deviceRevision;
      _saved.clear();
      _savedTargets.clear();
      _metadata.clear();
      for (final value in _drafts.values) {
        value.load(null);
      }
      for (final value in _targetDrafts.values) {
        value.load(null);
      }
      _loadError = null;
      _loading = widget.store != null;
      _targetLoading = widget.buttonSpeedsStore != null;
      _targetLoadError = null;
      _saving = false;
      _capturing = false;
      _targetSaving = false;
      if (widget.store != null) {
        unawaited(_loadProfiles(device, _deviceRevision));
      }
      if (widget.buttonSpeedsStore != null) {
        unawaited(_loadTargets(device, _deviceRevision));
      }
    }
    if (device == _device && c.connected) {
      for (final index in _speedProfileIndices) {
        final value = c.parameters[index];
        if (value?.valid == true) _metadata[index] = value!;
      }
    }
  }

  Future<void> _loadProfiles(String device, int revision) async {
    try {
      final profiles = await widget.store!.load(device);
      if (!mounted || revision != _deviceRevision) return;
      setState(() {
        _saved.addAll(profiles);
        for (final preset in ServoSpeedPreset.values) {
          if (!_drafts[preset]!.dirty) _drafts[preset]!.load(profiles[preset]);
        }
      });
    } catch (error) {
      if (mounted && revision == _deviceRevision) {
        setState(() => _loadError = '저장값 조회 실패: $error');
      }
    } finally {
      if (mounted && revision == _deviceRevision) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _loadTargets(String device, int revision) async {
    try {
      final targets = await widget.buttonSpeedsStore!.load(device);
      if (!mounted || revision != _deviceRevision) return;
      setState(() {
        _savedTargets.addAll(targets);
        for (final preset in ServoSpeedPreset.values) {
          if (!_targetDrafts[preset]!.dirty) {
            _targetDrafts[preset]!.load(targets[preset]);
          }
        }
      });
    } catch (error) {
      if (mounted && revision == _deviceRevision) {
        setState(() => _targetLoadError = '실제 목표 RPM 조회 실패: $error');
      }
    } finally {
      if (mounted && revision == _deviceRevision) {
        setState(() => _targetLoading = false);
      }
    }
  }

  void _changed() {
    if (!mounted) return;
    _synchronizeDevice();
    setState(() {});
  }

  bool _canEdit(int index) {
    final value = _metadata[index];
    return widget.active &&
        !_loading &&
        !_saving &&
        !_capturing &&
        _device != null &&
        value?.valid == true &&
        (draft.units[index] == null || draft.units[index] == value!.unit);
  }

  Future<void> _capture() async {
    if (!widget.canReadCurrent || _loading || _saving || _capturing) return;
    final revision = _deviceRevision;
    final preset = _selected;
    final target = _drafts[preset]!;
    final draftRevision = target.revision;
    setState(() {
      _capturing = true;
      target.error = null;
      target.message = null;
    });
    try {
      final parameters = await widget.onReadCurrent();
      if (!mounted || revision != _deviceRevision) return;
      final profile = ServoSpeedProfile.fromParameters(
        preset: preset,
        parameters: parameters,
      );
      if (draftRevision != target.revision) return;
      setState(() {
        for (final index in _speedProfileIndices) {
          _metadata[index] = parameters[index]!;
        }
        target.load(profile);
        target.dirty = true;
        target.message = '${preset.label} 입력에 현재값을 가져왔습니다. 저장하면 다음 재생에 사용합니다.';
      });
    } catch (error) {
      if (mounted && revision == _deviceRevision) {
        setState(() => target.error = '현재값 가져오기 실패: $error');
      }
    } finally {
      if (mounted && revision == _deviceRevision) {
        setState(() => _capturing = false);
      }
    }
  }

  Future<void> _save() async {
    if (_loading || _saving || _capturing || _device == null) return;
    final preset = _selected;
    final target = draft;
    final device = _device!;
    final revision = _deviceRevision;
    ServoSpeedProfile profile;
    try {
      final values = <int, ServoSpeedProfileValue>{};
      for (final index in _speedProfileIndices) {
        final metadata = _metadata[index];
        if (metadata?.valid != true ||
            (target.units[index] != null &&
                target.units[index] != metadata!.unit)) {
          throw const FormatException('장치 현재값을 조회해 단위와 범위를 확인하세요.');
        }
        values[index] = ServoSpeedProfileValue(
          raw: parseServoParameterInput(
            metadata!,
            target.inputs[index]!.text,
            integralDisabled: index == 0x2102 && target.integralDisabled,
          ),
          unit: metadata.unit,
        );
      }
      profile = ServoSpeedProfile(preset: preset, values: values);
      profile.validateAgainst(_metadata);
    } catch (error) {
      setState(() => target.error = '저장하지 않음: $error');
      return;
    }
    setState(() {
      _saving = true;
      target.error = null;
    });
    try {
      await widget.store!.save(device, profile);
      if (!mounted || revision != _deviceRevision) return;
      setState(() {
        _saved[preset] = profile;
        target.load(profile);
        target.message =
            '${preset.label} 튜닝값을 앱에 저장했습니다. 수동 모드에서 해당 속도로 재생할 때 적용합니다.';
      });
    } catch (error) {
      if (mounted && revision == _deviceRevision) {
        setState(() => target.error = '저장 실패: $error');
      }
    } finally {
      if (mounted && revision == _deviceRevision) {
        setState(() => _saving = false);
      }
    }
  }

  Future<void> _remove() async {
    if (_device == null || _saving || _capturing) return;
    final revision = _deviceRevision;
    final preset = _selected;
    final target = draft;
    setState(() => _saving = true);
    try {
      await widget.store!.remove(_device!, preset);
      if (!mounted || revision != _deviceRevision) return;
      setState(() {
        _saved.remove(preset);
        target.load(null);
        target.message = '${preset.label} 저장값을 해제했습니다. 장치 현재값을 사용합니다.';
      });
    } catch (error) {
      if (mounted && revision == _deviceRevision) {
        setState(() => target.error = '저장 해제 실패: $error');
      }
    } finally {
      if (mounted && revision == _deviceRevision) {
        setState(() => _saving = false);
      }
    }
  }

  bool get _canEditTarget =>
      widget.active && _device != null && !_targetLoading && !_targetSaving;

  String _nativeTargetLabel(ServoSpeedPreset preset) =>
      preset == ServoSpeedPreset.rpm33 ? '33⅓ RPM' : '45 RPM';

  Future<void> _saveTarget() async {
    if (!_canEditTarget || _targetLoadError != null) return;
    final device = _device!;
    final preset = _selected;
    final target = targetDraft;
    final deviceRevision = _deviceRevision;
    final draftRevision = target.revision;
    int microRpm;
    try {
      microRpm = parseServoButtonRpm(target.input.text);
    } catch (error) {
      setState(() => target.error = '저장하지 않음: $error');
      return;
    }
    setState(() {
      _targetSaving = true;
      target.error = null;
      target.message = null;
    });
    try {
      await widget.buttonSpeedsStore!.save(device, preset, microRpm);
      if (!mounted || deviceRevision != _deviceRevision) return;
      setState(() {
        _savedTargets[preset] = microRpm;
        if (target.revision == draftRevision) target.load(microRpm);
        target.message =
            '${preset.label} 버튼의 실제 목표를 ${formatServoButtonRpm(microRpm)} RPM으로 저장했습니다. 다음 버튼 요청부터 사용합니다.';
      });
    } catch (error) {
      if (mounted && deviceRevision == _deviceRevision) {
        setState(() => target.error = '실제 목표 RPM 저장 실패: $error');
      }
    } finally {
      if (mounted && deviceRevision == _deviceRevision) {
        setState(() => _targetSaving = false);
      }
    }
  }

  Future<void> _resetTarget() async {
    if (!_canEditTarget || _targetLoadError != null) return;
    final device = _device!;
    final preset = _selected;
    final target = targetDraft;
    final revision = _deviceRevision;
    setState(() {
      _targetSaving = true;
      target.error = null;
      target.message = null;
    });
    try {
      await widget.buttonSpeedsStore!.remove(device, preset);
      if (!mounted || revision != _deviceRevision) return;
      setState(() {
        _savedTargets.remove(preset);
        target.load(null);
        target.message =
            '${preset.label} 버튼이 기본 ${_nativeTargetLabel(preset)}를 사용하도록 저장했습니다.';
      });
    } catch (error) {
      if (mounted && revision == _deviceRevision) {
        setState(() => target.error = '기본값 저장 실패: $error');
      }
    } finally {
      if (mounted && revision == _deviceRevision) {
        setState(() => _targetSaving = false);
      }
    }
  }

  Widget _targetEditor() {
    final saved = _savedTargets[_selected];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          '버튼 실제 목표 RPM',
          style: TextStyle(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        Text(
          _device == null
              ? '저장 목표: 장치 연결 후 확인'
              : _targetLoading
              ? '저장 목표를 불러오는 중…'
              : _targetLoadError != null
              ? '저장 목표 확인 실패'
              : saved == null
              ? '저장 목표: 기본 ${_nativeTargetLabel(_selected)}'
              : '저장 목표: ${formatServoButtonRpm(saved)} RPM',
          key: const ValueKey('servo-button-target-saved'),
        ),
        const Text(
          '선택한 RPM 버튼이 보낼 출력축 목표 속도입니다. 튜닝값과 별도로 저장하며 저장만으로 속도를 변경하지 않습니다.',
        ),
        if (_device == null)
          const Text('장치에 한 번 연결하면 해당 장치의 버튼 속도를 설정할 수 있습니다.'),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('servo-button-target-value'),
          controller: targetDraft.input,
          enabled: _canEditTarget,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: '실제 목표 RPM (출력축)',
            hintText: _selected == ServoSpeedPreset.rpm33
                ? '예: 33.34'
                : '예: 45.2',
            border: const OutlineInputBorder(),
          ),
          onChanged: (_) => setState(targetDraft.changed),
        ),
        const SizedBox(height: 6),
        const Text(
          '0보다 큰 RPM을 소수점 이하 최대 6자리로 입력합니다. 회전 방향은 앱 기본 방향을 유지하며, 실제 장치의 속도 한도는 재생 전에 확인합니다.',
        ),
        if (_targetLoading) const Text('버튼 목표 속도를 불러오는 중…'),
        if (targetDraft.dirty)
          const Text(
            '목표 RPM 변경 · 미저장',
            key: ValueKey('servo-button-target-dirty'),
          ),
        if (_targetLoadError != null)
          Text(
            _targetLoadError!,
            key: const ValueKey('servo-button-target-load-error'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (targetDraft.error != null)
          Text(
            targetDraft.error!,
            key: const ValueKey('servo-button-target-error'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (targetDraft.message != null)
          Text(
            targetDraft.message!,
            key: const ValueKey('servo-button-target-message'),
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ElevatedButton.icon(
              key: const ValueKey('servo-button-target-save'),
              onPressed: _canEditTarget && _targetLoadError == null
                  ? _saveTarget
                  : null,
              icon: const Icon(Icons.save_outlined),
              label: Text(_targetSaving ? '저장 중…' : '목표 RPM 저장'),
            ),
            OutlinedButton(
              key: const ValueKey('servo-button-target-reset'),
              onPressed: _canEditTarget && _targetLoadError == null
                  ? _resetTarget
                  : null,
              child: Text('기본 ${_nativeTargetLabel(_selected)} 사용'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _editor(int index) {
    final metadata = _metadata[index];
    final value = _saved[_selected]?.values[index];
    final canEdit = _canEdit(index);
    final key = 'servo-profile-${index.toRadixString(16)}';
    final unitMismatch =
        metadata != null &&
        draft.units[index] != null &&
        draft.units[index] != metadata.unit;
    int? filterCode, filterHz;
    if (index == 0x2103 && metadata?.unit == 4 && !unitMismatch) {
      try {
        filterCode = parseServoParameterInput(
          metadata!,
          draft.inputs[index]!.text,
        );
        filterHz = servoVelocityFilterCutoffHz(filterCode);
      } on FormatException {
        // Invalid or unmapped drafts have no trustworthy frequency preview.
      }
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(ServoParameterDefinition.byIndex(index).label),
          Text(
            value == null
                ? '저장값: 미설정'
                : '저장값: ${_profileSavedText(value, index)}',
            key: ValueKey('$key-saved'),
          ),
          Text(
            c.parameters[index]?.valid == true
                ? '장치 최근 조회값: ${c.parameters[index]!.formattedValue}'
                : '장치 최근 조회값: 미조회',
            key: ValueKey('$key-device'),
          ),
          if (metadata != null)
            Text(
              '최근 조회 범위: ${metadata.format(metadata.min)} ~ ${metadata.format(metadata.max)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          const SizedBox(height: 8),
          TextField(
            key: ValueKey('$key-value'),
            controller: draft.inputs[index],
            enabled: canEdit && !(index == 0x2102 && draft.integralDisabled),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) =>
                setState(() => draft.changed(index, metadata!.unit)),
            decoration: InputDecoration(
              labelText: metadata == null
                  ? '현재값 조회 후 입력'
                  : servoParameterInputUnit(metadata),
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
          if (index == 0x2102)
            CheckboxListTile(
              key: const ValueKey('servo-profile-integral-disabled'),
              contentPadding: EdgeInsets.zero,
              title: const Text('적분 비활성화'),
              value: draft.integralDisabled,
              onChanged: canEdit && metadata?.unit == 3
                  ? (value) => setState(() {
                      draft.integralDisabled = value ?? false;
                      draft.changed(index, metadata!.unit);
                    })
                  : null,
            ),
          if (index == 0x2103)
            const Text('속도 검출 필터는 코드로 저장합니다. 장치 적용 전에 단위·범위를 다시 확인합니다.'),
          if (filterHz != null)
            Text(
              '입력 코드 $filterCode → $filterHz Hz (매뉴얼 기준)',
              key: const ValueKey('servo-profile-filter-frequency'),
            ),
          if (unitMismatch)
            const Text('저장된 단위와 장치 조회 단위가 다릅니다. 현재값을 다시 가져오세요.'),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mode = servoTuningMode(c.parameters[0x2002]);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.buttonSpeedsStore == null ? '속도별 수동 튜닝' : '버튼별 목표 속도 / 튜닝',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            SegmentedButton<ServoSpeedPreset>(
              key: const ValueKey('servo-speed-profile-selector'),
              showSelectedIcon: false,
              segments: [
                for (final preset in ServoSpeedPreset.values)
                  ButtonSegment(value: preset, label: Text(preset.label)),
              ],
              selected: {_selected},
              onSelectionChanged:
                  _loading || _saving || _targetLoading || _targetSaving
                  ? null
                  : (selection) {
                      if (selection.isNotEmpty) {
                        setState(() => _selected = selection.first);
                      }
                    },
            ),
            if (widget.buttonSpeedsStore != null) ...[
              const SizedBox(height: 12),
              _targetEditor(),
              if (widget.store != null) const Divider(height: 32),
            ],
            if (widget.store != null) ...[
              const SizedBox(height: 10),
              Text(
                '${_selected.label}: ${_saved.containsKey(_selected) ? "앱 저장값 있음" : "미설정 · 장치 현재값 사용"}',
                key: const ValueKey('servo-profile-saved-state'),
              ),
              const Text(
                '각 속도의 게인·적분 시간·필터를 앱에 따로 저장합니다. 저장만으로 장치값을 변경하지 않습니다.',
              ),
              const Text(
                '수동 모드에서 해당 RPM 버튼을 누르면 저장값을 확인·적용한 뒤 재생합니다. 운전 중 다른 속도 설정을 적용할 때는 정지 후 전환합니다.',
              ),
              if (mode == ServoTuningMode.automatic)
                const Text(
                  '자동 튜닝에서는 드라이브가 게인·필터를 조정합니다. 저장된 수동 튜닝값은 적용하지 않습니다.',
                ),
              if (_device == null) const Text('장치에 한 번 연결하면 속도별 저장값을 불러옵니다.'),
              if (_loading) const Text('속도별 저장값을 불러오는 중…'),
              if (_loadError != null)
                Text(
                  _loadError!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              const SizedBox(height: 12),
              for (final index in _speedProfileIndices) _editor(index),
              if (draft.dirty)
                const Text('입력 변경 · 미저장', key: ValueKey('servo-profile-dirty')),
              if (draft.message != null)
                Text(
                  draft.message!,
                  key: const ValueKey('servo-profile-message'),
                ),
              if (draft.error != null)
                Text(
                  draft.error!,
                  key: const ValueKey('servo-profile-error'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: const ValueKey('servo-profile-import'),
                    onPressed:
                        widget.canReadCurrent &&
                            !_loading &&
                            !_saving &&
                            !_capturing
                        ? _capture
                        : null,
                    icon: const Icon(Icons.download),
                    label: Text(_capturing ? '현재값 조회 중…' : '현재값 가져오기'),
                  ),
                  ElevatedButton.icon(
                    key: const ValueKey('servo-profile-save'),
                    onPressed: _speedProfileIndices.every(_canEdit)
                        ? _save
                        : null,
                    icon: const Icon(Icons.save_outlined),
                    label: Text(_saving ? '저장 중…' : '선택 속도 저장'),
                  ),
                  TextButton(
                    key: const ValueKey('servo-profile-clear'),
                    onPressed:
                        _saved.containsKey(_selected) &&
                            !_loading &&
                            !_saving &&
                            !_capturing
                        ? _remove
                        : null,
                    child: const Text('저장값 해제'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    c.removeListener(_changed);
    for (final draft in _drafts.values) {
      draft.dispose();
    }
    for (final draft in _targetDrafts.values) {
      draft.input.dispose();
    }
    super.dispose();
  }
}

class _ServoParameterEditor extends StatefulWidget {
  const _ServoParameterEditor({
    super.key,
    required this.definition,
    this.label,
    required this.value,
    required this.supported,
    required this.canRead,
    required this.canWrite,
    required this.unavailableReason,
    required this.onApply,
    required this.onRead,
  });

  final ServoParameterDefinition definition;
  final String? label;
  final ServoParameterValue? value;
  final bool supported, canRead, canWrite;
  final String unavailableReason;
  final Future<ServoParameterValue> Function(int raw) onApply;
  final Future<ServoParameterValue> Function() onRead;

  @override
  State<_ServoParameterEditor> createState() => _ServoParameterEditorState();
}

class _ServoParameterEditorState extends State<_ServoParameterEditor> {
  final _input = TextEditingController();
  bool _dirty = false, _integralDisabled = false;
  bool _pending = false, _reading = false;
  String? _error, _status;
  ServoParameterValue? _verified;
  int get index => widget.definition.index;
  String get keyPrefix => 'servo-param-${index.toRadixString(16)}';
  String _format(ServoParameterValue value, int raw) =>
      index == 0x2103 && value.unit == 4 ? '코드 $raw' : value.format(raw);

  @override
  void initState() {
    super.initState();
    _load(widget.value);
  }

  @override
  void didUpdateWidget(covariant _ServoParameterEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    final current = widget.value;
    if (!_pending &&
        _verified != null &&
        (current?.valid != true ||
            current?.value != _verified!.value ||
            current?.unit != _verified!.unit)) {
      _status = _changedReadback(current);
      _verified = null;
    }
    if (!_dirty && !identical(oldWidget.value, widget.value)) {
      _load(widget.value);
    }
  }

  String _changedReadback(ServoParameterValue? current) =>
      current?.valid == true
      ? '장치값 변경: 적용 확인값 ${_format(_verified!, _verified!.value)} → 조회 ${_format(current!, current.value)}'
      : '장치값 확인 필요 · 마지막 적용 확인값 ${_format(_verified!, _verified!.value)}';

  void _draftChanged() {
    _dirty = true;
    _error = null;
    _status = null;
  }

  void _load(ServoParameterValue? value) {
    _input.text = value == null ? '' : servoParameterInputText(value);
    _integralDisabled =
        index == 0x2102 && value?.unit == 3 && value?.value == 10000;
    _error = null;
  }

  Future<void> _apply() async {
    if (_pending) return;
    final value = widget.value;
    if (!widget.canWrite || value == null || !value.valid) {
      setState(() => _error = '미적용: ${widget.unavailableReason}');
      return;
    }
    int raw;
    try {
      raw = parseServoParameterInput(
        value,
        _input.text,
        integralDisabled: _integralDisabled,
      );
    } catch (error) {
      setState(() => _error = error.toString());
      return;
    }
    setState(() {
      _pending = true;
      _reading = false;
      _error = null;
      _status = '적용 중 · 장치 재조회 대기';
      _verified = null;
    });
    try {
      final updated = await widget.onApply(raw);
      if (!mounted) return;
      if (!updated.valid || updated.value != raw) {
        throw StateError(
          '요청 ${_format(value, raw)} → 장치 ${updated.valid ? _format(updated, updated.value) : "조회값 무효"}',
        );
      }
      setState(() {
        _dirty = false;
        _load(updated);
        _verified = updated;
        _status =
            '적용 확인: 요청 ${_format(value, raw)} → 장치 ${_format(updated, updated.value)}';
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _status = null;
          _error = error is _TuningRequestNotSent
              ? '미적용: ${error.reason}'
              : '적용 미확인: $error';
        });
      }
    } finally {
      if (mounted) setState(() => _pending = false);
    }
  }

  Future<void> _read() async {
    if (_pending) return;
    if (!widget.canRead) {
      setState(() => _error = '미조회: ${widget.unavailableReason}');
      return;
    }
    setState(() {
      _pending = true;
      _reading = true;
      _error = null;
      _status = '장치 현재값 조회 중…';
    });
    try {
      final updated = await widget.onRead();
      if (!mounted) return;
      if (!updated.valid) throw StateError('장치 조회값이 유효하지 않습니다.');
      setState(() {
        final changed =
            _verified != null &&
            (updated.value != _verified!.value ||
                updated.unit != _verified!.unit);
        _status = changed
            ? _changedReadback(updated)
            : '조회 확인: 장치 ${_format(updated, updated.value)}${_dirty ? " · 입력값은 미적용" : ""}';
        if (changed) _verified = null;
        if (!_dirty) _load(updated);
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _status = null;
          _verified = null;
          _error = '조회 미확인: $error';
        });
      }
    } finally {
      if (mounted) setState(() => _pending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final value = widget.value;
    final valid = value?.valid == true;
    final canWrite = widget.canWrite && valid && !_pending;
    int? currentCutoff, draftCutoff, draftCode;
    if (index == 0x2103 && value?.unit == 4 && valid) {
      currentCutoff = servoVelocityFilterCutoffHz(value!.value);
      if (_dirty) {
        try {
          draftCode = parseServoParameterInput(value, _input.text);
          draftCutoff = servoVelocityFilterCutoffHz(draftCode);
        } on FormatException {
          // An invalid draft has no trustworthy cutoff preview.
        }
      }
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.label ?? widget.definition.label),
          const SizedBox(height: 4),
          Text(
            key: ValueKey('$keyPrefix-current'),
            !widget.supported
                ? '장치 미지원'
                : !valid
                ? '미조회'
                : '현재값: ${value!.formattedValue}',
          ),
          if (valid && widget.supported)
            Text(
              '허용 범위: ${value!.format(value.min)} ~ ${value.format(value.max)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  key: ValueKey('$keyPrefix-value'),
                  controller: _input,
                  enabled: canWrite && !_integralDisabled,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (_) => setState(() {
                    _draftChanged();
                  }),
                  decoration: InputDecoration(
                    labelText: value == null
                        ? widget.definition.unitLabel
                        : servoParameterInputUnit(value),
                    hintText: valid ? null : '미조회',
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                key: ValueKey('$keyPrefix-apply'),
                onPressed: canWrite ? _apply : null,
                child: Text(_pending && !_reading ? '적용 중…' : '적용'),
              ),
            ],
          ),
          if (index == 0x2102)
            CheckboxListTile(
              key: const ValueKey('servo-integral-disabled'),
              contentPadding: EdgeInsets.zero,
              title: const Text('적분 비활성화'),
              value: _integralDisabled,
              onChanged: canWrite && value?.unit == 3
                  ? (disabled) => setState(() {
                      _integralDisabled = disabled ?? false;
                      _draftChanged();
                    })
                  : null,
            ),
          if (currentCutoff != null)
            Text('현재 코드 ${value!.value} → $currentCutoff Hz (매뉴얼 기준)'),
          if (draftCutoff != null)
            Text('입력 코드 $draftCode → $draftCutoff Hz · 미적용'),
          if (index == 0x2103)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('속도 검출 필터는 비선형 코드입니다. 주파수는 매뉴얼에 있는 코드만 표시합니다.'),
            ),
          if (_dirty)
            Text('입력 변경 · 미적용', key: ValueKey('$keyPrefix-draft-status')),
          if (_status != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(_status!, key: ValueKey('$keyPrefix-status')),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _error!,
                key: ValueKey('$keyPrefix-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                key: ValueKey('$keyPrefix-read'),
                onPressed: widget.canRead && !_pending ? _read : null,
                child: Text(_pending && _reading ? '조회 중…' : '현재값 조회'),
              ),
              TextButton(
                key: ValueKey('$keyPrefix-reset'),
                onPressed: _dirty && !_pending
                    ? () => setState(() {
                        _dirty = false;
                        _load(widget.value);
                        _status = '입력 취소 · 장치 조회값으로 복원';
                      })
                    : null,
                child: const Text('입력 취소'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }
}
