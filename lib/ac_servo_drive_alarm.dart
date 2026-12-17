/// Manufacturer E-DFAS EtherCAT manual, table 8.2: Er570 / 603F=0x5441.
/// A latched alarm does not establish the input's current electrical state.
String? servoDriveAlarmLabel(int code) => switch (code) {
  0x5441 => 'Er570 · 강제 알람 입력',
  _ => null,
};

String? servoDriveAlarmAction(int code) => switch (code) {
  0x5441 => '외부 정지 입력과 배선을 확인하고, 입력이 정상으로 돌아온 뒤 드라이브의 공식 알람 클리어 절차가 필요합니다.',
  _ => null,
};
