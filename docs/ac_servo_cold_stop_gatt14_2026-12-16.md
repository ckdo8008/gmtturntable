# 전원 재인가·연결 직후 STOP의 GATT14 진단

2026-12-16 KST. Android 앱의 최초 연결 직후 정지 오류와, 이후 사용자가 재연결하여 수행한 재생·정지를 분리한다. 이번 조사에서 개발자가 BLE 명령·초기화·복구·구동·재시작을 실행하지 않았다. ADB 로그와 앱 디버거의 캐시 필드를 읽었으며, 디버거에서 호출한 `servoFaultDiagnosticReport()`는 캐시 문자열만 구성하고 BLE I/O를 하지 않는다.

## 관찰한 사실

- 사용자 화면: CONNECTED, 미초기화/UNINIT, BLE 제어권, 명령 결과 미확정, `FlutterBluePlusException | writeCharacteristic | android-code: 14 | GATT_UNLIKELY`.
- 원래 앱 프로세스15624의 단말 로그에17:45:15.798 및17:45:20.574, COMMAND 특성1002의 GATT_UNLIKELY14가 기록되어 있다. 이 로그에는 해당 논리 opcode/request/fragment 내용이 없다.
- Android ATT/GATT14는 장치 프로토콜의 COMM13 또는 STOP_UNKNOWN14와 다른 오류 영역이다. 숫자14를 `servoErrorLabel()`로 해석하지 않는다.
- 앱 STOP 경로는 필요한 CLAIM을 마친 뒤 STOP0x23을 보낸다. BLE owner 표시는 CLAIM 성공과 일치할 수 있으나 화면만으로 최초 오류가 CLAIM인지 STOP인지 확정하지 못한다.
- 사용자는 이후 연결을 끊고 재연결하여33.3RPM으로 동작시킨 뒤 정지했다고 회신했다.
- 조사 중 원래 프로세스가 종료되어 새 프로세스16700이 관찰됐다. 최초 미확정 요청의 원래 boot/token/opcode/request를 복원하지 못했다. 새 CLAIM은 이전 결과 캐시를 초기화할 수 있으므로, 개발자가 원래 명령을 새 연결에서 조회한 것처럼 표현하지 않는다.

이후 앱 캐시에는 정상 STOP0x23/request23/kind2/status0 및 READY4/evidence15가 관찰되었다. 별도17:53 캐시 관찰은 boot `8083822865178287434`, READY4/evidence0x000F, DONE41334/phase13, quarantine0/frame fault0이다. 이때 마지막 일반 결과는 사용자 후속 조작의 PDO 조회0x54/request31/OK로 바뀌어 있었다. 각 관찰은 서로 다른 시점이며 원자적 snapshot이 아니다.

보존한17:53:04 캐시 출력의 세대는41319이고, 41334는17:53:23 선택 필드 확인 시 도구 출력에 남은 값이다. 일반 앱 교체 전 마지막17:59 캐시 전체 파일에는 READY4/evidence15, DONE42203이 있다. 중간 사용자 조작과 변화가 있었으므로 다른 시점의 세대를 혼합하지 않는다. 초기 stdout 기반 캐시 출력의 일부 한글 인코딩이 손상돼 이후에는 Dart에서 UTF-8 파일로 직접 저장했다. 숫자 필드와 최종 UTF-8 기록을 구분해 보존한다.

해당 READY에서 PDO feedback age는 무효였다. 이 값을 현재 속도·알람 측정으로 사용하지 않는다. 사용자 후속 재생·정지 성공과 앱의 종료 증거는 최초 GATT14의 원인이 밝혀졌다는 뜻이 아니다. 기존 ACTIVE39411 사례와 새 boot의 현재 관찰도 혼합하지 않는다. INFO2.3/features0x7FFF만으로 정확한 실행 이미지 버전·SHA256은 확정하지 않는다.

## 앱에서 보완하는 범위

전송 인코딩 오류 또는 특정 펌웨어 거부 조건은 현재 증거로 확인하지 못했다. 전송 간격 변경·무조건 재연결·자동 재전송 같은 추정 수정은 하지 않는다.

1. 실제 `writeCommand` 실패 시 opcode/request/boot/token/기록 시각, 패킷 번호·총 개수·길이·설정 상한·fragment offset/total과 원래 예외를 불변 진단 기록으로 보존한다.
2. STOP 버튼을 눌렀어도 CLAIM 쓰기가 실패했다면 CLAIM 실패로 표시한다. 미초기화 상태에서도 미확정 요청과 진단 복사를 제공한다.
3. 유효하게 해석됐으나 pending 요청에 일치하지 않는 현재 boot의 ERROR를 별도 참고 기록으로 남긴다. opcode0/request0 등을 정상 최종 결과로 매칭하거나 요청 미확정을 해제하지 않는다.
4. 원래 명령의 결과를 QUERY_RESULT로 조회하더라도 최초 쓰기 실패를 유지한다. 결과 조회 자체의 쓰기 실패는 별도로 기록하고 원래 요청을 덮지 않는다.
5. 실제로 매칭된 최종 완료가 먼저 도착한 뒤 ATT 쓰기 확인이 실패하면 실제 최종 응답과 두 증거를 구분한다. 늦은 ATT 오류로 이미 확인한 정지 결과를 다시 미확정으로 만들지 않는다.

기존 예외 형식, CLAIM·STOP 동작, 프레임·MTU 정책을 유지한다. STOP/START 재전송, NOT_READY 후 자동 INITIALIZE, FAULT Reset 또는 오류 성공 처리는 추가하지 않는다. 새 진단 기능은 이번 최초 GATT14의 원인을 해결했다고 주장하는 수정이 아니다.

## P4 담당자 확인 요청

기존 소스와 보존 로그로 아래 항목을 확인해 주세요. 이 요청만으로 새 장치 조작을 실행하지 마세요.

- 전원 재인가 후 UNINIT에서 CLAIM→STOP0x23이 들어오면 어떤 사전 조건과 실행 경로로 처리하는지 설명해 주세요. 상태·제어권·token/boot·요청 순서·busy·COMMAND 재조립 중 무엇이 ATT Unlikely를 반환할 수 있는지 실제 반환 지점을 확인해 주세요.
- 논리적인 NOT_READY11/STATE7/OWNER 거부라면 opcode/request/boot/token에 매칭되는 ERROR 최종 응답을 제공하는지 확인해 주세요. ATT 오류와 함께 나가는 opcode0/request0 오류는 어떤 경우이며 왜 원래 요청에 결속되지 않는지 밝혀 주세요.
- 첫 CLAIM과 STOP의 ATT 수신 시각, 패킷 길이/offset/total, 논리 opcode/request, 수신 boot/token과 거부 단계/하위 rc를 함께 기록할 수 있도록 해 주세요. 과거 로그에 없던 최초 값을 재구성하지 마세요.
- 초기 연결·제어권 반환 처리 중 일시적 ATT 거부가 가능한지 확인해 주세요. 재연결 후 사용자의 정상 재생·정지 성공만으로 원인을 특정하지 말아 주세요.
- 미초기화 STOP의 정상 정책을 명시해 주세요. 실제 정지·종료 증거가 없다면 정지 성공을 합성하지 않되, 앱이 해석 가능한 요청별 최종 결과를 받도록 해야 합니다.

현재까지는 별도 firmware COMM13·phase17/quarantine 발생이나 현재 FAULT를 이번 GATT14로 확인한 것이 아니다. 최초 실패를 재현하는 실기는 별도 범위이며 이번 조사에서 수행하지 않는다.

## 검증·설치 결과

- 전체 자동 테스트 **583개 통과**. 신규 진단 경계10개 및 위젯6개를 포함한다. CLAIM/STOP 구분, 정상/실패 QUERY 뒤 원래 오류 보존, 미매칭 ERROR 비매칭 유지, MTU23/충분한 MTU의 패킷 정보, 실제 최종 응답과 늦은 ATT 오류의 구분을 검증했다.
- 수정 Dart 파일5개 정적 분석 이상 없음. 일반 `lib/main.dart` APK 빌드 exit0.
- 일반 앱 APK `build/ac_servo_stop_diagnostics.apk` SHA256: `A146DF3C175EF3BEC711AE73B70617E436060D551ED736FA7D998882F6233F7E`.
- 단말 `H03124D1F00327` 덮어쓰기 설치 성공. 일반 MainActivity 최상위 실행을 확인했고, 새 앱으로 BLE 재연결·STOP·START를 실행하지 않았다. 설치 과정에서 기존 앱 연결은 종료됐다.
- 새 코드를 사용한 최초 연결 STOP 오류의 실제 재현·원인 확정은 미실시다. 재연결 후33.3RPM 재생·정지는 사용자가 수행한 이전 일반 앱 세션의 결과이며, 이번 새 APK의 실기 시험으로 집계하지 않는다.

모의 시험·진단 표시 개선을 실제 최초 오류의 원인 규명 또는 재현 성공으로 보고하지 않는다. 원시 단말 로그, 앱 캐시 기록과 진단 소스·검증 로그는 `measurements/android_cold_stop_20261216/`에 보존한다.

## 후속 로그: 18:06:52의 GATT14

사용자가 새 프로세스17198의 Android 로그를 제공했다. 이번에는 장치 재연결·새 CLAIM·명령 재전송·앱 설치 없이, 단말 로그와 현재 앱 캐시만 보존했다.

| 시각 | 단말 로그에서 확인한 사건 |
|---|---|
|18:06:49.404|MTU512 요청|
|18:06:49.652|실제 MTU256/status0|
|18:06:49.709|서비스 탐색 완료/status0|
|18:06:50 전후|1003 등록 true,1004 false,1005 true 호출. 이 호출 로그만으로 원격 CCCD 쓰기 ACK까지 증명하지 않음|
|18:06:52.622|COMMAND1002 쓰기 callback의 GATT_UNLIKELY14|
|18:07:24 이후|같은 앱 프로세스에서 별도 재연결 관찰|

이 로그에는 실패한 논리 opcode/request·ATT value·길이·fragment 내용이 없다. 현재 앱 인코딩의 빈 CLAIM/STOP은 충분한 MTU에서 ATT40바이트로 용량253바이트 이내다. 하지만 실제 실패 패킷은 확보하지 못했으므로 이 계산으로 펌웨어 파싱·권한·queue·반환 분기의 정상 여부를 단정하지 않는다. MTU 요청512와 실제256의 차이는 성공한 협상 결과이며 그 자체가 오류는 아니다.

이후 캐시에서는 boot `8083822865178287434`, token4, START0x22/request4/kind2/OK, RUNNING7/evidence0x10 및 음수 목표값을 관찰했다. DONE42338은 START 전 저장된 준비 조회이며 운전 중 세션의 종료 증거로 쓰지 않는다. 첫 오류 연결의 진단 객체는 재연결 과정에서 초기화돼 현재 캐시와 읽기 전용 heap 조회에서 회수하지 못했다. 현재 운전을 개발자가 정지·재시작하거나 앱을 교체하지 않았다.

이번 로그로 FIRST/LENGTH/BUSY/owner/token/queue/명령 실행 단계 중 어느 조건이 실패했는지 아직 확정할 수 없다. 후행 ApkAssets 정리 경고를 GATT14의 원인으로 판단할 근거도 없다.

P4 담당자는 **현재 탑재 소스의 COMMAND1002 쓰기 callback에서 ATT0x0E로 귀결되는 모든 반환 지점**을 파일·행·조건·원래 rc와 함께 제시하고18:06:52.622와 대조해 주세요. 추후 후보 trace에는 connection/협상 MTU/ATT 길이, fragment message_id/flags/offset/total, 파싱 성공 뒤의 boot/opcode/request, token·owner 검사, queue 접수 및 최종 ATT 반환을 결속해 기록해 주세요. 파싱하지 못한 값은 unknown으로 둡니다. 동반 ERROR1003의 opcode/request와 송신·ACK 결과도 별도로 확인해 주세요. 지연 삽입·20바이트 강제 fallback·자동 재시도를 원인 확인 없이 해결책으로 적용하지 마세요.

이 후속 원본과 캐시는 `measurements/android_gatt14_1806_20261216/`에 보존한다. 이번 추가 작업은 기록·분석이며 실제 거부 원인을 수정한 펌웨어 작업이 아니다.
