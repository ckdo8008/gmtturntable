# 미초기화 상태의 정지 자동 준비

2026-12-17. 사용자 요청에 따라 Android 정지 경로를 수정했다. P4 펌웨어 변경이나 실제 장치 초기화·구동 시험 결과는 아니다.

## 변경한 동작

다른 작업이 없고 저장된 상태가 UNINIT0이며 bit14 조건부 초기화를 지원하면, 정지 버튼이 새 STATUS를 읽는다. 새 상태도 UNINIT이면 재생에 사용하던 자동 비구동 준비를 재사용한다.

1. 현재 BLE 권한 및 새 PREP_STATUS의 DONE·보호 조건을 확인한다.
2. INITIALIZE0x10을1회 요청하고 새 IDLE/evidence7·DONE을 검증한다.
3. 모드3 및 PDO를 조회·검증한다. 기존 재생 경로와 동일하게 모드8 또는 확인된 legacy 매핑만 조건부 전환하며, 이미 맞으면 쓰기를 생략한다.
4. PREPARE_OFF0x55의 READY·모드/PDO·INIT/DONE을 검증한다. 게인·필터·관성·가감속·부하 타입·감속비는 변경하지 않는다.
5. OPEN_OFF0x12로 목표속도0인 비구동 OP 세션을 연다. 새 STATUS의 같은 세션·BLE 권한·유효 피드백·WKC3·CW0·목표raw0·오류0·Switch On Disabled를 확인한다.
6. 기존 STOP0x23을1회 요청한다. 새 READY/evidence15와 PREP_STATUS DONE·정상 transport를 검증한다.

SET_SPEED0x21의0RPM은 ENABLED/RUNNING에서만 허용된다. 따라서 이 경로는 Servo ON0x20이나 START0x22를 보내지 않고, OPEN_OFF의 실제0속도 출력과 새 피드백을 사용한다. 새로운 opcode나 임의 Controlword/SDO 쓰기는 추가하지 않았다.

## 우선 정지와 실패 처리

- 운전 중·기존 OP 세션·IDLE/READY/FAULT 또는 다른 작업 취소 중의 정지는 기존 직접 STOP 경로를 유지한다. 캐시 UNINIT 이후 새 STATUS가 RUNNING이면 초기화하지 않고 직접 STOP한다.
- 다른 준비/재생이 진행 중이면 정지가 기존 요청의 미전송 단계를 취소한다. 정지를 위해 새로운 초기화·OP 세션을 열지 않는다.
- ACTIVE·quarantine·사용 슬롯·raw frame fault·미확정 요청은 자동 초기화를 차단한다. RECOVER/Fault Reset을 대신 실행하지 않는다.
- 초기화 실패·미확정 및 PREPARE_OFF의 기존 시도 제한을 유지한다. 재접속·새 요청으로 자동 반복하지 않는다.
- OPEN_OFF가 완료됐으나0RPM 피드백 검증에 실패하면 세션을 남겨 두지 않고 STOP 종료를 시도한다. 종료가 확인돼도0RPM 검증 실패를 별도 오류로 알린다.
- STOP 실패는 STOP의 실제 실패로 보존하고 초기화나 OPEN_OFF를 재전송하지 않는다. 연결 변경 시 남은 준비를 중단한다.
- 기존 automaticStopInitialization 옵션은 STOP NOT_READY 수신 후의 구형 대체 초기화 옵션이다. 이번 bit14 UNINIT 사전 준비와 별개이며 제품 화면의 해당 구형 옵션은 false를 유지한다.

## 검증 및 적용 상태

- 전체 자동 테스트751개 통과. 기존729개에 컨트롤러21개와 실제 화면/패킷 경계 시험1개를 추가했다.
- 수정 Dart3개 파일 정적 분석 이상 없음.
- 일반 진입점 lib/main.dart APK 빌드 성공, exit0.
- 화면 시험에서 최초 정지 → 자동 준비·0출력 OP → STOP 성공 → 재준비 중복 없이 사용자 RPM 재생을 확인했다. 실제 모터 시험은 아니다.
- 보호 차단, 초기화 실패의 반복 방지, 운전 상태 재확인, STOP 실패 보존, 초기화 중 단절,0RPM 피드백 이상6종 및 기존 우선 STOP 회귀를 확인했다.
- 단말 H03124D1F00327은 확인 시 ADB offline이었다. 새 APK 설치·실제 BLE 명령·실물 정지/재생 시험은 미실시다. 이전 설치본의 동작이 이 수정의 실기 검증이 되지는 않는다.

APK: build/ac_servo_cold_stop_preparation.apk. 해시 및 소스/시험 로그는 measurements/android_cold_stop_preparation_20261217/에 보존한다.

APK SHA256: `7BC0753B0064DD47C75B77AE3ADA5F66E49FD6A6ACAE2E9B858BC19A8121A747`.

기준 계약: [통합 BLE 명세](reference/android_ble_v0_5_9_2026-12-16.md)의 명령표 및 OPEN_OFF·정상 종료 절. 과거 GATT_UNLIKELY14의 정확한 P4 거부 원인은 이번 수정으로 확정하지 않았다.
