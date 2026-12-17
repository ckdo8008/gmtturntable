import 'dart:convert';
import 'package:vm_service/vm_service.dart';
import 'package:vm_service/vm_service_io.dart';

Future<void> main() async {
  final service = await vmServiceConnectUri('ws://127.0.0.1:6160/FRQScidGUio=/ws');
  try {
    final vm = await service.getVM();
    for (final isolate in vm.isolates ?? <IsolateRef>[]) {
      final id = isolate.id!;
      final classes = await service.getClassList(id);
      final matches = (classes.classes ?? <ClassRef>[]).where((c) => c.name == 'AcServoController');
      for (final type in matches) {
        final instances = await service.getInstances(id, type.id!, 16);
        for (final ref in instances.instances ?? <ObjRef>[]) {
          final object = await service.getObject(id, ref.id!) as Instance;
          final fields = object.fields ?? <BoundField>[];
          final out = <String, Object?>{'isolate': id, 'controller_id': ref.id};
          for (final field in fields) {
            final key = field.decl?.name;
            if (!{
              'connected','connecting','stopping','deviceId','token','phase','error',
              '_generation','_nextRequestId','_motionGeneration',
              'info','status','lastResult','unresolvedRequest','initializationResult',
              '_preparationStatus','_sameBootStatus',
            }.contains(key)) continue;
            final value = field.value;
            if (value is! InstanceRef) { out[key!] = '$value'; continue; }
            if (value.valueAsString != null || value.kind == 'Null') {
              out[key!] = value.valueAsString;
              continue;
            }
            final child = await service.getObject(id, value.id!) as Instance;
            final details = <String,Object?>{'class':value.classRef?.name, 'id':value.id};
            for (final f in child.fields ?? <BoundField>[]) {
              final v = f.value;
              if (v is InstanceRef) {
                details[f.decl!.name!] = v.valueAsString ?? {'id':v.id,'class':v.classRef?.name};
              }
            }
            out[key!] = details;
          }
          print(jsonEncode(out));
        }
      }
    }
  } finally { await service.dispose(); }
}

