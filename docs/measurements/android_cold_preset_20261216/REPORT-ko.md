# 전원 재인가 후 33⅓RPM START COMM13 — Android 수정 및 P4 인계

작성일: 2026-12-16 KST. 현재 장치 조회는 INFO·STATUS, 저장된 PREP_STATUS·동일 boot 기록 조회에 한정했다. INITIALIZE·RECOVER·인수/복원·Fault Reset·설정 쓰기·START·STOP·업로드·전원 재인가는 실행하지 않았다. Android 진단 APK 설치와 조회용 CLAIM/RELEASE는 수행했다.

## 확인된 현상과 범위

사용자는 전체 전원 재인가 후 연결하여 33.3RPM 버튼을 눌렀다. 화면의 최종 응답은 `START 0x22 / request3 / ERROR / COMM13`, 상태는 FAULT·종료 증거0·피드백 무효였다. 이후 사용자가 **모터·출력축 정지 및 이상 없음**을 확인했다. 이 확인은 이번 33.3RPM 실패 이후의 현장 확인이며 이전 5RPM 시험의 별도 확인을 대신하지 않는다.

Android 소스에서 기본 화면 RPM 버튼은 `startProductPreset → startPreset`으로 연결되며, 기존 경로는 새 `0x10·0x52–55` 준비 절차 없이 START를 전송한다. 명시적 준비 패널을 거친 기존 5RPM 시험과 정상 사용 버튼의 경로가 달랐다. 이 차이는 앱 수정 대상이다.

실제 최초 실패가 START라는 점은 새 P4 실패 기록에서도 확인했다. **COMM13의 펌웨어 내부 최초 실패 조건은 이 응답으로 확정할 수 없다.** 전원 인가 지연, 모드, PDO 또는 하위 통신 중 어느 단계에서 실패했는지 추측하지 않는다. START 내부 오류를 명시적 `INITIALIZE 요청 실패`로 바꾸어 기록하지 않는다. 원래 앱의 명령별 GATT 전송 로그는 확보하지 못했으며, 원래 요청1·2의 내용을 요청 번호만으로 복원하지 않는다.

## 15:55 읽기 전용 장치 증거

| 항목 | 새 조회 결과 |
|---|---|
| BLE 장치 | `44:BD:8D:D0:9D:2A` |
| INFO | protocol2.3, features `0x7FFF`, 최대 논리 메시지220, 실제 MTU256 |
| P4 boot | `235049039587696055` |
| STATUS | FAULT10, evidence0, session0, feedback_us0, age `0xFFFFFFFF` |
| 피드백 | CW/SW/error/WKC 모두0이나 무효 값. 현재 드라이브 알람과 실제 속도는 미확인 |
| PREP_STATUS | **ACTIVE39411 / phase17**, quarantine1 |
| transport | valid1, SOEM1, 내부 owner0, seed1, raw frame fault0, effective frame fault0 |
| 슬롯 | 사용0, bitmap0 |
| 최초 실패 | 관찰됨, `0x22 / request3 / COMM13`. stage/detail valid0 → 하위 단계 unknown |
| 마지막 복구 실패 | 미관찰. 성공 또는 복구 가능을 뜻하지 않음 |
| 동일 boot 저장 기록 | stage0, 종료 근거 valid0, 실패 세션0, generation0, 인수 시도0, proof0, 새 AL/SDO 관찰0개 |

현재는 과거 ACTIVE34335/phase28/슬롯10 사례와 다르다. 이번 **phase17·quarantine1**을 과거 phase28의 슬롯 종료 인수 경로로 처리하지 않는다. 빈 슬롯과 frame fault0만으로 quarantine을 해제하거나 DONE을 합성하지 않는다. INFO는 실행 이미지 버전/해시를 제공하지 않으므로 정확한 탑재 바이너리 SHA256은 미확인이다.

INFO·STATUS·0x51·0x56은 순차 조회이며 하나의 원자적 snapshot이 아니다. 0x56은 저장된 기록을 반환한다. 슬롯0·seed1 등 transport 진단도 실제 드라이브 AL/SDO 최신 측정의 대체 증거가 아니다.

진단 중 실제 명령은 CLAIM `0x01`, PREP_STATUS `0x51`, 저장된 동일 boot 기록 조회 `0x56`, RELEASE `0x02` 각각1회였다. RELEASE 최종 응답의 owner0/token0을 확인한 뒤 BLE를 종료했다. 구동·복구·설정 명령은 전송 경계에서 금지했다.

## Android 수정 방향

현대 펌웨어(bit14)의 정상 제품 재생 버튼에 준비 절차를 연결한다. 연결만으로 준비·구동하지 않는다.

1. 원래 사용자 재생 요청, 연결·boot·STOP 세대를 유지한다. FAULT 또는 ACTIVE는 별도 명시적 복구가 필요하며 재생 경로에서 자동 복구하지 않는다.
2. UNINIT에서 새 DONE 및 보호 조건을 확인한 뒤 명시적 초기화1회와 최종 결과를 검사한다. IDLE에서는 필요한 모드/PDO 준비를 확인한다.
3. 모드 독립 조회에서 현재8일 때만 기대값08로 PV3 전환하고3/3을 독립 확인한다. 이미3이면 쓰지 않는다.
4. PDO 조회가 검증된 LEGACY일 때만 승인된 기존20SDO 전환 후 독립 조회한다. 이미 일치하면 쓰지 않는다. 알 수 없는 매핑·부분 적용·보호 거부는 중단한다.
5. PREPARE_OFF 최종 READY·DONE·보호/슬롯 정상까지 확인한 뒤 원래 요청한33⅓RPM 음수 지령 START를1회 전송한다. 이미 유효한 READY는 불필요하게 다시 초기화하거나 PREPARE_OFF하지 않는다.
6. 어떤 단계든 실패·결과 미확정·STOP·연결/boot 변경이면 후속 START를 취소한다. 게인·필터·관성·튜닝 모드·감속비 기본값 덮어쓰기를 추가하지 않는다.

계측 ARM 완료 뒤에도 새 STATUS의 READY/evidence7·동일 boot/제어권을 확인한다. START/ARM의 각 ATT 패킷 전송 직전에도 STOP 세대를 검사한다. 첫 패킷도 보내지 않았다면 취소하고, ATT 전송을 시작한 요청은 미확정 상태를 보존한다. 이전 계측 ARM의 미확정은 같은 boot의 후속 실제 STOP 종료 증거로만 분리 처리하며, 이 예외로 START 미확정을 지우지 않는다.

최종 응답 대기 초기값은 모드 조회/전환30초, PDO60초, PREPARE_OFF90초로 명세에 맞췄다. 오류 응답의 부가 진단 형식이 잘못돼도 최초 opcode/status는 보존하고 부가 파싱 오류를 별도로 기록한다.

앱 변경은 현재 ACTIVE39411을 종료한 증거가 아니다. 수정 APK의 실제 추가 구동 검증도 이번 단계에서 수행하지 않는다.

## P4 담당자에게 전달할 요청

**현재 ACTIVE39411/phase17 및 quarantine1의 안전한 종료 절차를 현재 탑재 소스 기준으로 검토해 주세요.** Android는 실패 START를 반복하지 않고 보호를 유지했습니다.

- boot `235049039587696055` 및 generation39411에 결속된 저널 원본/CRC, 최초 START request3의 하위 단계·시리얼 로그를 보존해 주세요. binary 응답에는 하위 단계가 없습니다. 과거 오류를 현재 값으로 채우지 말아 주세요.
- START 내부 초기화/준비가 phase17에서 실패하여 quarantine으로 남는 생성 경로와 실제 원복 의무를 확인해 주세요. 미완료 의무가 있는 상태에서 모드/PDO 변경으로 우회하지 말아 주세요.
- 현재 지원된 종료 경로의 전제조건을 소스와 대조하고, quarantine 때문에 기존 INITIALIZE/RECOVER가 거부되는 경우 가능한 정비 절차와 필요한 API/추가 증거를 구분해 제안해 주세요. 무조건 `0x50/0x10` 재시도 또는 phase28 전용 인수/냉간 재시작 전용은 하지 말아 주세요.
- 저널 보존 및 필요한 원복을 마친 실제 INIT·DONE·정상 transport와 새 STATUS를 확인한 경우에만 정상화로 보고해 주세요. 자동 Servo ON·옛속도 복원·Fault Reset·사용자 설정 기본값 복원은 요청하지 않습니다.
- 현재 이미 발생한 FAULT의 정상화와, Android 수정 후 새 냉간 재생 흐름의 검증을 별도로 보고해 주세요. 실기 변경·재시작이 필요한 절차는 먼저 구체적인 범위와 보존할 증거를 전달해 주세요.

## 보존 자료

원시 GATT 수신/송신, 독립 해석 JSON 및 진단 소스는 `measurements/android_cold_preset_20261216/`에 보존한다. 긴 화면용 진단 문자열은 logcat에서 잘렸으므로 완전한 원시 응답을 기준으로 해석했다. 원시 INFO·STATUS·0x51·0x56 및 RELEASE 최종 응답은 로그에 보존되어 있다.

## 수정·검증·설치 결과

- 제품 재생 경로 수정 및 준비 중 STOP/상태·제어권 변경/최초 오류 보존 회귀를 포함한 전체 테스트 **567개 통과**. 테스트는 합성 BLE 경계의 단위·위젯 시험이며 실물 구동 증명이 아니다.
- 변경한 Dart 파일7개 정적 분석 통과. 일반 진입점 `lib/main.dart` APK 빌드 성공, Flutter 종료 코드0.
- 태블릿 `H03124D1F00327`에 일반 앱 덮어쓰기 설치 성공. `MainActivity`가 최상위 실행 중이며 새 프로세스 시작 로그에서 AndroidRuntime 오류는 관찰되지 않았다. 화면 트리 조회는 실패해 실제 화면 레이아웃 확인으로 보고하지 않는다.
- 설치 파일: `build/ac_servo_cold_play_fixed.apk`. SHA256: `87FDABA40975DB6D4106E601C6E1423A6E135E985582EFC8B95FBFAB453E5F4A`.
- 진단 자동 실행 앱은 일반 앱으로 교체했다. 설치 후 BLE에 다시 연결하거나 RPM 버튼을 누르지 않았다. **현재 ACTIVE39411 복구 및 수정 앱의 실제 새 START·STOP 시험은 미실시**다.

현장 정상화는 위 P4 요청의 실제 미완료 세션 종료 증거가 먼저 필요하다. 이번 Android 변경이나 테스트 통과를 장치 복구 성공으로 보고하지 않는다.
