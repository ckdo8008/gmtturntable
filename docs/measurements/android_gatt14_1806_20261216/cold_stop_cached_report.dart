import 'dart:convert';
import 'dart:io';
import 'package:vm_service/vm_service.dart';
import 'package:vm_service/vm_service_io.dart';

// Debugger inspection only. The sole invoked app function formats cached
// fields; servoFaultDiagnosticReport performs no BLE or device operations.
Future<void> main(List<String> arguments) async {
  final uri = arguments.isEmpty ? 'ws://127.0.0.1:6160/FRQScidGUio=/ws' : arguments[0];
  final output = arguments.length < 2 ? 'build/cold_stop_current_cached_report.json' : arguments[1];
  final service = await vmServiceConnectUri(uri);
  try {
    final vm = await service.getVM();
    for (final iso in vm.isolates ?? <IsolateRef>[]) {
      final isolate = await service.getIsolate(iso.id!);
      final library = (isolate.libraries ?? <LibraryRef>[]).where((l) => l.uri?.endsWith('ac_servo_fault_panel.dart') == true).firstOrNull;
      if (library == null) continue;
      final classes = await service.getClassList(iso.id!);
      for (final c in (classes.classes ?? <ClassRef>[]).where((c) => c.name == 'AcServoController')) {
        final instances = await service.getInstances(iso.id!, c.id!, 16);
        for (final instance in instances.instances ?? <ObjRef>[]) {
          final value = await service.invoke(iso.id!, library.id!, 'servoFaultDiagnosticReport', [instance.id!]);
          final full = value is InstanceRef && value.id != null
              ? await service.getObject(iso.id!, value.id!, offset:0, count:65536)
              : value;
          final record = {'observed_at':DateTime.now().toIso8601String(), 'source':'cached application state through debugger; no GATT reads/commands', 'report':full is Instance ? full.valueAsString : full.json};
          await File(output).writeAsString(jsonEncode(record), encoding:utf8);
          print('Saved cached application report without BLE operations');
        }
      }
    }
  } finally { await service.dispose(); }
}
