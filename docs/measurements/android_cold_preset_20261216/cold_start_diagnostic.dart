import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:GMTTurnTableBLE/ac_servo_controller.dart';
import 'package:GMTTurnTableBLE/ac_servo_fault_panel.dart';
import 'package:GMTTurnTableBLE/ac_servo_protocol.dart';
import 'package:GMTTurnTableBLE/ble_adapter.dart';
import 'package:GMTTurnTableBLE/ble_permissions.dart';

String hex(List<int> v) => v.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
void record(String type, [Map<String, Object?> data = const {}]) => debugPrint(
  'COLD_DIAG ${jsonEncode({'time': DateTime.now().toIso8601String(), 'type': type, ...data})}',
);

// Read-only drive/journal diagnostics. Only ownership and stored-state queries
// are permitted; the entire command is checked before ANY fragment is sent.
class DiagnosticTransport implements ServoTransport, ServoCommandPacketTransport {
  DiagnosticTransport(this.delegate);
  final BluetoothServoTransport delegate;
  final assembler = ServoReassembler();
  final packets = <List<int>>[];
  @override String get deviceName => delegate.deviceName;
  @override String get deviceId => delegate.deviceId;
  @override int get maxCommandPacketLength => delegate.maxCommandPacketLength;
  @override Stream<List<int>> get results => delegate.results.map((packet) {
    record('result_fragment', {'raw': hex(packet)});
    return packet;
  });
  @override Stream<void> get disconnections => delegate.disconnections;
  @override Future<void> open() async {
    await delegate.open();
    record('transport', {'mtu': delegate.device.mtuNow, 'packet_capacity': maxCommandPacketLength});
  }
  @override Future<List<int>> readInfo() async {
    final v = await delegate.readInfo(); record('info', {'raw': hex(v)}); return v;
  }
  @override Future<List<int>> readStatus() async {
    final v = await delegate.readStatus(); record('status', {'raw': hex(v)}); return v;
  }
  @override Future<void> subscribeResults() => delegate.subscribeResults();
  @override Future<void> prepareStatusReads() => delegate.prepareStatusReads();
  @override Future<void> close() => delegate.close();
  @override Future<void> writeCommand(List<int> packet) async {
    packets.add(List<int>.of(packet));
    final raw = assembler.add(packet);
    if (raw == null) return;
    final completePackets = List<List<int>>.of(packets);
    packets.clear();
    final command = ServoMessage.decode(raw);
    if (![1, 2, 0x51, 0x56].contains(command.opcode) || command.payload.isNotEmpty) {
      throw StateError('Denied opcode/payload ${command.opcode}');
    }
    record('command', {'opcode': command.opcode, 'request': command.requestId, 'raw': hex(raw)});
    for (final item in completePackets) {
      await delegate.writeCommand(item);
    }
  }
}

void main() => runApp(const MaterialApp(home: Probe()));
class Probe extends StatefulWidget {
  const Probe({super.key});
  @override State<Probe> createState() => _ProbeState();
}
class _ProbeState extends State<Probe> {
  final controller = AcServoController(automaticFaultRecovery: false, automaticStopInitialization: false, pollStatus: false);
  String report = 'INFO/STATUS 및 저장된 장애 기록 조회 중';
  @override void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => run());
  }
  Future<void> run() async {
    record('begin');
    try {
      final permissions = await BlePermissions().check();
      if (!permissions.granted) throw StateError(permissions.message);
      if (await readBleAdapterState() != BluetoothAdapterState.on) throw StateError('Bluetooth off');
      await controller.connectTransport(DiagnosticTransport(BluetoothServoTransport(BluetoothDevice.fromId('44:BD:8D:D0:9D:2A'))));
      if (controller.info?.supportsPreparation == true) await controller.refreshPreparationStatus();
      if (controller.info?.supportsSameBootResynchronization == true) await controller.refreshSameBootStatus();
      report = servoFaultDiagnosticReport(controller);
      if (controller.token != BigInt.zero) await controller.release();
    } catch (e) {
      report = 'probe_error: $e\n${servoFaultDiagnosticReport(controller)}';
      record('error', {'error': '$e'});
    } finally {
      record('report', {'report': report});
      await controller.disconnect();
      record('end');
      if (mounted) setState(() {});
    }
  }
  @override void dispose() { controller.dispose(); super.dispose(); }
  @override Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('구동 없이 장애 기록 조회')), body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: Text(report)));
}
