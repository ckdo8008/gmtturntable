# E-DFAS01E 리셋 후 P4 상태 재동기화 확인 요청

작성일: 2026-12-15. 이전 ACTIVE33519 진단과 구분되는 새 boot의 관찰이다. 사용자는 AC서보 드라이브가 소프트 리셋되었다고 확인했다. 이 앱 작업에서는 드라이브 리셋·Fault Reset·구동·설정 쓰기를 수행하지 않았다.

**2026-12-16 후속 확인:** 76바이트는 정상 bit9 확장이다. 기본24+진단16+실패 이력24에 공통 prefix12가 붙는다. 정확한 계약과 ACTIVE34335/phase28·슬롯10의 해석은 [후속 계약](reference/p4_reset_resync_contract_2026-12-16.md)에 반영했다. 아래의 「정의 미제공」은 최초 관찰 당시의 상황이다. 현재 차단 원인은 P4 미완료 종료·transport 의무이며 캐시0x5441을 현재 알람으로 단정하지 않는다. [P4 후속 작업 요청](ac_servo_active34335_resync_request_2026-12-16.md)을 함께 전달한다.

## 현재 관찰

일시적인 진단 앱으로 자동 복구를 비활성화하고 INFO/STATUS를 조회했다. 이어 명세에 있는 bit8의 PREP_STATUS(0x51)를 CLAIM 후 조회했다. RECOVER(0x50), MODE_PV, 매핑 변경, PREPARE_OFF 및 Servo ON은 실행하지 않았다.

| 항목 | 관찰값 |
|---|---|
| 장치 | 44:BD:8D:D0:9D:2A |
| INFO | protocol2.3, features0x000007FF |
| boot | `7970414508562534212` |
| control session | `2083350925017227236` |
| STATUS | FAULT10, owner0, token0, evidence0 |
| feedback_us / age_us | `0` / 4294967295 |
| CW / SW / drive_error / WKC | 0x0000 / 0x06B8 / 0x5441 / 3 |
| target_raw / velocity_raw / position_raw | 0 / -1063159 / -88108360 |
| CLAIM | request1, kind2, status0, token3 |
| PREP_STATUS | request2, kind2, status0, payload76 bytes |

velocity_raw를 포함한 입력값은 유효한 최신 PDO 표본이 아니다. 리셋 전 캐시일 수 있으므로 현재 실제 속도나 현재 입력 상태로 취급하지 않는다.

PREP_STATUS payload 원문(이번 실기에서 수신한 논리 payload):

```text
0a010000e41f22d4a08ce91c01000000011c00001f86000000000000000000000000010101010100000001010100040000010000000000000000000000000000000000000000000000000000
```

기존 bit8 문서는 payload36 bytes를 정의한다. 이번 payload는76 bytes이고 bit9/bit10도 광고되지만 해당 정의는 제공되지 않았다. 추가 영역을 추측해 복구 허용이나 성공 판정에 사용하지 않는다.

임시 진단 스크립트의 RELEASE 대기에는 token0 변경을 허용하지 않은 스크립트 측 대조 오류가 있어 timeout이 기록됐다. 이 로그만으로 장치의 RELEASE 실패를 판단하지 않는다. 진단 연결은 해제했으며, 제품 코드의 RELEASE 대조는 이 임시 스크립트와 달리 token0을 허용한다.

## 제조사 문서와 P4 API의 구분

사용자가 현재 드라이브를 E-DFAS01E로 지정했다. [E-DFAS EtherCAT User Manual Ver1.0](https://in.misumi-ec.com/pdf/E-DFASxxE-User%20Manual_1610_wm.pdf)의 표8.2(p.152)는 0x5441을 Er570 강제 알람 입력으로 정의한다. p.177은 원인 제거 후 6040h bit7, AF_ACL 또는 A-CLR을 통한 알람 클리어와 통신 알람의 ESC Error Acknowledge 절차를 설명한다.

이것은 EtherCAT 마스터에서 수행하는 드라이브 동작이다. Android의 BLE 명령이나 P4 INFO.features의 정의가 아니다. 기존 BLE WRITE는 제한된 튜닝 객체만 지원하므로 0x6040을 임의로 추가하여 전송하지 않는다. 0x1011 공장값 복원을 리셋이나 재동기화로 사용하지 않는다.

## P4 펌웨어에서 필요한 확인

1. 드라이브 리셋 후 603F/6041 및 필요한 AL 상태를 새로 읽어 현재 알람과 리셋 전 캐시를 구분해 달라. 각 값의 유효성·시각·출처를 표시해야 한다. 현재 WKC3이라는 저장값만으로 최신 PDO 수신을 증명할 수 없다.
2. features bit9/bit10 및 현재 76바이트 PREP_STATUS 응답의 정확한 계약을 제공해 달라. schema, 길이, 기존24바이트 영역과의 호환성, 추가 유효성 및 실패 사유를 명시해야 한다.
3. 드라이브가 실제 정상 복귀했다면 P4의 FAULT·종료 의무·통신/소유권 상태를 기존 보호 조건으로 재검증하고, 지원되는 재동기화 API와 최종 응답을 제공해 달라.
4. 알람 클리어가 필요하면 원인 해제 확인·명령/목표0 유지·6040 Fault Reset 및 새6041/603F 검증을 P4에서 처리해야 한다. BLE opcode와 요청/응답, 지원 비트, 단일 시도 및 timeout 계약이 필요하다. 매핑·게인·관성·필터 값을 기본값으로 덮어쓰지 않으며 복구 후 Servo OFF를 유지한다.

## 앱 측 수정

드라이브 알람은 구체적인 원인으로 표시하고, 무효 피드백이면 마지막으로 보고된 값임을 명시한다. 새 STATUS가 정상 IDLE/READY·OFF/INIT/DONE·CW0·목표0·알람 없음으로 확인되면 대기 표시를 해제한다. 실제 RECOVER 성공을 합성하거나 시도 기록을 초기화하지 않는다.

이 수정은 앱의 대기 표시 고착을 해결한다. P4가 계속 FAULT와 무효 캐시를 보고하는 상태 자체를 앱이 정상으로 위장하지 않는다.
