# Android BLE 2.2 통합 인터페이스 명세서

> 문서 개정: 2026-12-14 첨부본·저장소 통합본·실제 후보 소스 대조 완료. 적용 대상은 `turntable-standalone-v0.3.0-parameters-rc1`이며 BLE 프로토콜은 2.2다. 펌웨어 업로드 여부를 문서 버전으로 추정하지 말고 연결한 장치의 INFO 기능 비트를 확인한다. 이 문서의 HEX는 합성 예제이며 실기 캡처가 아니다.

## 구현 순서와 문서 탐색

- 연결·프레임: 「GATT와 공통 프레임」 및 「INFO 전체 필드 및 features 비트」
- 운전·소유권: 「START와 STOP」, 「제어 명령별 반환값과 실행 의미」, 「제어·조회 전체 HEX 전문」
- 설정·원복: 「전체 지원 파라미터 8개」부터 「백업·실패 복구 및 Android 표시 정책」까지
- 표시·저장: 「STATUS92바이트 예제와 Kotlin 파싱」 및 「계측 통로 1005 — 20ms 원시 데이터」
- 비동기·장애: 「명령별 권장 timeout 및 비동기 처리」 및 「기존 장애 복구의 Android 연동 범위」

일반 앱의 연결 흐름은 서비스 탐색 → INFO/STATUS 확인 → RESULT indication 구독 완료 → CLAIM → 사용자 명령 → 최종 결과 확인이다. 단순 상태 읽기는 CLAIM 없이 1004를 사용한다. 운전 화면은 START 완료 후 앱 연결이 없어도 운전이 계속된다는 사실을 표시한다. STOP 완료와 제어권 반납은 별도 동작이다.

기존 GATT UUID·조각 전송·요청 ID·토큰·독립 운전 정책은 유지한다. INFO major2/minor2가 이번 START 확장 지원을 나타낸다. 별도 운전 모드나 NVS 설정은 없다.

## GATT와 공통 프레임

UUID 형식은 `c0deXXXX-1d7a-4b2a-9d2f-000000000002`이다. `1000` Primary Service, `1001` INFO read, `1002` 명령 write-with-response, `1003` 결과 indication, `1004` STATUS read/notify, `1005` 계측 통로를 사용한다. 실제 characteristic 속성은 서비스 탐색 결과로 확인한다. UUID만 알고 서비스 탐색을 생략하지 않는다.

모든 다중 바이트 수는 little-endian이다. 명령 본문은 다음 28바이트 헤더와 payload다.

| 오프셋 | 형식 | 의미 |
|---|---|---|
| 0 | u8 | major=2 |
| 1 | u8 | 명령0, 접수1, 완료2, 오류3, 상태4 |
| 2 | u16 | opcode |
| 4 | u32 | request_id: REQUEST는 1~0xFFFFFFFF, 비요청 EVENT는 0 |
| 8 | u64 | INFO boot 식별값 |
| 16 | u64 | CLAIM에서 받은 명령권 token |
| 24 | u16 | payload 길이 |
| 26 | u16 | 명령은0, 응답은 결과 코드 |

조각 헤더는 `<u16 magic=0x5442, u8 version=1, u8 flags, u32 message_id, u16 offset, u16 total>` 12바이트다. flags bit0=첫 조각, bit1=마지막. MTU23에서도 동작하도록 본문 8바이트씩 직렬 write할 수 있다. 전체 메시지는 INFO의 최대값(현재220)을 넘지 않아야 한다. 응답은 조각 offset·total·boot·opcode·request_id를 검증하고 token도 검사한다. 단 CLAIM 성공은 새 token을 취득하고 RELEASE 성공은 token0을 허용한다. 계측 EVENT는 token0이며 별도 규칙을 따른다. Kotlin에서는 u64를 부호 없는 값 또는 원본 8바이트로 보관한다.

결과 payload의 공통 첫12바이트는 state(u8), owner(u8), evidence(u16), session(u64)이다. 모터 피드백 age가 UINT32_MAX이면 이전 값일 뿐 현재 측정값으로 표시하지 않는다. 연결 성공·쓰기 성공·ACCEPTED는 구동 성공이 아니다.

## START와 STOP

| 명령 | payload | 사용 조건 및 완료 |
|---|---|---|
| CLAIM 0x01 | 없음, 최초 token0 | 기존 USB/명령 소유권과 충돌하지 않으면 새 token 발급 |
| START 0x22, 기존형 | u8 preset(0=33⅓,1=45), i8 direction(+1/-1) | 출력축 프리셋. 10:1이면 모터333.333/450rpm |
| START 0x22, 2.2 확장형 | i32 출력축 micro-rpm | 5,000,000이면 출력축5rpm·모터50rpm. 0 금지. 감속비 변환 후 모터±450rpm 범위 검사 |
| SET_SPEED 0x21 | i32 출력축 micro-rpm | ENABLED/RUNNING에서 기존 속도 변경, 0 허용 |
| STOP 0x23 | 없음 | 준비 중 취소 또는 운전 중 정상 감속·OFF·INIT·종료. 완료 결과 확인 |
| RELEASE 0x02 | 없음 | 앱 명령권만 반환. 모터 정지 명령이 아님 |

START는 UNINIT(0), IDLE(2), READY(4), 열린 OP/OFF(5)에서 처리한다. UNINIT에서는 기존 초기화, IDLE에서는 기존 PDO 준비를 호출한다. READY는 이 두 작업을 건너뛴다. 이미 열린 OP/OFF는 세션을 다시 열지 않는다. INIT에서 다시 OP로 가는 데 필요한 기존 엔진의 입력·출력 사전검사는 유지한다. FAULT에서 START로 복구하거나 자동 Fault Reset을 수행하지 않는다.

OP 진입 후 정상 WKC·오류 없는 최신 피드백과 기존 엔진의 command-ready를 확인하고 ENABLE을 보낸다. Enabled 및 다시 안정된 command-ready를 확인한 뒤 속도를 보낸다. 요청한 원시 목표값, CW000F, Enabled, 지령 방향의 실제 속도가 서로 다른 최신 표본3개 이상이고 해당 관찰 구간의 누적 위치 변화 방향이 지령과 일치해야 RUNNING(7)·COMPLETED를 반환한다. 이 조건은 정밀 추종 성능의 합격 판정이 아니라 실제 구동 시작 확인이다. 기존 내부 보호 검사와 watchdog은 별도로 유지한다.

준비 중 STOP은 START를 CANCEL(22)로 종료하고 안전 종료를 진행한다. 초기화/준비가 진행 중이면 해당 기존 함수가 반환한 안전 경계에서 OP/ENABLE 진입을 취소한다. STOP은 독립 하드웨어 비상정지를 대체하지 않는다. 아직 초기화조차 실행되지 않은 UNINIT에서 준비 요청을 취소한 경우에는 모터 명령을 전송하지 않으며 INIT/DONE을 새로 확인했다고 표시하지 않는다.

## Android 화면 흐름

1. 연결 → 서비스 탐색 → INFO/STATUS → 결과 indication 구독.
2. 사용자 재생 누름 → CLAIM → START 한 번. 앱이 INITIALIZE/PREPARE/ENABLE/SET_SPEED를 중복 호출하지 않는다.
3. ACCEPTED이면 ‘준비 중’, 동일 요청의 COMPLETED와 RUNNING이면 ‘재생 중’. ERROR이면 원인과 종료 상태를 표시한다.
4. START 완료 후 앱 종료/절전/BLE 단절에도 P4가 운전한다. 외부 heartbeat는 필요 없다.
5. 재접속 시 STATUS로 현재 상태를 복원한다. 이전 START를 재전송하지 않는다. CLAIM 후 신규 속도 변경 또는 STOP만 보낸다.
6. STOP 완료 후 OFF·INIT·저널 완료 증거와 제어권 상태를 표시한다. 필요한 경우 RELEASE한다.

같은 token·request_id·동일 본문 재전송은 캐시 응답만 반환하고 재실행하지 않는다. 같은 ID에 다른 내용은 CONFLICT(9), 준비 중 새 START는 BUSY(6), 이미 RUNNING의 새 START는 STATE(7)로 거부한다. 재연결은 새 token을 받아야 하며 이전 요청은 재개되지 않는다. 앱의 timeout은 결과 미확정으로 표시하고 STATUS/결과 조회를 먼저 사용한다. 새 request_id로 구동 명령을 자동 재시도하지 않는다.

주요 오류: RANGE4, OWNER5, BUSY6, STATE7, STALE8, CONFLICT9, NOT_READY11, DRIVE12, COMM13, STOP_UNKNOWN14, RECOVERY15, VERIFY16, CANCEL22. 복구 실패는 ‘콘솔 연결 가능’과 별도로 표시한다. 보호 해제·저널 강제 삭제·자동 Fault Reset은 사용 흐름에 포함하지 않는다.

출력축 속도·위치는 모터 엔코더와 감속비 기반 **Estimated**다. 자동 게인1을 기본으로 하며 게인·필터·가감속은 이번 START에서 쓰지 않는다. 기존 파라미터 API와 RAM 백업·복구 기능을 그대로 사용한다.

예제: `examples/independent_client.py ADDRESS start --output-rpm 5` 또는 `start --preset 33`. 이 명령은 실제 모터를 시작하고 연결 종료 후에도 계속 운전한다. 정지는 별도의 `stop` 호출이다. 예제는 실기 실행용이며 문서 확인이나 테스트 수집 시 자동 실행하지 않는다.

## STATUS 수신 및 파라미터 공통 명령

INFO는 `<u8 major,u8 minor,u16 max_message,u64 boot,u32 features,u32 motor_limit_mrpm>`이다. STATUS GATT read는 공통28바이트 헤더 뒤 아래 필드를 가진92바이트다. 문자열·JSON이 아니다.

| 절대 오프셋 | 형식 | 값 |
|---|---|---|
| 28/29/30/32 | u8/u8/u16/u64 | state,owner,evidence,control_session |
| 40/44/52 | u32/u64/u32 | snapshot_seq,장치시각µs,피드백 ageµs |
| 56/60/64/68 | i32/i32/i32/i64 | 모터 목표속도 raw,실제속도 raw,위치 raw,세션 누적위치 counts |
| 76/80 | u32/u32 | 감속비 분자/분모 |
| 84/86/88/90 | u16/u16/u16/u16 | Controlword,Statusword,드라이브 오류,WKC |

현재 snapshot_seq는 `feedback_us/20000`의 u32 환산값이며 20ms 전체 계측의 cycle과 같은 식별자가 아니다. UI notify 수신율을 전체 PDO 수집율로 간주하지 않는다. motor_rpm=velocity_raw×60/8388608, motor_turns=unwrapped_counts/8388608, 출력축 Estimated 값=모터값×ratio_d/ratio_n이다. 세션이 바뀌면 누적 위치 기준도 다시 확인한다. 이 값은 세션 시작 때 0으로 리셋한 상대 회전수가 아니라 첫 위치 raw를 기준으로 펼친 누적 counts다. 세션 시작 이후 회전수는 같은 세션의 최초 unwrapped_counts를 빼서 환산한다.

state: UNINIT0, INIT1, IDLE2, PREPARING3, READY4, OP/OFF5, ENABLED6, RUNNING7, STOPPING8, EXIT9, FAULT10. 모든 중간 상태가 반드시 notify로 관찰되는 것은 아니다. evidence bit0=OFF,bit1=INIT,bit2=DONE,bit3=repeat_ready,bit4=피드백 유효. 원시값이 남아 있어도 유효 비트와 age를 반드시 검사한다.

파라미터 기능은 기존 엔진과 동일하다. 결과 아래 추가 payload는 공통12바이트 prefix 뒤에 붙는다. 객체 단위·범위는 READ가 반환한 메타데이터를 사용한다. 이 문서의 범위로 드라이브 제조사 전체 객체 사전을 대신하지 않는다.

| opcode | 요청 payload | 추가 응답 |
|---|---|---|
| 0x40 READ | u16 index,u8 sub=0 | i32 value,min,max,u8 unit,u8 valid |
| 0x41 WRITE | u16 index,u8 sub=0,u32 expected_current,u32 new_value | u64 RAM backup_id,u32 before,u32 verified_after |
| 0x42 BACKUP_INFO | u64 backup_id | u16 index,u32 before,after,actual,u8 verified |
| 0x43 RESTORE_CHECK | u64 backup_id | u8 current_kind(0기존/1변경후/2기타),u32 current |
| 0x44 RESTORE | u64 backup_id | u8 wrote(0이미원복/1쓰기완료),u32 verified_value |
| 0x30 SET_RATIO | u32 n,u32 d | u32 n,u32 d |
| 0x31 GET_RATIO | 없음 | u32 n,u32 d |
| 0x05 QUERY_RESULT | u32 request_id | u8 이전결과kind,u16 status,u16 추가payload길이,추가payload |


## 파라미터 확장 버전 및 INFO 지원 확인

이 문서는 `v0.3.0-parameters-rc1`의 전체 BLE2.2 인터페이스를 통합 설명한다. 기존 v0.2.1 정식 보존본은 유지한다. 새 후보는 빌드·호스트 시험을 마쳤지만 아직 업로드·실기 검증하지 않았다.

INFO는 GATT1001에서 직접 읽는20바이트이며 공통28바이트 헤더가 없다. features는 오프셋12의 little-endian u32이다. **`features & 0x40 != 0`**이면 0x2004 READ·WRITE·백업·복구를 지원한다. 후보 features=0x7F, 이전 BLE2.2 정식=0x3F다. major/minor가2.2인 것만으로 관성비 지원을 판단하지 않는다. 미지원 장치에서는 관성비 메뉴를 비활성화하고 WRITE를 시도하지 않는다. 알 수 없는 추가 capability 비트는 무시하고 전체값이0x7F인지 동등 비교하지 않는다.

```kotlin
val info = java.nio.ByteBuffer.wrap(bytes)
    .order(java.nio.ByteOrder.LITTLE_ENDIAN)
require(bytes.size == 20 && (bytes[0].toInt() and 0xff) == 2)
val supportsInertia = (info.getInt(12) and 0x40) != 0
```

## 전체 지원 파라미터 8개

모든 subindex는0이며 SDO 데이터는4바이트 little-endian이다. READ 응답의 value/min/max는 i32, WRITE expected/new는 u32 비트열이다. 현재 API 허용값은 모두0~INT32_MAX 내이므로 두 표현 사이에 수치 차이가 없다. 음수·0xFFFFFFFF는 허용하지 않는다. 가감속은 ESI상 UDINT이며, 문서 간 signedness 차이를 고려한 기존 API의 보수적 양수 범위를 유지한다.

| Index:Sub | 항목 | ESI 타입 | 표시 단위 / unit code | API 허용 raw | 최근 보존 raw(현재값 아님) | 모드별 쓰기 |
|---|---|---|---|---|---|---|
| 0x6083:00 | 가속도 | UDINT32 | raw command units/s² / 1 | 1~2147483647 | 1398101333 | 공통 조건, 자동·수동 |
| 0x6084:00 | 감속도 | UDINT32 | raw command units/s² / 1 | 1~2147483647 | 1398101333 | 공통 조건, 자동·수동 |
| 0x2002:00 | 자동 게인 조정 모드 | DINT32 | mode bitfield / 6 | 0,1,2,16,17,18,32,33,34 | 1 | 공통 조건 |
| 0x2101:00 | 속도 루프 게인 | DINT32 | 0.1Hz / 2 | 1~32767 | 1150 | 공통 조건+수동 |
| 0x2102:00 | 속도 적분 시간 | DINT32 | 0.1ms / 3 | 1~10000 | 70 | 공통 조건+수동 |
| 0x2103:00 | 속도 검출 필터 | DINT32 | raw 필터 코드 / 4 | 0~10000 | 14 | 공통 조건+수동 |
| 0x2104:00 | 토크 검출 필터 | DINT32 | 0.01ms / 5 | 0~2500 | 20 | 공통 조건+수동 |
| 0x2004:00 | 부하 관성비 | DINT32 | % / 7 | 0~20000 | 과거73, 현재 미조회 | 공통 조건, 자동·수동 요청 제공; 실제 수락·유지 미검증 |

unit2의1150은115.0Hz, unit3의70은7.0ms, unit5의20은0.20ms다. 2102의10000은 매뉴얼상 적분 비활성화 값이므로 일반 시간값과 구분한다. 2103은 Hz/ms와 선형 비례하지 않으며 매뉴얼의0~31 주파수 변환표와 전체 허용 범위를 혼동하지 않는다. UI에는 raw 코드로 표시한다. 2104는 ESI의 Torque Detect Filter 이름을 사용하며 매뉴얼은 토크 명령 저역통과 필터로 설명한다. 가감속 unit1을 검증되지 않은 rpm/s로 임의 환산하지 않는다.

각 항목의 현재값은 연결 후 READ 결과로 채운다. 역사적 값이나 제조사 기본값을 WRITE의 expected_current로 사용하지 않는다. READ의 valid=1은 응답 처리의 유효 표식이며, 운전 중 쓰기 허가나 모드별 허가 표식이 아니다. Android는 범위·모드·STATUS를 함께 표시하고 최종 허가는 장치가 판정한다.

## 설정 가능 상태와 모드 제한

- 파라미터 명령은 앱 상태 IDLE(2)/READY(4)에서 수행한다. 운전/ENABLED/준비 중에는 설정하지 않는다. 정지 요청은 STOP이며 설정 화면 진입 자체가 STOP을 대신하지 않는다.
- BLE CLAIM으로 얻은 유효 token을 사용한다. BLE와 USB 일반 제어를 동시에 실행하지 않는다. 앱은 파라미터 작업 전체를 직렬화한다.
- 기존 엔진이 실제 SDO 작업을 PRE-OP에서 수행하고 INIT으로 종료한다. Android는 SM/FMMU/저널을 직접 조작하지 않는다.
- 실제 CW=0, 목표속도=0, 오류=0, `Statusword & 0x004F`가0(Not Ready) 또는0x40(Disabled)이어야 한다.
- 쓰기는 실제 속도 raw ±13981(약±0.1rpm) 이내를20ms 간격3회 확인한다. READ에는 이 속도 한계를 추가하지 않는다. 소프트웨어 조건을 물리적 정지 인증으로 표시하지 않는다.
- 범위·기대 현재값·모드·기존 보호 조건 검사 후 SDO Write 성공 응답과 재조회 일치로 완료한다.
- 2101~2104 WRITE 및 실제 쓰기가 필요한 RESTORE는 `(0x2002 & 0x0F)==0`에서만 허용한다. 자동 모드에서는 READ만 가능하고 수동 항목 쓰기는 RANGE(4)로 거부된다. 복구 대상이 이미 기존값이면 쓰기 없이 종료할 수 있다.
- 2004는 자동/수동을 제한하는 별도 소프트웨어 조건을 추가하지 않았다. 실제 드라이브의 모드별 수락·값 유지 여부는 미검증이다. 매뉴얼의 F(모든 제어 모드)는 Servo ON 쓰기 허가를 뜻하지 않는다.
- 보호·통신·저널 상태가 불명확하면 기존 quarantine/오류 처리를 유지한다. 자동 Fault Reset, 보호 우회, EEPROM 저장 및 무조건 재시도는 없다.

## 0x2002 자동↔수동 전환과 수동 튜닝

자동 모드1을 기본 사용한다. START는 모드·게인·필터·관성비를 임의로 변경하지 않는다. 앱에서 사용자가 명시적으로 모드 변경을 요청할 때만 다음 절차를 수행한다.

1. INFO/STATUS 확인 → CLAIM → 2002 READ.
2. 현재값1이면 WRITE(expected=1,new=0) → 동일 요청의 COMPLETED 확인 → 새 request_id의 READ로0 확인.
3. 2101~2104 READ로 현재값·범위·단위를 표시하고 사용자 지정 항목만 WRITE한다. 각 WRITE의 backup_id를 보존하고 별도의 READ로 다시 확인한다.
4. 기존 수동 값을 복구하려면 수동 모드에서 해당 백업을 먼저 복구한다.
5. 사용자 자동 모드 복귀 요청 시2002 WRITE(expected=0,new=1) → 새 READ로1 확인한다. 모드 전환 후 필요한 게인 항목도 재조회하여 실제값을 표시한다.

0x2002는 boolean이 아니다. 하위 nibble는0=수동,1=표준 자동,2=위치결정 자동이며, 상위 nibble는 부하 유형0=강체,1=고관성,2=유연 부하다. 일반 모드 전환은 상위 nibble를 보존한다: `manual=(current & ~0x0F)` / `auto=(current & ~0x0F)|1`. 예를 들어0x11→0x10→0x11이다. READ min0/max34 사이의 모든 숫자가 허용되는 것은 아니므로 위9개 값만 허용한다. 자동 모드 전환이 기존 수동 게인값의 영구 보존을 보장하지 않는다.

## 0x2004 부하 관성비

관성비는 `부하 관성 / 모터 회전자 관성 ×100`이며100은1:1,250은2.5:1이다. 제조사 기본값은250%, 범위0~20000%, 적용 시점은 매뉴얼상 즉시다. 과거 P4 조회73%는 현재값이 아니며 이번 단계에서는 실시간 조회하지 않았다.

관성비는 속도 루프 설정 게인과 실제 응답 관계에 영향을 준다. 관성 추정이나 자동 튜닝을 실행하는 명령이 아니다. INFO bit6 확인 후 READ → 사용자 지정 WRITE(expected=실제 READ값,new=지정값) → 완료 및 독립 READ 검증 순서로 사용한다. 자동/수동 어느 모드든 공통 안전 조건을 충족해야 한다.

단순 SDO 쓰기의 전원 재인가 후 유지 여부를 보장하지 않는다. API는 EEPROM 저장 명령을 보내지 않으며 기본값250으로 돌아간다고 가정하지도 않는다. 재연결/재부팅 후 실제값을 READ한다. 제조사 근거는 [E-DFASxxE User Manual Ver1.0](https://in.misumi-ec.com/pdf/E-DFASxxE-User%20Manual_1610_wm.pdf) 인쇄쪽72~73(모드·관성비),78~79(게인·필터),59(저장), 자료형은 ESI1.02 객체 사전이다.

## 요청·응답 길이와 파싱

다음 길이는 공통28바이트 헤더 이후의 payload 길이다. 결과 payload에는 공통12바이트(state/owner/evidence/session)가 먼저 있고 다음에 명령별 데이터가 붙는다. packed 형식으로 정렬 padding은 없다. owner는0=없음,1=BLE,2=USB,3=종료 중이다.

| 명령 | 요청 payload 바이트 | 성공 결과 payload 바이트 | 추가 데이터 오프셋(결과 payload 기준) |
|---|---:|---:|---|
| READ40 | 3 | 26 | 12:value i32,16:min i32,20:max i32,24:unit u8,25:valid u8 |
| WRITE41 | 11 | 28 | 12:backup_id u64,20:before u32,24:verified_after u32 |
| BACKUP_INFO42 | 8 | 27 | 12:index u16,14:before u32,18:after u32,22:actual u32,26:verified u8 |
| RESTORE_CHECK43 | 8 | 17 | 12:kind u8,13:current u32 |
| RESTORE44 | 8 | 17 | 12:wrote u8,13:verified_value u32 |

아래 전문은 형식 확인용 가상 예제이며 실기 캡처나 실제 쓰기 승인값이 아니다.

요청은 kind0, 접수는kind1, 완료는kind2/status0, 실패는kind3/status≠0이다. GATT write 성공과 ACCEPTED는 설정 성공이 아니다. 동일 boot/token/opcode/request_id의 최종 결과를 확인한다. 파라미터 실패 응답에 항상 성공 payload 길이를 요구하지 않는다. 최소 공통prefix와 명령별 오류 데이터를 분리해서 검사한다. WRITE 실패가 백업 생성 이후 발생하면16바이트 추가 데이터가 포함될 수 있다. 이때 마지막 값은 검증 성공값이 아니므로 status를 먼저 판정한다.

## 전체 요청·응답 전문 예제

공통 가상값: boot=0x0102030405060708, token=0x1122334455667788. 완료 응답은 설명을 위해 state=IDLE2,owner=BLE1,evidence=0,session=0으로 통일했다. 실제 evidence/session은 응답값을 해석하며 예제값으로 덮어쓰지 않는다. 이하 HEX는 **조각 헤더를 제외한 전체 메시지(28바이트 공통헤더+payload)**다. 결과를 수신할 때는 기존 조각 재조합을 먼저 한다.

READ 예제8개는 예시 현재값을 사용한다. WRITE 예제의 게인·필터는 수동 모드가 먼저 확인된 경우를 가정한다. 각 예제는 독립적이며 나열 순서대로 자동 실행하는 시험 스크립트가 아니다. 사용 중인 boot/token, 새 request_id, 현재 READ값, 반환된 backup_id로 교체한다.

### READ 0x6083:00

request_id=100, value=1398101333, min=1, max=2147483647, unit=1, valid=1.

요청:

```text
02 00 40 00 64 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 03 00 00 00 83 60 00
```

완료 응답:

```text
02 02 40 00 64 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 1a 00 00 00 02 01 00 00 00 00 00 00 00 00 00 00 55 55 55 53 01 00 00 00 ff ff ff 7f 01 01
```

### READ 0x6084:00

request_id=101, value=1398101333, min=1, max=2147483647, unit=1, valid=1.

요청:

```text
02 00 40 00 65 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 03 00 00 00 84 60 00
```

완료 응답:

```text
02 02 40 00 65 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 1a 00 00 00 02 01 00 00 00 00 00 00 00 00 00 00 55 55 55 53 01 00 00 00 ff ff ff 7f 01 01
```

### READ 0x2002:00

request_id=102, value=1, min=0, max=34, unit=6, valid=1.

요청:

```text
02 00 40 00 66 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 03 00 00 00 02 20 00
```

완료 응답:

```text
02 02 40 00 66 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 1a 00 00 00 02 01 00 00 00 00 00 00 00 00 00 00 01 00 00 00 00 00 00 00 22 00 00 00 06 01
```

### READ 0x2101:00

request_id=103, value=1150, min=1, max=32767, unit=2, valid=1.

요청:

```text
02 00 40 00 67 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 03 00 00 00 01 21 00
```

완료 응답:

```text
02 02 40 00 67 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 1a 00 00 00 02 01 00 00 00 00 00 00 00 00 00 00 7e 04 00 00 01 00 00 00 ff 7f 00 00 02 01
```

### READ 0x2102:00

request_id=104, value=70, min=1, max=10000, unit=3, valid=1.

요청:

```text
02 00 40 00 68 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 03 00 00 00 02 21 00
```

완료 응답:

```text
02 02 40 00 68 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 1a 00 00 00 02 01 00 00 00 00 00 00 00 00 00 00 46 00 00 00 01 00 00 00 10 27 00 00 03 01
```

### READ 0x2103:00

request_id=105, value=14, min=0, max=10000, unit=4, valid=1.

요청:

```text
02 00 40 00 69 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 03 00 00 00 03 21 00
```

완료 응답:

```text
02 02 40 00 69 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 1a 00 00 00 02 01 00 00 00 00 00 00 00 00 00 00 0e 00 00 00 00 00 00 00 10 27 00 00 04 01
```

### READ 0x2104:00

request_id=106, value=20, min=0, max=2500, unit=5, valid=1.

요청:

```text
02 00 40 00 6a 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 03 00 00 00 04 21 00
```

완료 응답:

```text
02 02 40 00 6a 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 1a 00 00 00 02 01 00 00 00 00 00 00 00 00 00 00 14 00 00 00 00 00 00 00 c4 09 00 00 05 01
```

### READ 0x2004:00

request_id=107, value=73, min=0, max=20000, unit=7, valid=1.

요청:

```text
02 00 40 00 6b 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 03 00 00 00 04 20 00
```

완료 응답:

```text
02 02 40 00 6b 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 1a 00 00 00 02 01 00 00 00 00 00 00 00 00 00 00 49 00 00 00 00 00 00 00 20 4e 00 00 07 01
```

### WRITE 0x2002:00 — 1→0

request_id=120, expected=1, new=0; 성공 시 backup_id=1, before=1, verified_after=0. 완료 뒤 새 요청 ID로 READ하여0를 확인한다.

요청:

```text
02 00 41 00 78 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 0b 00 00 00 02 20 00 01 00 00 00 00 00 00 00
```

완료 응답:

```text
02 02 41 00 78 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 1c 00 00 00 02 01 00 00 00 00 00 00 00 00 00 00 01 00 00 00 00 00 00 00 01 00 00 00 00 00 00 00
```

### WRITE 0x2101:00 — 1150→1149

request_id=121, expected=1150, new=1149; 성공 시 backup_id=2, before=1150, verified_after=1149. 완료 뒤 새 요청 ID로 READ하여1149를 확인한다.

요청:

```text
02 00 41 00 79 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 0b 00 00 00 01 21 00 7e 04 00 00 7d 04 00 00
```

완료 응답:

```text
02 02 41 00 79 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 1c 00 00 00 02 01 00 00 00 00 00 00 00 00 00 00 02 00 00 00 00 00 00 00 7e 04 00 00 7d 04 00 00
```

### WRITE 0x2102:00 — 70→71

request_id=122, expected=70, new=71; 성공 시 backup_id=3, before=70, verified_after=71. 완료 뒤 새 요청 ID로 READ하여71를 확인한다.

요청:

```text
02 00 41 00 7a 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 0b 00 00 00 02 21 00 46 00 00 00 47 00 00 00
```

완료 응답:

```text
02 02 41 00 7a 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 1c 00 00 00 02 01 00 00 00 00 00 00 00 00 00 00 03 00 00 00 00 00 00 00 46 00 00 00 47 00 00 00
```

### WRITE 0x2103:00 — 14→15

request_id=123, expected=14, new=15; 성공 시 backup_id=4, before=14, verified_after=15. 완료 뒤 새 요청 ID로 READ하여15를 확인한다.

요청:

```text
02 00 41 00 7b 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 0b 00 00 00 03 21 00 0e 00 00 00 0f 00 00 00
```

완료 응답:

```text
02 02 41 00 7b 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 1c 00 00 00 02 01 00 00 00 00 00 00 00 00 00 00 04 00 00 00 00 00 00 00 0e 00 00 00 0f 00 00 00
```

### WRITE 0x2104:00 — 20→21

request_id=124, expected=20, new=21; 성공 시 backup_id=5, before=20, verified_after=21. 완료 뒤 새 요청 ID로 READ하여21를 확인한다.

요청:

```text
02 00 41 00 7c 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 0b 00 00 00 04 21 00 14 00 00 00 15 00 00 00
```

완료 응답:

```text
02 02 41 00 7c 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 1c 00 00 00 02 01 00 00 00 00 00 00 00 00 00 00 05 00 00 00 00 00 00 00 14 00 00 00 15 00 00 00
```

### WRITE 0x2004:00 — 73→74

request_id=125, expected=73, new=74; 성공 시 backup_id=6, before=73, verified_after=74. 완료 뒤 새 요청 ID로 READ하여74를 확인한다.

요청:

```text
02 00 41 00 7d 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 0b 00 00 00 04 20 00 49 00 00 00 4a 00 00 00
```

완료 응답:

```text
02 02 41 00 7d 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 1c 00 00 00 02 01 00 00 00 00 00 00 00 00 00 00 06 00 00 00 00 00 00 00 49 00 00 00 4a 00 00 00
```

### WRITE 0x2002:00 — 0→1

request_id=126, expected=0, new=1; 성공 시 backup_id=7, before=0, verified_after=1. 완료 뒤 새 요청 ID로 READ하여1를 확인한다.

요청:

```text
02 00 41 00 7e 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 0b 00 00 00 02 20 00 00 00 00 00 01 00 00 00
```

완료 응답:

```text
02 02 41 00 7e 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 1c 00 00 00 02 01 00 00 00 00 00 00 00 00 00 00 07 00 00 00 00 00 00 00 00 00 00 00 01 00 00 00
```

### 관성비 WRITE 후 독립 READ

request_id=130, 현재값74% 확인 예제.

요청:

```text
02 00 40 00 82 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 03 00 00 00 04 20 00
```

완료 응답:

```text
02 02 40 00 82 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 1a 00 00 00 02 01 00 00 00 00 00 00 00 00 00 00 4a 00 00 00 00 00 00 00 20 4e 00 00 07 01
```

### BACKUP_INFO — 관성비 백업6

before73, after74, 마지막 검증 actual74, verified1. 이 명령은 RAM 기록 조회이며 새로운 SDO READ가 아니다.

요청:

```text
02 00 42 00 83 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 08 00 00 00 06 00 00 00 00 00 00 00
```

완료 응답:

```text
02 02 42 00 83 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 1b 00 00 00 02 01 00 00 00 00 00 00 00 00 00 00 04 20 49 00 00 00 4a 00 00 00 4a 00 00 00 01
```

### RESTORE_CHECK — 변경 후 값 유지

kind1, 실제 재조회 current74. 기존73으로 복원 가능한 후보 상태다. 최종 RESTORE도 상태를 다시 검사한다.

요청:

```text
02 00 43 00 84 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 08 00 00 00 06 00 00 00 00 00 00 00
```

완료 응답:

```text
02 02 43 00 84 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 11 00 00 00 02 01 00 00 00 00 00 00 00 00 00 00 01 4a 00 00 00
```

### RESTORE — 기존73으로 복구

wrote1, verified_value73. 뒤에 독립 READ를 수행한다. 이미73이면 wrote0/value73으로 불필요한 쓰기를 생략한다.

요청:

```text
02 00 44 00 85 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 08 00 00 00 06 00 00 00 00 00 00 00
```

완료 응답:

```text
02 02 44 00 85 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 11 00 00 00 02 01 00 00 00 00 00 00 00 00 00 00 01 49 00 00 00
```

### 복구 후 독립 READ

value73으로 원복 확인. 자동 모드 복귀는 수동 설정 복구가 모두 끝난 뒤 별도2002 WRITE/READ로 수행한다.

요청:

```text
02 00 40 00 86 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 03 00 00 00 04 20 00
```

완료 응답:

```text
02 02 40 00 86 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 1a 00 00 00 02 01 00 00 00 00 00 00 00 00 00 00 49 00 00 00 00 00 00 00 20 4e 00 00 07 01
```

### 관성비 범위 초과 거부

status4=RANGE, backup_id 없음. 사전 범위·모드 거부는 쓰기 성공을 뜻하지 않는다.

요청:

```text
02 00 41 00 87 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 0b 00 00 00 04 20 00 49 00 00 00 21 4e 00 00
```

오류 응답:

```text
02 03 41 00 87 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 0c 00 04 00 02 01 00 00 00 00 00 00 00 00 00 00
```

### ACCEPTED와 MTU23 조각 예제

READ 요청100의 접수 응답이다. 이후 동일 요청의 최종 응답을 기다린다.

```text
02 01 40 00 64 00 00 00 08 07 06 05 04 03 02 01 88 77 66 55 44 33 22 11 0c 00 00 00 02 01 00 00 00 00 00 00 00 00 00 00
```

READ 요청100을 MTU23에서 보내는 전체 조각 목록이다. message_id=100, total=31, 각 조각 payload는 최대8바이트다. 조각 쓰기 완료는 명령 실행 완료가 아니다.

```text
42 54 01 01 64 00 00 00 00 00 1f 00 02 00 40 00 64 00 00 00
42 54 01 00 64 00 00 00 08 00 1f 00 08 07 06 05 04 03 02 01
42 54 01 00 64 00 00 00 10 00 1f 00 88 77 66 55 44 33 22 11
42 54 01 02 64 00 00 00 18 00 1f 00 03 00 00 00 83 60 00
```

## 백업·실패 복구 및 Android 표시 정책

WRITE마다 반환되는 RAM backup_id와 index,before,verified_after,boot를 함께 저장한다. 최대16개 슬롯이며 재부팅 후 소실되고 슬롯이 모두 사용되면 QUEUE(19)를 반환할 수 있다. 영속 백업이나 EEPROM 저장을 의미하지 않는다. 장치 식별자가 달라지면 기존 백업의 RESTORE_CHECK/RESTORE는 거부된다.

1. 설정 완료 시 별도 READ에서 new_value와 일치하는지 확인한다. WRITE 성공만으로 장기 유지나 전원 후 유지까지 표시하지 않는다.
2. 실패/타임아웃은 ‘변경 여부 미확정’으로 표시한다. WRITE 오류에도 backup_id가 있으면 보존한다. 새 요청 ID로 WRITE를 자동 재전송하지 않는다.
3. 동일 제어권의 QUERY_RESULT(0x05,원래 request_id u32)로 제한된32슬롯 결과 캐시를 조회할 수 있다. 캐시는 영속 기록이 아니며 재접속의 새 token에서 이전 결과를 조회할 수 있다고 가정하지 않는다.
4. 기존 보호 조건에서 READ 및 RESTORE_CHECK로 실제값을 확인한다. BACKUP_INFO actual은 마지막 기록이고 verified=false이면 검증된 현재값이 아니다. verified=true도 시간 경과 후 현재값을 보장하지 않는다.
5. RESTORE_CHECK kind0=이미before,1=after,2=그 밖의 값이다. kind0이면 쓰기를 생략할 수 있다. kind1이면 사용자 복구 요청으로 RESTORE 후 READ한다. kind2이면 다른 변경/자동 조정 가능성을 표시하고 자동 덮어쓰지 않는다.
6. 수동 게인·필터 복구는 수동 모드에서 수행하고 자동 모드 복귀는 마지막에 한다. 모드 자체도 백업ID로 복구할 수 있다. RESTORE는 새 백업ID를 만들지 않는다.
7. quarantine이나 장애로 조회/복구가 막히면 기존 정상 복구 절차를 먼저 적용한다. 단순 연결 가능/콘솔 준비가 복구 성공을 의미하지 않는다. 보호를 우회하거나 저널을 삭제하지 않는다.

| 오류 코드 | Android 처리 |
|---|---|
| RANGE4 | 범위,subindex,2002의 유효 조합 및 수동 모드 조건 확인 |
| OWNER5 / BUSY6 / STATE7 | 제어권과 현재 상태 확인. 운전 중 설정 자동 재시도 금지 |
| STALE8 / CONFLICT9 | boot/token/요청 ID 확인. 다른 본문에 같은 ID 사용 금지 |
| COMM13 / VERIFY16 | 변경 여부 미확정. 백업ID 보존, 실제값 재조회 및 복구 판단 |
| RECOVERY15 / STOP_UNKNOWN14 | 정상 종료/복구 미확인 표시. 임의 보호 해제 금지 |
| BACKUP17 | 유효한 RAM 백업ID·장치 식별·재부팅 여부 확인 |
| VALUE18 | expected_current 또는 복구 기대값 불일치. 최신 READ 후 사용자 판단 |
| QUEUE19 | 백업 슬롯 등 자원 한계. 임의 리셋/삭제로 복구 정보 소실 금지 |

## 검증 상태와 적용 범위

| 항목 | 완료 근거 | 남은 범위 |
|---|---|---|
| 단일 START/STOP·독립 운전·재접속 속도 변경 | 기존 v0.2.1 및 v0.2.0 실기 기록 | v0.3.0 바이너리 실기는 미실시; 기존 결과를 새 바이너리 통과로 표시하지 않음 |
| 자동/수동 모드 및 수동 게인·적분·필터 쓰기/재조회/복구 | 기본 제어기의 기존 실기 증거, 후보 엔진 호스트 회귀 | 새 Android 앱/GATT 전체 설정 흐름은 미검증 |
| 관성비 객체·범위·단위 | 공식 매뉴얼·ESI·과거 READ73% | 현재값,실제 WRITE/재조회/복구,모드별 수락·유지,전원 후 유지 미검증 |
| 관성비 범위·기대값·백업·복구·모드·가드 | 실제 파라미터 함수/엔진+모의 SDO의 ASan/UBSan 시험 통과 | 실기 동작 보증과 구분 |
| 보호·기존 START/STOP 및 USB 호환 | core133 assertions,START 엔진·supervisor 회귀,USB Python65개,parameter helper7개 통과 | 새로운 장애 주입·모터 운전 미실시 |
| 후보 펌웨어 | ESP-IDF6.0.1 빌드 성공 | 업로드 미실시 |
| 이 통합 문서 | 기존 설명 보존,전문 길이·바이트 필드 오프라인 검증 | 예제 응답은 실제 캡처가 아님 |

기존 USB Python API의7개 파라미터 스냅샷은 유지한다. BLE는 INFO bit6에 따라8개를 제공하며2004 요청에만 추가 조회한다. Android에서 기본 객체 목록이나 START를 관성비 지원 여부에 종속시키지 않는다. 수동 튜닝 UI는 기능 제공이며 최적값 추천이나 자동 관성 추정 기능이 아니다.

이 문서의 파라미터 전문·표·절차만으로 Android 구현이 가능하도록 통합했다. 별도 JSON/예제 코드는 선택적 개발 보조 자료다. 이번 문서 보완에서는 펌웨어 수정·빌드·업로드·실기 시험·설정 변경을 하지 않았다.

## INFO 전체 필드 및 features 비트

이 문서는 후보 소스 `turntable.c`, `turntable_platform.c`, `turntable_engine.inc`, `ble_service.c`, `servo_telemetry.c`를 기준으로 한다. features0~4는 기존 프로토콜 정의와 해당 실행 경로를 대조했고,5는 독립 운전 확장,6은 관성비 확장이다. 기능 비트가1이어도 현재 상태·보호 조건·실기 검증 완료를 보장하지 않는다.

| INFO 오프셋 | 형식 | 의미 / 현재 후보 값 |
|---:|---|---|
| 0 / 1 | u8 / u8 | major2 / minor2 |
| 2 | u16 | 최대 논리 메시지220바이트, 공통헤더 포함 |
| 4 | u64 | boot 식별값, 재부팅 시 다시 읽음 |
| 12 | u32 | 아래 features bitmap, 현재0x7F |
| 16 | u32 | 모터 속도 절댓값 상한450000 milli-rpm =450rpm |

| bit | mask | 구현된 기능 | 앱 사용 기준 |
|---:|---|---|---|
| 0 | 0x01 | 기본 운전 제어 | START/SET_SPEED/STOP 등; 상태·소유권 검사는 별도 |
| 1 | 0x02 | 파라미터 조회·설정 | 기본7개 객체,2004는 bit6 추가 확인 |
| 2 | 0x04 | RAM 백업·복구 | 재부팅 후 소실, 영속 저장 아님 |
| 3 | 0x08 | 20ms 계측 | 1005 구독·MTU·ARM 조건을 추가 확인 |
| 4 | 0x10 | 제한된 ACTIVE 거래 복구 | 0x50, 아래 조건에 해당할 때만 성공 가능 |
| 5 | 0x20 | 앱 비상주 독립 운전 | 시작 완료 후 BLE/앱 heartbeat 없이 운전 유지 |
| 6 | 0x40 | 0x2004 관성비 지원 | READ/WRITE/백업/복구 확장 |
| 7~31 | 각 비트 | 현재 미정의, 후보는0 | 새로운 의미를 추정하지 말고 무시 |

INFO 예시(공통헤더·조각헤더 없음, boot는 설명용):

```text
02 02 dc 00 08 07 06 05 04 03 02 01 7f 00 00 00 d0 dd 06 00
```

## 제어 명령별 반환값과 실행 의미

아래 추가 응답은 결과 공통12바이트 뒤에 붙는다. payload 없음은0바이트이며 일반 완료도 공통prefix는 존재한다. UUID1003의 ACCEPTED는 생략되고 COMPLETED만 관찰될 수도 있다.

| opcode | 명령 / 요청 | 추가 성공 응답 | 사용 조건·완료 의미 |
|---|---|---|---|
| 0x01 | CLAIM / 없음, token0 | u32 lease_ms=0 | NONE 소유권, busy 아님. 새 token은 응답 헤더. 외부 heartbeat 임대시간 없음 |
| 0x02 | RELEASE / 없음 | 없음 | queued/busy이면 거부. 소유권 NONE·token0, 운전은 유지할 수 있음 |
| 0x03 | HEARTBEAT / 없음 | 없음 | 호환 명령. 독립 운전 유지에 불필요 |
| 0x04 | GET_STATUS / 없음 | 52바이트 snapshot | 유효 CLAIM 필요. token 없는 조회는1004 Read |
| 0x05 | QUERY_RESULT / 원래ID u32 | kind u8,status u16,추가길이 u16,원래 추가데이터 | 같은 명령권 캐시32개에서 조회 |
| 0x10 | INITIALIZE / 없음 | 없음 | UNINIT/IDLE, 기존 읽기 초기화; 성공IDLE·evidence7. 자동 복구/Servo ON 없음 |
| 0x11 | PREPARE / u8=1,u8 reapply(0/1) | 없음 | IDLE, 기존 PDO 준비; 사용자 직접 호출은 고급 흐름, 일반 앱은 START 사용 |
| 0x12 | OPEN_OFF / 없음 | 없음 | READY→OP/OFF, 자동 Servo ON 없음 |
| 0x20 | SERVO_ON / 없음 | 없음 | OP/OFF→ENABLED, 목표0; 일반 앱은 START로 묶어 사용 |
| 0x21 | SET_SPEED / i32 출력축 micro-rpm | i32 요청 micro-rpm,i32 모터 milli-rpm,i32 목표 raw | ENABLED/RUNNING. 실제 출력 목표값 반영 확인이며 정밀 속도 도달 판정 아님 |
| 0x22 | START / 프리셋2바이트 또는 사용자속도4바이트 | i32 모터 milli-rpm,i32 목표 raw | 준비·OP·enable·속도·이동 확인 후 RUNNING |
| 0x23 | STOP / 없음 | 없음 | 정상 정지→OFF→세션 종료, 통상 READY·evidence15. 자동 RELEASE는 아님 |
| 0x24 | SERVO_OFF / 없음 | 없음 | 정지→OFF, OP 세션 유지. OP/OFF·evidence1 |
| 0x25 | CLOSE / 없음 | 없음 | STOP과 동일한 전체 종료 경로 |
| 0x30 | SET_RATIO / u32 n,u32 d | u32 n,u32 d | UNINIT/IDLE/READY, 각1~10000, RAM값 |
| 0x31 | GET_RATIO / 없음 | u32 n,u32 d | OP~EXIT에서는 거부. 운전 중에는 STATUS 비율 사용 |
| 0x45 | GET_DEVICE / 없음 | u32 vendor,product,revision,serial,u8 valid | OP 밖. 동일 모델에서 serial미제공이면 장치 교체 완전 식별 불가 |
| 0x50 | RECOVER / 없음 | 없음 | 제한된 ACTIVE phase28 복구, 상세 조건은 아래 |
| 0x60 | MEASURE_ARM / u8 0또는1 | 없음 | OP 밖에서 다음 계측 준비/해제 |
| 0x61 | MEASURE_SUMMARY / u64 control_session | u32 attempts,received,enqueued,dropped,ble_dropped | 종료·큐 배출 후 해당 세션 요약 |

0x40~0x44 파라미터 명령은 앞의 통합 표와 전문을 사용한다. 이 표는 새로운 명령을 추가하지 않는다. 임의 SDO/Controlword/Fault Reset/EEPROM 저장 API는 없다.

SET_RATIO는 드라이브 파라미터 쓰기가 아니라 앱 환산용 RAM 비율이다. 재부팅 초기값10/1이며, START 전 GET_RATIO 또는 STATUS로 확인한다. 프리셋33⅓은100/3rpm을 기준으로 모터 milli-rpm에 반올림한다. 사용자 속도는 출력축 micro-rpm에서 감속비를 적용해 모터 milli-rpm으로 반올림한다. 이후 목표 raw는 `round(abs(motor_mrpm)*8388608/60000)`에 부호를 적용한다. START는 반올림한 모터속도0을 거부한다. SET_SPEED0은 ENABLED 상태에서 목표0을 설정하며 STOP/Servo OFF/INIT과 같지 않다.

### 소유권·응답 식별의 구현상 주의점

CLAIM 성공 token은 부팅 내 authority epoch 증가값이다. 난수/보안 인증키로 가정하지 않고 불투명 u64로 취급한다. CLAIM 요청 token0, 성공 응답의 비영 token을 저장한다. RELEASE 완료는 현재 ownerNONE/token0으로 발행되므로 이전 token과 다르다는 이유로 폐기하지 않는다. RELEASE 후 다른 요청 전에 새 CLAIM이 필요하다.

응답 공통prefix(state/owner/evidence/session)는 통지 생성 시점의 현재 상태다. 캐시 응답/QUERY_RESULT의 과거 결과를 읽더라도 그 prefix가 과거 실행 시점의 상태라고 가정하지 않는다. 빠른 상태 변화를 화면에 반영하려면1004의 최신 STATUS를 함께 사용한다. CLAIM/RELEASE와 결과 indication이 대기 중일 때 다음 CLAIM을 연속 발행하지 말고 완료를 먼저 수신한다.

입력 길이·버전·권한 등의 즉시 거부는 ATT 실패와 ERROR indication이 함께 올 수 있다. 파싱 전 거부라서 opcode/request_id가0인 오류는 특정 요청의 정상 최종 결과로 매칭하지 않는다. 원래 GATT 쓰기 실패와 함께 처리한다. 단일 활성 일반 실행만 지원하며 STOP/OFF/CLOSE는 취소 우선 경로다. 기존 결과 캐시는 정확히 같은 요청 재전송에 재실행 없이 응답하지만, 새 token이나 새 request_id로 옛 운전 명령을 자동 재발행해서는 안 된다.

## 제어·조회 전체 HEX 전문

아래는 **실제 캡처가 아닌 형식 예제**다. boot=0x0102030405060708, 첫 CLAIM token발급1, control_session 예시9를 사용한다. 요청 ID는 예제별 식별자다. START 세 예제는 대안이며 순서대로 START하는 절차가 아니다. RUN 중 다시 START는 거부된다. 응답 prefix는 해당 시점의 상태를 예시한다. 이전 파라미터 전문의 가상 token과 섞어 송신하지 않는다. 모든 HEX는12바이트 조각헤더를 제외한 전체 논리 메시지다.

### CLAIM 0x01

token0으로 요청하고 응답 헤더 token1을 취득한다. lease_ms0, 현재IDLE 예시.

요청:

```text
02 00 01 00 c9 00 00 00 08 07 06 05 04 03 02 01 00 00 00 00 00 00 00 00 00 00 00 00
```

완료 응답:

```text
02 02 01 00 c9 00 00 00 08 07 06 05 04 03 02 01 01 00 00 00 00 00 00 00 10 00 00 00 02 01 00 00 00 00 00 00 00 00 00 00 00 00 00 00
```

### RELEASE 0x02

정상 종료 후 반납 예시. payload추가 없음, 응답token0. 운전 중 반납 자체는 STOP이 아니다.

요청:

```text
02 00 02 00 ca 00 00 00 08 07 06 05 04 03 02 01 01 00 00 00 00 00 00 00 00 00 00 00
```

완료 응답:

```text
02 02 02 00 ca 00 00 00 08 07 06 05 04 03 02 01 00 00 00 00 00 00 00 00 0c 00 00 00 04 00 0f 00 09 00 00 00 00 00 00 00
```

### START 프리셋33⅓ 정방향

preset0,direction+1. 10:1에서 적용 모터333333 milli-rpm 및 목표raw를 반환한다.

요청:

```text
02 00 22 00 cb 00 00 00 08 07 06 05 04 03 02 01 01 00 00 00 00 00 00 00 02 00 00 00 00 01
```

완료 응답:

```text
02 02 22 00 cb 00 00 00 08 07 06 05 04 03 02 01 01 00 00 00 00 00 00 00 14 00 00 00 07 01 00 00 09 00 00 00 00 00 00 00 15 16 05 00 43 1c c7 02
```

### START 프리셋45 정방향

preset1,direction+1. 역방향은 direction바이트FF(-1). 모터450rpm.

요청:

```text
02 00 22 00 cc 00 00 00 08 07 06 05 04 03 02 01 01 00 00 00 00 00 00 00 02 00 00 00 01 01
```

완료 응답:

```text
02 02 22 00 cc 00 00 00 08 07 06 05 04 03 02 01 01 00 00 00 00 00 00 00 14 00 00 00 07 01 00 00 09 00 00 00 00 00 00 00 d0 dd 06 00 00 00 c0 03
```

### START 사용자 지정 출력축5rpm

출력축5000000 micro-rpm=5rpm, 10:1에서 모터50rpm. COMPLETED는 이동 확인 이후다.

요청:

```text
02 00 22 00 cd 00 00 00 08 07 06 05 04 03 02 01 01 00 00 00 00 00 00 00 04 00 00 00 40 4b 4c 00
```

완료 응답:

```text
02 02 22 00 cd 00 00 00 08 07 06 05 04 03 02 01 01 00 00 00 00 00 00 00 14 00 00 00 07 01 00 00 09 00 00 00 00 00 00 00 50 c3 00 00 ab aa 6a 00
```

### SET_SPEED 출력축45rpm

요청45000000 micro-rpm, 모터450000 milli-rpm, 적용raw 반환. 실제속도는STATUS로 별도 확인한다.

요청:

```text
02 00 21 00 ce 00 00 00 08 07 06 05 04 03 02 01 01 00 00 00 00 00 00 00 04 00 00 00 40 a5 ae 02
```

완료 응답:

```text
02 02 21 00 ce 00 00 00 08 07 06 05 04 03 02 01 01 00 00 00 00 00 00 00 18 00 00 00 07 01 00 00 09 00 00 00 00 00 00 00 40 a5 ae 02 d0 dd 06 00 00 00 c0 03
```

### STOP

정상 종료 예시: READY,OFF·INIT·DONE·repeat_ready 비트 모두1. ownerBLE/token1은 유지된다. 해제는 RELEASE 또는 연결 종료다.

요청:

```text
02 00 23 00 cf 00 00 00 08 07 06 05 04 03 02 01 01 00 00 00 00 00 00 00 00 00 00 00
```

완료 응답:

```text
02 02 23 00 cf 00 00 00 08 07 06 05 04 03 02 01 01 00 00 00 00 00 00 00 0c 00 00 00 04 01 0f 00 09 00 00 00 00 00 00 00
```

### GET_RATIO

비율10/1 반환. OP 밖에서 사용한다.

요청:

```text
02 00 31 00 d0 00 00 00 08 07 06 05 04 03 02 01 01 00 00 00 00 00 00 00 00 00 00 00
```

완료 응답:

```text
02 02 31 00 d0 00 00 00 08 07 06 05 04 03 02 01 01 00 00 00 00 00 00 00 14 00 00 00 04 01 0f 00 09 00 00 00 00 00 00 00 0a 00 00 00 01 00 00 00
```

### SET_RATIO 10:1

비율값 각각1~10000. 이미10/1이면 동일값 요청 예시이며 드라이브 설정 쓰기는 없다.

요청:

```text
02 00 30 00 d1 00 00 00 08 07 06 05 04 03 02 01 01 00 00 00 00 00 00 00 08 00 00 00 0a 00 00 00 01 00 00 00
```

완료 응답:

```text
02 02 30 00 d1 00 00 00 08 07 06 05 04 03 02 01 01 00 00 00 00 00 00 00 14 00 00 00 04 01 0f 00 09 00 00 00 00 00 00 00 0a 00 00 00 01 00 00 00
```

### QUERY_RESULT — START203 완료 조회

외부 응답kind2는 조회 성공. 추가데이터의 원래kind2/status0/길이8 및 START의 두i32를 해석한다. 원래12바이트prefix는 내포하지 않는다. 원래kind1이면 계속 처리 중이며 kind3이면 원래 실패다.

요청:

```text
02 00 05 00 d2 00 00 00 08 07 06 05 04 03 02 01 01 00 00 00 00 00 00 00 04 00 00 00 cb 00 00 00
```

완료 응답:

```text
02 02 05 00 d2 00 00 00 08 07 06 05 04 03 02 01 01 00 00 00 00 00 00 00 19 00 00 00 07 01 00 00 09 00 00 00 00 00 00 00 02 00 00 08 00 15 16 05 00 43 1c c7 02
```

### RECOVER 0x50 성공 형식

조건을 만족한 경우에만 가능한 예시. IDLE·OFF/INIT/DONE이며 repeat_ready비트는0. 새 START는 별도 사용자 요청이다. 현재 장치가 복구 가능하다는 뜻은 아니다.

요청:

```text
02 00 50 00 d3 00 00 00 08 07 06 05 04 03 02 01 01 00 00 00 00 00 00 00 00 00 00 00
```

완료 응답:

```text
02 02 50 00 d3 00 00 00 08 07 06 05 04 03 02 01 01 00 00 00 00 00 00 00 0c 00 00 00 02 01 07 00 00 00 00 00 00 00 00 00
```

### MEASURE_ARM on

1005구독 및 MTU185 이상을 먼저 확인한다. 다음 세션을 위한 ARM 성공이며 아직 표본 수집 완료가 아니다.

요청:

```text
02 00 60 00 d4 00 00 00 08 07 06 05 04 03 02 01 01 00 00 00 00 00 00 00 01 00 00 00 01
```

완료 응답:

```text
02 02 60 00 d4 00 00 00 08 07 06 05 04 03 02 01 01 00 00 00 00 00 00 00 0c 00 00 00 02 01 00 00 00 00 00 00 00 00 00 00
```

### MEASURE_SUMMARY session9

설명용3000회 요약이며 실제 시험값이 아니다. BLE유실0도 Android수신3000개를 보장하지 않으므로 앱 기록과 대조한다.

요청:

```text
02 00 61 00 d5 00 00 00 08 07 06 05 04 03 02 01 01 00 00 00 00 00 00 00 08 00 00 00 09 00 00 00 00 00 00 00
```

완료 응답:

```text
02 02 61 00 d5 00 00 00 08 07 06 05 04 03 02 01 01 00 00 00 00 00 00 00 20 00 00 00 04 01 0f 00 09 00 00 00 00 00 00 00 b8 0b 00 00 b8 0b 00 00 b8 0b 00 00 00 00 00 00 00 00 00 00
```

## STATUS92바이트 예제와 Kotlin 파싱

GATT1004 Read는 **조각헤더 없이92바이트**를 반환한다. STATUS notify는12바이트 조각헤더+92바이트(104바이트)이며 MTU107 이상일 때 약100ms 주기로 전송한다. 작은 MTU에서는 notify가 나오지 않으므로 Read를 사용한다. 작은 MTU의 long read에서 시간차로 스냅샷이 바뀔 가능성을 배제하는 별도 latch는 없으므로 안정적인 모니터링에는 충분한 협상 MTU를 권장한다. 실제 협상 결과를 확인하며 요청 MTU가 그대로 적용됐다고 가정하지 않는다.

다음 논리 STATUS는 session9,RUNNING,모터약50rpm,위치1회전,비율10/1,WKC3,age1000µs의 가상값이다.

```text
02 04 04 00 00 00 00 00 08 07 06 05 04 03 02 01 01 00 00 00 00 00 00 00 40 00 00 00 07 01 10 00 09 00 00 00 00 00 00 00 32 00 00 00 40 42 0f 00 00 00 00 00 e8 03 00 00 ab aa 6a 00 ab aa 6a 00 00 00 80 00 00 00 80 00 00 00 00 00 0a 00 00 00 01 00 00 00 0f 00 27 06 00 00 03 00
```

GET_STATUS 명령0x04의 완료도 같은92바이트 레이아웃이지만 kind2/request_id=요청ID이며, 공통prefix evidence의피드백bit4는 GATT1004와 달리 동적으로 추가되지 않는다. 따라서 아래 파서는 **1004 EVENT/Read 전용**이다. GET_STATUS 완료를 재사용하는 앱은 kind/ID를 따로 검증하고 snapshot의 age를 기준으로 판단한다.

```kotlin
import java.nio.ByteBuffer
import java.nio.ByteOrder

data class TurntableStatus(
    val boot: ULong, val token: ULong,
    val state: Int, val owner: Int, val evidence: Int, val session: ULong,
    val snapshotSeq: Long, val feedbackUs: ULong, val ageUs: Long,
    val targetRaw: Int, val velocityRaw: Int, val positionRaw: Int,
    val unwrappedCounts: Long, val ratioN: Long, val ratioD: Long,
    val controlword: Int, val statusword: Int, val driveError: Int,
    val wkcWire: Int
) {
    val feedbackValid get() = (evidence and 0x10) != 0 &&
        ageUs != 0xffffffffL && ageUs <= 400000L
    val motorRpm get() = velocityRaw.toDouble() * 60.0 / 8388608.0
    val motorTurns get() = unwrappedCounts.toDouble() / 8388608.0
    val outputEstimatedRpm get() = motorRpm * ratioD / ratioN
    val outputEstimatedTurns get() = motorTurns * ratioD / ratioN
    // 오류 표식을 포함한16비트 원시 표현을 보존한다.
    val wkcSigned get() = wkcWire.toShort().toInt()
}

fun parseStatus92(raw: ByteArray, expectedBoot: ULong): TurntableStatus {
    require(raw.size == 92)
    val b = ByteBuffer.wrap(raw).order(ByteOrder.LITTLE_ENDIAN)
    fun u8(o: Int) = b.get(o).toInt() and 0xff
    fun u16(o: Int) = b.getShort(o).toInt() and 0xffff
    fun u32(o: Int) = b.getInt(o).toLong() and 0xffffffffL
    require(u8(0) == 2 && u8(1) == 4 && u16(2) == 4)
    require(u32(4) == 0L && u16(24) == 64 && u16(26) == 0)
    require(b.getLong(8).toULong() == expectedBoot)
    val n = u32(76); val d = u32(80)
    require(n in 1L..10000L && d in 1L..10000L)
    return TurntableStatus(
        b.getLong(8).toULong(), b.getLong(16).toULong(),
        u8(28), u8(29), u16(30), b.getLong(32).toULong(),
        u32(40), b.getLong(44).toULong(), u32(52),
        b.getInt(56), b.getInt(60), b.getInt(64), b.getLong(68), n, d,
        u16(84), u16(86), u16(88), u16(90)
    )
}
```

UI는 feedbackValid=false일 때 rpm을 현재 측정값으로 표시하지 않는다. Android 수신 후 경과 시간도 별도로 검사한다. 장치feedbackUs와 스마트폰시각은 서로 다른 monotonic clock이므로 직접 빼지 않는다. 세션/boot 변경 시 누적값과 수신 순번 기준을 새로 잡는다. 출력축 데이터는 항상 Estimated이며 위 전송 예시는 출력축5rpm,0.1회전으로 환산된다. 상태어0x0627은 이 예시의 값일 뿐 정상 상태 전체비트의 고정 상수가 아니다.

## 계측 통로 1005 — 20ms 원시 데이터

1005는 Notify 전용이다. Read로 과거 데이터를 가져오거나 손실 재전송을 요청하는 API는 없다. 운전 제어 및 화면용 1004와 구분한다.

1. INFO bit3 확인 → 실제 협상 MTU 185 이상 확인 → 1003 indication 및 1005 notify 구독.
2. CLAIM 후 OP 밖에서 0x60 payload `01`로 ARM한다. RATE(20)는 구독·연결·MTU 조건 미충족, BUSY(6)는 기존 계측 진행·배출 중일 수 있다.
3. 사용자 START를 수행한다. 계측은 기존 제어 세션 시작에 붙으며, 완료 후 새 세션에는 다시 ARM해야 한다. 이미 열린 OP 세션을 소급 계측하지 않는다.
4. 1005의 boot/session/cycle, 장치시각, 앱 수신시각 및 원시값을 저장한다. 화면 갱신과 파일 쓰기를 BLE 콜백에서 분리한다.
5. STOP 완료 후 마지막 세션 ID로 0x61 SUMMARY를 조회한다. BUSY이면 종료·배출이 미완료이거나 session이 맞지 않을 수 있다. 상태와 session을 확인하면서 제한된 간격으로 조회한다. 재ARM은 이전 요약을 초기화하므로 요약 회수 후 수행한다.
6. BLE에는 USB 문자열 `T20_END`와 같은 종료 이벤트가 없다. 0x61 요약을 사용한다.

### 1005 패킷 구조

현재 구현은 **88바이트 notification 한 개**다. 첫 12바이트는 magic=0x5442, version=1, flags=3(FIRST|LAST), message_id=cycle, offset=0, total=76이다. 다음 76바이트는 28바이트 논리 헤더와 48바이트 계측 payload다. 일반 결과의 12바이트 prefix는 붙이지 않는다.

논리 헤더는 major=2, kind=4, opcode=0x60, request_id=0, boot=INFO boot, **token=0**, payload_length=48, status=0이다. 계측 EVENT에 명령권 token 일치 검사를 적용하지 않는다. 구독 자체는 제어권 획득이 아니다.

| payload 오프셋 | 논리 메시지 오프셋 | 형식 | 의미 |
|---:|---:|---|---|
| 0 | 28 | u64 | control_session |
| 8 | 36 | u32 | cycle: 세션의 통신 시도 번호, 최초 1 |
| 12 | 40 | u64 | begin_us: 시도 시작 장치시각 |
| 20 | 48 | u64 | rx_us: 수신 캡처 장치시각 |
| 28 | 56 | u16 | Controlword |
| 30 | 58 | i32 | 목표속도 raw |
| 34 | 62 | i32 | 실제속도 raw |
| 38 | 66 | i32 | 위치 raw |
| 42 | 70 | u16 | Statusword |
| 44 | 72 | u16 | 오류 코드 |
| 46 | 74 | 16bit | WKC 원시 비트열; 내부는 i16이므로 음수 오류 표현도 보존 |

88바이트 전체에서 읽는 경우 논리 오프셋에 12를 더한다. 속도 환산은 STATUS와 동일하다. 누적 위치는 전송하지 않으므로 같은 session의 연속 위치에 32비트 모듈러 차분을 적용하되 누락·불연속을 기록한다. cycle은 STATUS snapshot_seq와 다른 값이다.

begin_us 차분은 실제 PDO 시도 간격, rx_us-begin_us는 해당 시도의 수신 지연이다. cycle이 건너뛰면 간격에 누락 주기가 포함되므로 단일 주기 지터로 해석하지 않는다. 같은 raw 값이 반복된다는 이유만으로 갱신 실패를 단정하지 않는다.

다음은 session9, cycle50, begin_us=1000000, rx_us=1000500, 모터 약50rpm의 **가상 전체 88바이트 notification**이다. 앞의 12바이트 조각 헤더까지 포함한다.

```text
42 54 01 03 32 00 00 00 00 00 4c 00 02 04 60 00 00 00 00 00 08 07 06 05 04 03 02 01 00 00 00 00 00 00 00 00 30 00 00 00 09 00 00 00 00 00 00 00 32 00 00 00 40 42 0f 00 00 00 00 00 34 44 0f 00 00 00 00 00 0f 00 ab aa 6a 00 ab aa 6a 00 00 00 80 00 27 06 00 00 03 00
```

### 요약과 손실 해석

0x61의 추가 20바이트는 `attempts, received, enqueued, dropped, ble_dropped` 순서의 u32다. attempts는 계측 통신 시도, received는 캡처 호출이다. enqueued/dropped는 기존 USB용 128개 ring의 적재·손실이며 BLE 수신 개수와 다르다. BLE는 별도 32개 queue에 복사하고, queue 포화·송신 실패·전송 시 미구독/MTU 미달 등을 ble_dropped에 누적한다.

**ble_dropped=0은 무손실을 뜻하지 않는다.** 미구독 기간에는 복사 자체를 생략하는 경로가 있다. Android는 수신 cycle의 누락·중복·세션 첫/끝 범위와 요약을 대조해야 한다. notification 송신 성공도 앱 저장 완료를 보장하지 않는다. 요약은 최신 1세션만 유지되며, session 불일치 또는 BLE queue 미배출이면 BUSY다.

재접속 후 과거 데이터를 내려받는 기능은 없다. 독립 운전 중 전체 Raw Data가 필요하면 BLE 연결·구독을 유지하거나 기존 USB 수집을 사용한다. 이는 운전 자체에 BLE가 필요하다는 뜻은 아니다.

## 명령별 권장 timeout 및 비동기 처리

아래 **Android 대기시간은 권장 초기값**이며 실기 보장값, 펌웨어 시간제한 또는 프로토콜 필드가 아니다. 기존 Python 시험 클라이언트는 기본 20초를 사용한다. 실제 Android 기종·MTU·SDO 처리시간을 확인해 조정하되, 실패를 숨기거나 자동 쓰기 재시도로 사용하지 않는다.

| 명령 | 앱 최종 결과 대기 초기값 | 코드상 유의점 |
|---|---:|---|
| CLAIM/RELEASE/HEARTBEAT/GET_STATUS/QUERY_RESULT | 5초 | 즉시 완료 가능. 최종 indication 확인 필요 |
| SET_RATIO/GET_RATIO/BACKUP_INFO/GET_DEVICE/MEASURE_ARM/SUMMARY | 20초 | SDO·queue·보호 조건으로 실패 가능 |
| READ/WRITE/RESTORE_CHECK/RESTORE | 30초 | SDO와 재조회 포함. 실패 시 변경 여부 미확정 |
| INITIALIZE/PREPARE/RECOVER | 60초 | 여러 동기 준비 단계 포함. 공통 전체 완료 상한은 노출하지 않음 |
| START | 60초 | 초기화·준비 뒤 OP 경로에서 15초 deadline 재설정. 전체 START 상한과 다름 |
| OPEN_OFF | 30초 | OP 경로 15초 deadline 및 종료 후처리 |
| SERVO_ON/SET_SPEED | 20초 | 주기 처리 deadline 10초 |
| STOP/SERVO_OFF/CLOSE | 30초 | 정지 단계에서 10초 deadline 재설정 및 기존 종료 처리. 30초는 정지 보장값이 아님 |

펌웨어의 명령 조각 재조립은 FIRST부터 1초 초과 시 폐기한다. 결과 indication 확인 대기는 조각당 약1초이며, 미확인 시 연결 종료 경로가 있다. GATT 작업을 직렬 큐로 처리하고 1003을 먼저 구독한다. 무거운 분석·저장은 콜백 밖에서 수행한다. 앱 대기시간 만료는 모터를 중지시키지 않으며, 연결 종료도 START 완료 후의 독립 운전을 멈추지 않는다.

1. 송신 전에 `expected[request_id]=(opcode,boot,token)`를 등록한다. 같은 명령권에서 ID는 단조 증가해야 한다.
2. 조각을 연속 송신하고 ATT 완료와 논리 결과를 별도로 기록한다. 채널별 message_id,total,offset으로 재조립한다. 전송 message_id와 request_id는 같은 값일 필요가 없다.
3. kind1은 진행 중, kind2/status0은 완료, kind3은 오류다. ACCEPTED 없이 최종 결과만 올 수도 있다. 일반 명령은 직렬 실행하되 사용자 STOP은 우선 요청으로 보낼 수 있다.
4. timeout은 ‘결과 미확정’으로 표시하고 1004 STATUS와 동일 명령권 QUERY_RESULT로 확인한다. 조회 자체의 성공과 원래 명령의 성공을 구분한다. 진행 상태를 다시 조회하려면 새 query ID를 사용한다. 같은 query ID 재전송은 그 조회의 캐시 결과다.
5. 연결 해제 시 미완성 프레임을 폐기한다. 재접속 후 INFO/STATUS 및 CLAIM으로 현재 상태를 인수한다. 이전 START를 복원하지 않는다. 새 CLAIM은 이전 결과 캐시를 초기화한다.
6. 정지·복구를 확인하지 못하면 OFF 완료나 정상 종료로 표시하지 않는다. 현장 정지는 앱 통신과 독립된 수단을 유지한다.

## 기존 장애 복구의 Android 연동 범위

INFO bit4는 **제한된 ACTIVE 거래 복구 0x50**의 존재를 알린다. 일반 Fault Reset, 임의 quarantine 해제, 모든 통신 장애의 자동 복구를 뜻하지 않는다. Android가 내부 저널을 편집하거나 강제 DONE을 보내는 명령은 없다.

실제 엔진 조건은 다음과 같다.

- 부팅 후 해당 복구 시도 이력이 없고 SOEM이 존재함
- boot_journal_locked=false, sii_fault=false
- 저널 ACTIVE, phase28
- quarantine 없음, 응답 식별 seed 미준비, 송수신 slot 비어 있음

이 조건을 전부 조회하는 BLE API는 없다. 앱이 복구 가능 여부를 추정해 자동 호출하지 않는다. **실패한 호출도 active_recovery_attempted를 설정하여 같은 부팅의 추가 시도를 막을 수 있다.** 반복 RECOVER나 자동 재부팅으로 해결하려 하지 않는다.

1. INFO bit4와 STATUS를 확인한다. OP~EXIT에서는 RECOVER가 거부된다. 운전 중이면 먼저 STOP 결과를 확인한다.
2. CLAIM 후 사용자가 기존 미완료 거래 복구를 명시적으로 요청할 때 0x50/빈 payload를 1회 보낸다.
3. 성공은 기존 복구가 실제 INIT·필요 설정 복원·소유권 반납·엔진 안전 상태를 확인한 것이다. BLE 완료는 IDLE/evidence7(OFF·INIT·DONE)이다. 내부 SOEM 소유권 반납과 BLE 명령권 반납은 다르며, BLE 명령권은 유지될 수 있다.
4. 최신 STATUS와 필요한 설정 READ를 확인한다. 복구 직후 repeat_ready=1을 보장하지 않는다. 이후 새로운 사용자 START가 기존 PDO 준비 경로를 수행하게 한다. 앱에서 SM/FMMU/PDO를 직접 설정하지 않는다.
5. RECOVERY15/COMM13 등의 실패는 그대로 표시한다. 재시도 루프·자동 Fault Reset·자동 Servo ON을 하지 않는다. 지원 조건 밖의 복구는 기존 USB 진단/복구 절차의 확인 대상이며 BLE에서 같은 기능을 제공한다고 표시하지 않는다.

파라미터 RAM 복구 0x44와 미완료 ACTIVE 복구 0x50은 서로 다른 기능이다. 0x44는 특정 설정의 before 값을, 0x50은 저널의 복구 의무를 처리한다. 어느 것도 자동 운전 재개 명령이 아니다. 기존 USB 복구 실기 결과를 BLE 0x50 실기 통과로 간주하지 않는다.

## 문서 검증 및 남은 제한

이번 보완은 후보 소스의 전송 길이·필드·응답 예외를 대조한 문서 작업이다. HEX는 합성 벡터이며 실기 캡처가 아니다. Kotlin은 1004 레이아웃의 파싱 예제이고 Android 서비스·권한·연결 관리까지 구현한 앱이나 실기 검증된 SDK가 아니다.

기존 보존본과 펌웨어는 유지한다. 펌웨어 수정·빌드·업로드·장치 통신·모터 구동·설정 변경은 수행하지 않았다. 미검증인 관성비 실제 쓰기 및 새 Android 앱 연동은 앞의 검증 범위 표를 따른다.

## 전체 오류 번호와 앱의 처리 경계

번호는 `turntable.h`의 enum 순서다. 모든 번호가 모든 명령에서 발생하는 것은 아니며, 정의만 있는 값도 앱은 실패로 표시할 수 있어야 한다. 미정의 번호도 성공으로 취급하지 않고 원시 번호와 요청 정보를 보존한다.

| 번호 | 이름 | 해석 |
|---:|---|---|
| 0 | OK | 해당 응답의 성공; QUERY_RESULT 내부 결과는 별도 검사 |
| 1 | VERSION | 버전/kind 등 형식 불일치 |
| 2 | LENGTH | 메시지·payload·조각 길이/조립 오류 |
| 3 | COMMAND | 지원되지 않는 실행 명령 |
| 4 | RANGE | 범위/subindex/모드 제약 등 |
| 5 | OWNER | 명령권/token 조건 불충족 |
| 6 | BUSY | 실행 중·자원 배출 중 등 |
| 7 | STATE | 현재 상태에서 실행 불가 |
| 8 | STALE | boot/요청 ID/캐시 유효성 등 |
| 9 | CONFLICT | 같은 요청 ID의 다른 내용 |
| 10 | EXPIRED | enum 정의 존재; 독립 운전에 앱 heartbeat 만료시간을 추가하지 않음 |
| 11 | NOT_READY | 준비 조건 미충족 |
| 12 | DRIVE | 드라이브 관련 오류 분류 |
| 13 | COMM | 통신/확인 실패 |
| 14 | STOP_UNKNOWN | 정지/종료 결과 미확정 |
| 15 | RECOVERY | 복구 조건 또는 완료 검사 실패 |
| 16 | VERIFY | 설정/재조회 검증 실패 |
| 17 | BACKUP | RAM 백업 ID/장치 식별 불일치 |
| 18 | VALUE | 기대 현재값 불일치 |
| 19 | QUEUE | 백업 슬롯 등 자원 한계 |
| 20 | RATE | 계측 구독/MTU/연결 조건 등 |
| 21 | AUTH | enum 정의 존재; 별도 BLE 인증 교환 명령을 의미하지 않음 |
| 22 | CANCEL | 준비/명령 취소 |
| 23 | INTERNAL | 내부 오류 분류 |

CLAIM/token은 단일 제어권과 이전 요청 재실행 방지를 위한 값이며 사용자 인증이나 암호 키가 아니다. 현재 GATT 등록에는 READ/WRITE/INDICATE/NOTIFY 속성이 있고 별도의 인증 전용 opcode는 없다. 이 문서만으로 페어링·암호화·허용 앱 인증이 구현됐다고 간주하지 않는다. Android 권한·페어링·배포 환경의 접근 통제는 별도 앱/제품 검증 항목이다.

## 첨부본 대조에서 수정한 사항과 확인 근거

첨부본의 부록 A는 소스를 확보하지 못한 상태의 미확정 설명이었다. 해당 부록을 실제 구현에 근거한 본문으로 통합했다. 추정으로 채우지 않았으며 실제 실기 미검증 항목은 그대로 남겼다.

| 첨부본의 누락·불일치 | 수정 결과 | 대조 위치(후보 source/idf_firmware/main 기준) |
|---|---|---|
| INFO bit0~5 미확정 | 기존 정의와 실행 기능을 대조해 bit0~6 및 미정의 비트 구분 | turntable_platform.c::tt_platform_info, 기존 프로토콜 정의, BLE2.1 확장 기록 |
| INFO 속도 상한 i32 표기 | 기존 규약·클라이언트의 u32로 명시 | examples/ble_client.py::connect |
| CLAIM/RELEASE 응답 및 token 미확정 | lease0, CLAIM 새 헤더token, RELEASE token0 | turntable.c::tt_receive, turntable_platform.c::tt_platform_notify |
| START/SET_SPEED/STOP 응답 누락 | 실제 추가 payload와 STOP 후 소유권 유지 설명 | turntable_platform.c::finish/tt_platform_poll/tt_platform_idle |
| STATUS opcode0 임시값 | opcode4/request_id0/현재token, age400000µs 기준으로 교체 | turntable_platform.c::tt_platform_status |
| STATUS Kotlin 헤더 검사 누락 | opcode/request_id/status/boot/비율/유효기간 검사 포함 | 같은 STATUS 직렬화 및 turntable.c::tt_snapshot |
| SET_RATIO 범위·상태 미확정 | 각각1~10000, UNINIT/IDLE/READY, RAM | turntable.c::tt_receive |
| QUERY_RESULT 형식 미확정 | 원래 추가데이터만 내포, 과거prefix 미포함 | turntable.c::tt_receive(op5) |
| 1005 구조·사용법 미확정 | notify88바이트, token0, payload48, ARM/요약/손실 제약 | ble_service.c, servo_telemetry.c |
| timeout 전부 미확정 | 코드 제한과 앱 권장 초기값을 분리 | turntable_platform.c, turntable.c::tt_fragment, ble_service.c::sender |
| RECOVER 존재 미확정 | 0x50 제한된ACTIVE phase28 및 1회 시도 조건 | turntable_engine.inc::tt_engine_execute |
| 누적 위치의 원점 불명확 | 펼친 counts와 세션 상대 회전수 구분 | turntable_platform.c::tt_platform_feedback |

검증 범위는 문서 바이트 예제·오프셋·코드 대조다. Kotlin 예제는 이번 작업에서 컴파일하거나 Android 실기로 실행하지 않았다. 원본 첨부 문서와 변경 비교 기록은 작업 폴더에 별도로 보존한다.
