# 최초 정지: 서보 활성화 후0RPM·STOP

2026-12-17. 사용자가 정지 준비에도 서보 활성화를 요구함을 명확히 했다. 앞서 작성한 OPEN_OFF만 사용하는 경로를 다음과 같이 수정했다. 이 문서가 이전 미초기화 정지 준비 문서보다 우선한다.

## 실행 순서

미초기화 UNINIT0·다른 작업 없음·미확정 요청 없음·bit14 지원일 때 새 STATUS를 확인하고 실행한다.

1. 기존 자동 준비 경로로 초기화0x10, 모드3·PDO 확인/조건부 전환, PREPARE_OFF0x55를 완료하고 READY·DONE·정상 transport를 확인한다.
2. OPEN_OFF0x12로 목표0 세션을 열고 새 STATUS에서 같은 세션·유효 WKC3·CW0·목표0·오류0·Switch On Disabled를 확인한다.
3. SERVO_ON0x20을1회 보낸다. 최종 ENABLED6·같은 세션 및 새 STATUS의 Operation Enabled·CW0x000F·목표0·오류0·유효 WKC3를 확인한다.
4. SET_SPEED0x21에4바이트 LE 정수0을 실제 전송한다. 최종 ENABLED6·같은 세션, 요청 출력축 micro-RPM0·모터 milli-RPM0·목표raw0 응답과 새 활성화 상태/목표0 피드백을 확인한다.
5. STOP0x23으로 정상 정지→Servo OFF→INIT/원복→DONE을 수행한다. 새 READY/evidence15 및 PREP_STATUS의 DONE·정상 transport를 확인한다. 완료 후 활성화를 유지하지 않는다.

START0x22나 비영 속도를 보내지 않는다. 기존 게인·필터·관성·가감속·부하 타입·감속비 설정도 유지한다. 이미 모드3/PDO 일치이면 관련 설정 쓰기를 생략한다.

## 실패와 우선 정지

- 운전 중·다른 작업 취소 중 또는 기존 IDLE/READY/OP 세션의 정지는 직접 STOP 우선 경로다. 정지 요청으로 불필요하게 새 활성화를 시작하지 않는다.
- ACTIVE·quarantine·사용 슬롯·frame fault·미확정 요청을 우회하지 않는다. 초기화/PREPARE_OFF 시도 제한도 유지한다.
- OPEN_OFF 완료 뒤 활성화·0RPM 단계가 거부되거나 ATT 쓰기/응답/피드백 검증에 실패하면 추가 활성화·속도 재전송을 하지 않고 STOP 종료를 시도한다.
- 종료 성공과 앞 단계 실패를 구분한다. STOP이 성공해도 활성화/0RPM 실패는 오류로 표시하며 ATT 실패의 원 명령·미확정 요청도 보존한다.
- 연결·boot 변경으로 기존 요청을 다른 세션에 이어서 전송하지 않는다. 이전 최초 GATT_UNLIKELY14의 정확한 P4 거부 원인을 확정했다는 의미는 아니다.

## 검증

- 전체759개 테스트 통과. 이전751개에서 활성화/0RPM의 장치 오류·ATT 오류4종, 활성화 피드백 이상3종,0RPM 응답의 비영 목표raw1종을 추가했다.
- 기존 최초 정지 화면 시험도 실제 SERVO_ON→SET_SPEED0→STOP 전송 및 후속 사용자 RPM 재생을 검증하도록 수정했다.
- 수정 Dart3개 파일 정적 분석 이상 없음. 일반 lib/main.dart APK 빌드 exit0.
- 실제 BLE 서보 활성화·0RPM·STOP 및 물리적 정지는 이 자동 시험에 포함되지 않는다.

APK: build/ac_servo_cold_stop_servo_enable.apk. 소스·시험 로그·해시·설치 상태는 measurements/android_cold_stop_servo_enable_20261217/에 보존한다.

APK SHA256: `C84B570702A819DB724380B97D33A0BAFA298A2754C8CD13E8386189DFA58EF1`.

사용자가 정지 상태에서 USB 연결 복구를 확인한 뒤 단말 H03124D1F00327에 덮어쓰기 설치가 Success로 완료됐다. 일반 MainActivity 실행만 확인하며, 이 작업에서 실제 BLE 연결·초기화·서보 활성화·0RPM·STOP을 실행하지 않았다.
