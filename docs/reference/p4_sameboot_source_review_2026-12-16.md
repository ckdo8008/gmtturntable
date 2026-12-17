# ACTIVE34335 동일 boot 종료·재동기화 소스 검토

작성일: 2026-12-16. **현재 장치 복구 및 신규 API 구현 완료 보고가 아니다.**
이번에는 보존된 v0.5.3 소스의 실제 함수를 호스트에서 검증했다. 장치 연결, 시리얼 열기, BLE 명령, 업로드, Fault Reset, 설정 쓰기 및 구동은 하지 않았다. 기존 보존본을 수정하지 않았다.

## 확인된 결론

현재 공개된 API로는 보고된 동일 boot 상태를 정상 복구할 수 없다. 이는 앱 재시도 횟수나 timeout 문제가 아니다. phase28 복구가 냉간 transport만 받도록 작성되어 있고, 실패한 운전의 transport를 안전하게 인수하는 경로가 없다.

동일 boot의 현재 RAM을 유지하면서 새 코드를 설치하는 지원 경로도 확인되지 않았다. 일반 후보 업로드·실행은 P4 재시작을 수반한다. 따라서 후보를 개발하더라도 그 업로드 후 시험은 **현재 boot의 슬롯10 회수 시험과 동일하지 않다**. 업로드로 원인 증거를 없앤 뒤 같은 boot에서 해결했다고 보고해서는 안 된다.

새 복구 API·capability·opcode는 이번에 구현하거나 광고하지 않았다. 아래 내용은 구현 전 충족해야 할 설계 조건이며 앱에서 전송할 신규 계약이 아니다. 기존0x50 재호출이나 시도 기록 초기화도 해결책이 아니다.

## 증거와 한계

사용자 제공 2026-12-16 00:14:28 앱 관찰:

- boot7970414508562534212 / session2083350925017227236.
- ACTIVE34335 / phase28, quarantine1, seed1, effective frame fault1.
- 내부 owner0, 슬롯 수1, bitmap0x400 → 슬롯 번호10.
- 최초 오류·마지막 복구 실패·active_recovery_attempted는 unknown.
- 현재 드라이브 AL·603F·6041은 unknown. 무효 STATUS 캐시는 새 측정이 아니다.

기존 제공 76바이트 원문과 파싱 결과는 [직전 보존 자료](../reset_resync_20261215/REPORT-ko.md)에 있다. 이번 앱 관찰의 무선 원본 또는 ACTIVE34335의 전체 NVS 원본을 새로 확보한 것은 아니다. phase28이라는 사실만으로 CRC, 복원 이미지, 거래 세부 필드 검증 완료를 주장할 수 없다.

## 실제 코드 경로

기준 경로: `applications/turntable-standalone/v0.5.3-phase17-off-cleanup-rc1/source/idf_firmware/`.

| 위치 | 확인한 동작 | 이번 상태에 대한 의미 |
|---|---|---|
| `main/pdo_journal.h:37` | phase28 = `PDO_ZERO_OP_AND_EXIT_INTENT` | OP 및 종료 의무가 남은 거래. 단순 알람 기록이 아님 |
| `main/pdo_op_soem_candidate.c:148` `poll()` | frame fault 또는 수신 검증 실패 시 반환. 정상 소비 말미에서만 pending을 해제하고 슬롯을 EMPTY로 전환 | 실패 경로에서 슬롯이 남을 수 있음 |
| `main/pdo_op_soem_candidate.c:232` `pdo_op_soem_candidate_run()` | 실패 시 저널 세션 무효화·frame latch 설정. API와 제어 링크 종료. 불확실한 pending 슬롯을 의도적으로 보존하고 candidate_inflight만 반환 | 실행 함수 종료와 슬롯 완료는 별개 |
| `main/pdo_read.c:1553` `pdo_zero_op_session()` | 운전 함수 반환 후 포트 소유권 반환. 성공 조건 미충족 시 quarantine 유지 | 내부 owner0 + 슬롯1 + quarantine1이 가능한 구조 |
| `soem_overrides/nicdrv_gmt.c:134` `gmt_op_port_owner_release()` | owner와 baseline만 정리, 슬롯·fault는 유지 | owner0만으로 TX/RX 종료를 증명하지 못함 |
| `soem_overrides/nicdrv_gmt.c:110` `gmt_recovery_snapshot()` | non-empty 슬롯을 개수·bitmap으로만 보고 | ALLOC/TX/RCVD/COMPLETE 구분 불가 |
| `soem_overrides/nicdrv_gmt.c:535` `ecx_outframe()` | TX 표기 후 mutex 밖에서 송신 호출. ESP_OK는 wire 완료 증거가 아님 | mutex 획득/owner0만으로 송신 호출 종료를 추정하면 안 됨 |
| `soem_overrides/nicdrv_gmt.c:670` RX 콜백 | TX 슬롯만 수용하며 frame fault이면 응답 거부 | 늦은 프레임이나 기다림만으로 자동 정상화되지 않음 |
| `main/turntable_engine.inc:65` phase28 RECOVER | 미시도·정상 boot/EEPROM·quarantine 해제·seed 미설정·빈 슬롯 요구 | 보고된 quarantine1·seed1·슬롯1이 각각 거부 사유. 미관찰 flag 때문에 최초 평가 실패 분기는 확정 불가 |
| `main/active_recovery_platform.inc:75` `pdo_active_recover()` | quarantine/frame fault/비어 있지 않은 transport/owner 획득 실패 거부 | BLE 상위 검사만 바꿔도 하위 transport는 여전히 차단 |

위는 가능한 코드 경로의 확인이다. ACTIVE34335가 어느 poll/timeout 분기에서 처음 실패했는지는 원래 로그 없이 확정하지 않았다. 슬롯10의 요청 식별자, 소유 session, TX/RX 시각 및 종료 기록은 현재 응답으로 얻을 수 없다.

## 실행한 호스트 검증

`python3 docs/measurements/sameboot_active34335_20261216/verify_source.py`

기존 소스에서 snapshot·owner release 함수와 phase28 진입식을 그대로 추출하여 clang, AddressSanitizer, UndefinedBehaviorSanitizer로 실행했다. 장치 함수는 mutex/task 모델만 대체했다.

- 슬롯10이 서로 다른 네 non-empty 상태여도 동일 bitmap/개수가 반환됨.
- 소유권 반환 성공 후에도 슬롯과 frame latch가 남음.
- 소유권 충돌 및 mutex timeout에서 슬롯을 회수하지 않음.
- 보고된 상태는 미관찰 세 flag의 8가지 조합 모두에서 phase28 진입 불가.
- quarantine, seed 준비, non-empty 슬롯이 각각 독립적으로 기존 진입을 차단함.
- snapshot mutex 실패 시 valid0으로 남음.

모두 통과했다. [원본 출력](host-results.log), [재현 소스](verify_source.py), [대조한 소스 해시](source-hashes.json).
이 시험은 기존 차단 동작을 확인한 것이며 신규 재동기화, DMA 정지, 지연 콜백 배제, 실제 드라이브 정지 또는 복구 성공 검증이 아니다.

## 최소 변경 범위와 필수 조건

별도 후보에서 아래 경로가 실제로 연결되어야 한다. 진단 opcode만 추가하고 복구 가능 상태라고 보고해서는 안 된다.

1. 운전 종료 시 소유 세션·epoch·저널 세대와 pending 요청을 보존하고, 명령 큐/제어 링크가 종료됐다는 근거를 인수 컨텍스트에 전달한다. owner0과 별개로 호출 중 TX·대기자·RX 콜백·DMA의 수명 종료를 증명한다.
2. 신규 할당과 송신을 봉쇄한 상태에서 인수한다. TX·ALLOC 또는 수명 불명확한 슬롯은 단순 EMPTY 전환하지 않는다. RCVD/COMPLETE 또한 호출자 참조와 소비 여부가 확인되지 않으면 회수하지 않는다. 검증된 반환 응답만 수용하는 좁은 경로는 가능하나 현재 슬롯10이 해당하는지는 unknown이다.
3. RX epoch와 기존 source token의 단조 증가 관계를 보존한다. 같은 seed의 카운터를 초기화하지 않는다. 콜백 진입 전후 epoch, 오래된 응답·기존 callback 참조를 검증한다. MAC 정지만으로 RX task/callback 종료를 가정하지 않는다.
4. 원래 fault/quarantine 증거를 유지하면서 제한된 복구 권한을 별도로 발급한다. 기존 정상 엔진 검사 때문에 막힌다고 flag를 먼저 일괄 해제하지 않는다. 일반 START/SDO 쓰기/OP 진입은 차단된 상태여야 한다.
5. 새 관찰과 명시적인 복구 동작을 분리한다. AL 읽기는 ESC 관찰, SDO upload는 mailbox 요청 송신을 수반한다. INIT에서 mailbox 설정·PRE-OP 전이가 필요하면 별도 복구 동작으로 기록하고 원복 의무를 추적한다. 이미 검증된 단계의 설정만 사용하며 기본값 덮어쓰기는 금지한다.
6. 새 AL 및 603F/6041/6040/60FF/606C 결과는 객체별 valid·error·출처·P4 관찰 시각·boot/session/epoch를 가진다. 장치 자체 시각이 없으면 invalid로 표시한다. 순차 SDO 결과를 동일 PDO 표본이라고 표시하지 않는다.
7. 실제 알람·정지 조건·장치 식별·저널 CRC 및 before/after 범위를 확인한 뒤 기존 phase28 복원·INIT·완료 검증을 재사용한다. 기존 `active_recovery_run()`의 실패·원복 의무도 인수 컨텍스트에서 보존한다. PRE-OP 임시 변경 후 실패를 전체 성공과 혼동하지 않는다.
8. 재조회·정상 저널 완료·자원 반환을 확인한 후에만 일반 제어 허가를 복구한다. 새로운 STATUS와 OFF·INIT·DONE 근거로 IDLE/READY를 판단한다. READY에서 age invalid인 것만으로 복구 실패로 되돌리지 않는다.

변경 대상은 NIC의 할당/TX/RX/소비 수명 관리, OP 실행 종료 경계, phase28 제한 복구 어댑터, BLE 명령 dispatch/결과 및 해당 시험이다. SOEM/PDO 매핑/NVS 저장 구조 전체를 재설계할 필요는 없다.

## BLE 계약 상태

현재 공식 계약은 그대로다: INFO20, STATUS92, 0x50 payload36, bit8의0x51 payload36, bit9의0x51 payload76. 이번 작업은 새 기능 비트나 명령 번호를 예약하거나 앱에 구현하라고 지시하지 않는다.

새 API를 확정하기 위한 필수 항목:

- 호출 시 기대 boot/session/ACTIVE generation 및 transport epoch 일치 검사.
- 읽기 관찰과 복구 쓰기의 명시적 구분. claim은 transport 인수 증거를 대신하지 않음.
- 요청 수신/실행 중/거부/복구 실패/정상 완료를 별개로 반환.
- 재전송된 동일 요청은 결과 재생만 허용. 같은 ID의 다른 payload는 거부.
- BLE 재접속·새 token·새 request ID가 복구 예산을 초기화하지 않음. 기존0x50의 기록을 삭제하지 않음.
- 전제조건 미충족과 실행 이후 실패를 구분하고, TX 진행/소유권 충돌/epoch 불일치/상태 미관찰/저널 불일치/장치 알람/원복 실패 등을 실제 최초 실패 지점에서 기록.
- timeout은 각 작업의 종료·인수·SDO·원복 시간 상한을 구현·검증한 후 정의. 임의의 숫자나 timeout 확대를 복구로 간주하지 않음.
- 실패 시 새 feedback 유효값이나 DONE/정상 READY를 합성하지 않음.

## 현재 미완료 및 다음 결정

현재 ACTIVE34335의 슬롯10 수명과 전체 복원 의무는 실제로 확인되지 않았다. 새 종료·인수 코드, BLE API 및 펌웨어 바이너리는 아직 없다. 실제 INIT·DONE·OFF·CONSOLE_READY 또는 보호 해제도 확인하지 않았다.

**현재 boot의 실제 증거 보존과 신규 펌웨어 실행은 분리해야 한다.** 새 후보가 필요하더라도 승인 전 업로드하지 않고, 현재 RAM을 소급 복원했다고 주장하지 않는다. 지원 API로 얻을 수 없는 RAM을 읽기 위해 디버거를 연결하는 작업 또한 이번에는 수행하지 않았다. 동일 boot 실기 수락 기준은 새 후보가 실행된 boot에서 장애·종료 증거를 갖추어 별도로 검증해야 하며, 단순 저널 재부팅 복구로 대체할 수 없다.
