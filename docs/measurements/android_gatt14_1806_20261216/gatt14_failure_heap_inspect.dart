import 'dart:convert';
import 'dart:io';
import 'package:vm_service/vm_service.dart';
import 'package:vm_service/vm_service_io.dart';

Future<void> main() async {
  final service = await vmServiceConnectUri('ws://127.0.0.1:9164/EipG-Iuiu_c=/ws');
  final records=<Map<String,Object?>>[];
  try {
    final vm=await service.getVM();
    for(final iso in vm.isolates ?? <IsolateRef>[]){
      final classes=await service.getClassList(iso.id!);
      for(final c in (classes.classes ?? <ClassRef>[]).where((c)=>c.name=='ServoCommandWriteFailure'||c.name=='ServoUnmatchedCommandError')){
        final all=await service.getInstances(iso.id!,c.id!,32);
        for(final ref in all.instances ?? <ObjRef>[]){
          final o=await service.getObject(iso.id!,ref.id!) as Instance;
          final out=<String,Object?>{'class':c.name,'observed_at':DateTime.now().toIso8601String(),'source':'read-only debugger heap inspection; record may belong to a prior connection'};
          for(final f in o.fields ?? <BoundField>[]){
            final v=f.value;
            if(v is! InstanceRef)continue;
            if(v.kind=='Null'){out[f.decl!.name!]=null;continue;}
            if(v.valueAsString!=null){
              final full=await service.getObject(iso.id!,v.id!,offset:0,count:65536);
              out[f.decl!.name!]=full is Instance ? full.valueAsString : v.valueAsString;
            } else {
              final formatted=await service.invoke(iso.id!,v.id!,'toString',[]);
              out[f.decl!.name!]=formatted is InstanceRef ? formatted.valueAsString : formatted.json;
            }
          }
          records.add(out);
        }
      }
    }
    await File('build/gatt14_1806_heap_failures.json').writeAsString(jsonEncode(records),encoding:utf8);
    print('Preserved ${records.length} cached diagnostic objects; no BLE operations');
  } finally {await service.dispose();}
}
