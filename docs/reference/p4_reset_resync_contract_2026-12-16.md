# P4 리셋 후 재동기화 보고 및 bit9 응답 계약

등록일: 2026-12-16. 사용자가 대화에 제공한 「드라이브 소프트 리셋 후 P4 상태 재동기화 확인」(2026-12-15)의 관찰 결과와 응답 계약을 정리했다. 원문 경로는 `/Users/changu/Documents/ChatGPT/misumi/GMTTurn/T_ETH_Lite_EtherCAT/docs/measurements/reset_resync_20261215/REPORT-ko.md`다. 현재 Windows 작업공간에서 해당 파일이나 P4 소스를 직접 읽은 것은 아니며, 제공된 본문을 개발 근거로 사용한다.

## 실기 결론

- ACTIVE34335 / phase28이며 ACTIVE33519/33523의 phase17과 별개다.
- P4 boot `7970414508562534212`는 직전 v0.5.3 시험과 동일하다. 드라이브 소프트 리셋은 P4 boot 변경을 의미하지 않는다.
- control session은 `2083350925017227236`이다. 이 세션을 생성한 후속 동작은 전문만으로 확정할 수 없다.
- 제공 PREP_STATUS는 quarantine1, effective frame fault1, 사용 슬롯 개수1, bitmap0x00000400으로 **슬롯 번호10**이 남아 있다. SOEM 내부 owner0은 BLE owner와 별개다.
- 2026-12-15 23:58:57 KST의 후속 INFO/STATUS 읽기에서도 FAULT10, owner0/token0/evidence0 및 같은 boot/session을 확인했다. CLAIM·PREP_STATUS를 재실행한 조회가 아니다.
- feedback_us0/age0xFFFFFFFF이므로 SW0x06B8/error0x5441/WKC3 및 속도·위치 raw는 현재 실제 입력으로 사용할 수 없다. 새 AL·603F·6041은 확인되지 않았다.
- 동시 USB 수신 구간의 신규 데이터는0바이트였다. 과거 최초 장애 로그를 회수한 결과가 아니다.

보고 단계에서는 펌웨어 변경·업로드, RECOVER, Fault Reset, AL 전환, SDO 쓰기 및 모터 구동을 수행하지 않았다.

## 지원 비트와 길이

| 비트 | 의미 |
|---|---|
| bit8 / 0x100 | 0x51–0x55 준비 API와0x50 기본 결과 |
| bit9 / 0x200 | 조건 기반 phase17 복구 및0x51 진단 확장 |
| bit10 / 0x400 | INIT phase17 검증 경로. 임의 FAULT 해제·현재 복구 적격·Fault Reset 지원 표시가 아님 |

INFO20·STATUS92는 유지된다. 0x51의 공통 prefix는12바이트다. bit8만 있으면 전용24/payload36, bit9이면 전용64/payload76이다. 공통 wire header28까지 포함한 후자의 논리 전문은104바이트다. **bit9에서도0x50은 전용24/payload36**이다. 실행 전 짧은 오류 응답은 기존 공통 규약을 사용한다.

파싱 전에 전체 헤더의 payload length와 실제 길이, 버전·opcode·request·boot·token·최종 kind를 검사한다. schema1과 해당 명령·기능 비트의 정확한 길이가 일치할 때만 명령별 데이터를 해석한다. 모든 정수는 little-endian이다.

## 기본24바이트

아래 D는 `payload[12:]` 기준이다. 기존 bit8 배치를 유지한다.

| D 오프셋 | 형식 | 의미 |
|---|---|---|
|0 /1|u8/u8|schema1 / 종류(0상태,1복구,2모드,3매핑,4준비)|
|2 /3|u8/u8|stage 또는 모드code / flags|
|4 /5|u8/u8|journal(0EMPTY,1ACTIVE,2DONE,3ERROR) / phase|
|6|u16|TT 결과 코드. 공통 status와 대조|
|8|u32|journal generation|
|12 /13 /14|i8 각각|모드 before/after/display|
|15|u8|mode valid:bit0 before,bit1 after,bit2 display,bit3 write_attempted|
|16 /17|u8/u8|상세 사유 또는 매핑code / 시도 다운로드 수|
|18 /20|u16/u8|실패·불일치 index / subindex|
|21|u8|owner_released. BLE owner와 구분|
|22 /23|u8/u8|quarantine / effective frame fault|

flags:bit0 DONE no-op,bit1 INIT·정상종료 확인,bit3 목표매핑,bit4 legacy 원본,bit5 통신준비,bit6 boot journal lock,bit7 SII fault다. bit2는 미사용이다. valid가 없는 mode0을 실제 모드로 표시하지 않는다. 이 결과는 물리 AL·정지 또는 최신 PDO 표본의 증거가 아니다.

## bit9 transport 진단16바이트

| D 오프셋 | 형식 | 의미 |
|---|---|---|
|24 /25|u8/u8|진단schema1 / valid(1일 때만 아래 필드 해석)|
|26 /27 /28|u8 각각|SOEM 존재 / 관찰 사용 여부 / 관찰 사유|
|29|u8|SOEM 내부 owner|
|30 /31|u8/u8|seed 준비 / raw frame fault latch|
|32|u8|사용 슬롯 **개수**|
|33|u32|사용 슬롯 bitmap.0x400은 슬롯10|
|37|u8|effective frame fault|
|38–39|2 bytes|예약 영역, 의미 추정 금지|

valid0이면 필드가0이어도 unknown이다. 관찰 사유0은 미시도·unknown이며 성공을 뜻하지 않는다. **active_recovery_attempted는 이 응답에 없다.** 관찰 used와 앱의 복구 시도 저장값을 P4 복구 시도 여부로 대체하지 않는다. 응답에 관찰 timestamp가 없으므로 앱 수신 시각과 구분한다.

## 실패 이력24바이트

D40–51은 최초 오류, D52–63은 마지막 복구 실패다. 각12바이트의 상대 배치는 다음과 같다.

| 상대 오프셋 | 형식 | 의미 |
|---|---|---|
|0|u8|기록 상태:0unknown,1관찰,2과거 원인unknown|
|1|u8|stage/detail valid|
|2 /4 /8|u16/u32/u16|opcode / request ID / status|
|10 /11|u8/u8|stage / detail|

timestamp 필드는 없다. 미관찰·과거 원인unknown을 「오류 없음」으로 표시하지 않는다. stage/detail은 유효성 확인 후에만 사용한다.

## 기존 복구 경로의 한계

회신에서 대조한 phase28 복구 조건은 다음과 같다.

```c
!active_recovery_attempted && soem && !boot_journal_locked && !sii_fault &&
!pdo_session_quarantined() && !gmt_frame_seed_ready(&soem->port) &&
soem_slots_empty(&soem->port)
```

제공 snapshot의 quarantine1, seed1, 사용 슬롯1은 이 조건과 불일치한다. active_recovery_attempted가 미제공이므로 실제 최초 short-circuit 조건은 확정하지 않는다. 거부된 phase28 호출도 일회 시도 플래그를 소비할 수 있다.

관찰 진입 역시 빈 슬롯과 frame fault 검사에 막힌다. 해당 관찰 API는 ESC 레지스터 한정이며 SDO603F/6041 읽기 기능이 아니다.0x52–0x55는 정상 엔진/저널 준비를 요구하므로 현재 차단을 우회하는 경로가 아니다.

현재 BLE에 별도 Fault Reset API는 없다. 새 번호를 추측하거나 기존0x50으로 드라이브 Fault Reset을 대체하지 않는다. phase17의 조건 기반 복구 적격성을 현재 문서에 없는 세부 조건으로 추정하지 않는다.
