# Android v0.5.9 절차 구현·검증 실행 기록

2026-12-16. 사용자가 「절차대로 진행해 보자」로 [전체 검증 절차](ac_servo_android_power_cycle_validation_plan_2026-12-16.md)를 승인했다. 현장 담당자는 앱 준비 안내 후 P4·드라이브 전체 전원 재인가와 실제 정지·이상 여부 확인이 가능하다고 답했다.

## 승인된 시험 범위

튜닝 8개·감속비 보존, 필요한 명시적 초기화 또는 복구, 새 모드 조회 및 필요한 8→3 전환, 확인된 LEGACY에 한한 20SDO 전환, 설정 비교 후 비구동 준비, 정상 방향 출력축 5rpm의 약 3초 단일 START→STOP을 대상으로 한다. 현재 시험 프로필은 STATUS 기반이며 1005 ARM/SUMMARY를 추가하지 않는다. Fault Reset·추가 리셋·공장 초기화·영속 설정 저장·반복 START를 실행하지 않는다.

제품 정상 CW는 기존 BLE 음수 지령을 유지한다. 출력축 5rpm은 i32 LE `C0 B4 B3 FF`이며 실제 감속비로 모터 상한을 사전 검사한다.

## 앱 구현

- bit14 명시적 INITIALIZE의 적격 FAULT·ACTIVE 경로와 실패/미확정 시 boot별 재시도 차단을 추가했다. 실제 최종 응답·새 STATUS·새 `0x51`을 확인한다.
- 명시적 RECOVER와 `0x52` MODE_READ, `0x53` MODE_PV, `0x54` PDO_MAP, `0x55` PREPARE_OFF를 추가했다. 현재 기대값·valid·결과 code·쓰기 수·INIT/DONE·정상 transport를 검사하고 쓰기 후 독립 재조회한다.
- 기본 자동 복구·STOP11 자동 초기화를 끄고, 기본/설정 탭에 명시적 단계 UI를 배치했다. 설정 자동 READ도 끄며, 튜닝 모드와 PV3 운전 모드를 구분한다.
- `0x55`를 요청하면 SDO 컨텍스트를 잠그고, 검증에 성공한 경우에만 준비 완료로 표시한다. 미확정 준비에서는 START를 차단한다. 성공 STOP 후 설정을 다시 조회할 수 있다.
- 독립 GET_RATIO 조회를 추가했다. 8개 튜닝 파라미터 쓰기·기본값 적용은 이번 절차에 포함하지 않는다.

## 모의 검증

전체 Flutter 테스트 532개 통과. 컨트롤러 244개, 신규 준비 UI 10개 및 신규 응답/초기화 저장소 12개를 포함한다. 수정 소스와 테스트, 실기 러너의 정적 분석 이상 없음.

별도 실기 전송 감사 테스트는 기준선 프로필 15개, 전원 후 프로필 16개, 동일 boot 재개 프로필 16개가 통과했다. 거부 명령의 버퍼가 다음 전송에 섞이지 않으며, 허용하지 않은 설정·리셋·반복 운전과 잘못된 payload를 전송 전에 차단한다.

원시 로그: `build/v059_all_tests.txt`, `build/v059_analyze.txt`, `build/v059_audit_baseline_tests.txt`, `build/v059_audit_postpower_tests.txt`.

## 실기 실행 방식과 현재 상태

Android 러너 `build/v059_validation_probe.dart`는 제품 앱과 같은 공개 컨트롤러 메서드를 사용한다. UI 버튼 연결은 위젯 시험으로, 실제 GATT/장치 흐름은 Android 실기 러너로 각각 확인한다. 이 방식으로 시험한 결과를 제품 화면의 모든 수동 조작·그래프/50Hz 전체 계측까지 검증했다고 확대하지 않는다.

기준선 프로필은 INITIALIZE·모드/PDO 적용·준비·START·STOP을 전송하지 않는다. 현재 안전한 IDLE/READY·DONE에서 설정 8개와 GET_RATIO, 모드/PDO 조회를 기록하고 B0를 앱 저장소에 보존한다. 전원 후 프로필은 새 P4 boot를 요구하며, B1/B2/B3를 B0와 비교한다. B2는 `0x55` 전에 끝낸다.

운전 시 주기 폴링을 끄고, 개별 STATUS 읽기 제한시간을 1초로 설정한다. START 최종 RUNNING 응답을 수신한 시점에 독립적인 3초 STOP을 예약하고, 1.7초 이후에는 새 상태 읽기를 시작하지 않는다. 예정·요청·ATT 전송 시작·완료 시각을 기록한다. 종료 처리에서도 예약한 단일 STOP의 결과를 기다리고, RELEASE 후 새 owner0/token0까지 확인한 경우에만 전체 소프트웨어 성공으로 기록한다. 실제 정지는 현장 확인이 별도로 필요하다.

현재 P4 탑재 버전·SHA256 확인을 요청했으며 아직 값을 수령하지 않았다. 아래 실기의 INFO는 protocol2.3/features0x7FFF이며 명세의 기능 계약과 일치하지만, INFO만으로 정확한 이미지 hash를 확정하지 않는다.

## 실제 Android 검증 결과

실제 시각은 Android 로그의 2026-12-16 시각이다. 사용자는 시험 시작 전에 전원 재인가 완료·모터/출력축 정지·이상 없음을 답했다. 시험은 전체 전원 재인가 1회, 명시적 INITIALIZE 1회, 모드 변경 1회, PDO 적용 1회, 비구동 준비 `0x55` 1회, START 1회, STOP 1회이다. 중간 전송 오류를 보존하고, 같은 boot에서 아직 실행하지 않은 구간을 이어 검증했다. **시험 후 실제 정지·이상 여부에 대한 현장 답변은 아직 대기 중이다.**

| 단계 | 확인 결과 |
|---|---|
| 전원 전 B0 | boot15046052068276640531, 최초 DONE38223. 설정 8개·감속비 조회, 6060/6061=3/3, 목표 PDO / code0·쓰기0 확인. 조회 후 DONE38388, RELEASE 및 owner0/token0 확인 |
| 전체 전원 재인가 | 사용자가 전체 전원 재인가 및 시험 전 실물 정지·이상 없음을 확인. 새 P4 boot8067382496472907145, INFO2.3/features0x7FFF |
| 초기 진단 | 새 boot의 UNINIT0, 이전 DONE38388 확인. seed 미준비에 따른 effective fault와 raw fault를 구분했으며 보호를 지우지 않음 |
| 명시적 초기화 | `0x10` request4의 실제 최종 COMPLETED/OK·IDLE/evidence7, 새 `0x51` DONE38418·슬롯/보호 정상 확인. 초기 저널은 DONE이었으므로 `0x50`은 보내지 않음 |
| B1 보존 | 전원 전 B0 대비 설정 8개와 10:1 감속비 모두 일치 |
| 모드3 | 새 MODE_READ에서 8/8 확인. `0x53` request21 payload `08`로 승인된 PV3 변경 1회 수행. 모드 valid0x0F에는 write_attempted가 포함됨. 독립 `0x52` request23에서 3/3·valid7, DONE38613 확인 |
| PDO | LEGACY1 조회 → `0x54` request31 payload `01`에서 CONVERTED6·쓰기20·DONE38658 확인 → 독립 payload `00` request33에서 MATCHED0·추가 쓰기0, DONE38673 확인 |
| 첫 B2 조회 중단 | READ6083 request35는 정상 완료. 다음 READ6084 request36은 Android ATT GATT_UNLIKELY14로 중단. 해당 요청의 ACCEPTED·최종 응답은 없음. 이 실행에서는 `0x55` / START / STOP을 발행하지 않음 |
| 독립 상태 확인 | 15:32 새 INFO/STATUS 읽기에서 같은 boot·IDLE/evidence7·owner0 확인. 후속 캐시 `0x51`에서 DONE38688·내부 owner0·슬롯0·quarantine/raw/effective fault0 확인 |
| 전송 보완 확인 | 협상 MTU256, 명령 패킷 상한 232바이트. 40바이트 단일 패킷으로 전송한 CLAIM·`0x51`·RELEASE의 ATT 및 논리 결과 성공. 새 SDO READ는 43바이트 단일 패킷으로 전송 |
| 동일 boot 재개 | 새 컨텍스트에서 DONE·슬롯·보호·IDLE을 독립 검증. 재개 프로필은 `0x10` / `0x50` / `0x53` / PDO 적용을 허용하지 않음. B2 전체 조회와 모드3·목표 PDO 확인 후 최초 `0x55`로 진행 |
| 비구동 준비 | `0x55` 최종 OK, 모드3/3·target matched·communication flag, READY4/evidence7·DONE39006·슬롯/보호 정상 확인 |
| 단일 START | 제품 정상 5rpm, BLE 출력축 -5,000,000 micro-rpm(payload `C0B4B3FF`). 모터 목표 raw -6990507(10:1에서 약 -50rpm). START 최종 RUNNING 확인 |
| 운전 피드백 | 같은 boot/session11736912114371215158의 서로 다른 STATUS 6개에서 WKC3·오류0·CW000F·SW0637 확인. 이 중 러너 직접 관찰 루프는 5개. 실제 속도와 위치 차분 부호는 음수이며, 루프의 위치 차분은 -9239708 counts |
| 단일 STOP | RUNNING 최종 수신 후 3.003320초에 STOP 요청. ATT 전송 시작은 요청 약 3.047ms 뒤. `0x23` request22의 최종 OK·READY4/evidence0x0F, 새 `0x51` DONE39047·슬롯/보호 정상 확인 |
| B3 최종 보존 | STOP 후 설정 8개와 감속비가 B0/B1/B2와 모두 일치. 독립 MODE_READ 3/3, Mapping MATCHED0·쓰기0 확인 |
| 최종 제어권 반환 | 후속 SDO 조회 후 최신 DONE39212 확인. 15:39:08 RELEASE 완료와 새 STATUS owner0/token0 확인 후 Android 연결 종료 |
| 실제 정지 | STOP 후 현장 모터·출력축 정지 및 알람·이상음·진동 여부에 대한 확인 답변 대기 |

최종 8개 raw는 6083/6084=1398101333, 2002=0, 2101=350, 2102=160, 2103=15, 2104=84, 2004=65이다. 감속비는 10/1이다. 자동 튜닝 모드1이나 과거 관성비73으로 덮어쓰지 않았으며, `0x41` / `0x30` / EEPROM 설정 저장 / Fault Reset은 실행하지 않았다.

### 최초 전송 오류와 수정 범위

오류 요청은 boot8067382496472907145 / token1 / request36 / opcode0x40 / 6084:00이며 payload는 `846000`이다. 이전 request35 완료에서 다음 요청까지 4.758ms였고, 부적합한 token·opcode·요청 순서나 완료 전 중복 전송은 발견하지 못했다. ATT14는 Android 쓰기 오류이며 펌웨어 TT 오류14나 SDO abort로 치환하지 않는다.

기존 앱은 협상 MTU와 무관하게 31바이트 READ를 20/20/20/19바이트의 ATT 조각 4개로 전송했다. 실패 요청의 최초 ATT 전송부터 오류까지 1.182910초가 걸렸다. 개별 조각 ACK와 P4 FIRST 시각이 없으므로 문서의 1초 조립 제한 초과가 원인이라고 확정하지 않는다.

명세의 가변 조각 계약에 맞춰 협상 MTU를 사용하도록 전송을 보완했다. MTU23·구형 전송에서는 기존 분할을 유지한다. 최종 실기의 MTU256에서는 READ를 43바이트 단일 ATT 패킷으로 보냈다. 오류가 나도 작은 조각으로 재시도하거나 20바이트 fallback을 하지 않는다. 재개 시 전원·초기화·모드/PDO 설정을 반복하지 않았고, 원래 request36은 결과 미관찰로 남긴다.

### 판정 범위와 산출물

이번 실기는 전원 재인가부터 초기화·모드/PDO 변경·설정 보존·준비·단일 START/STOP까지의 **단계별 검증**이다. 최초 연속 시도는 전송 오류로 중단됐고, 수정 후 새 BLE 컨텍스트에서 이어갔다. 이를 「처음부터 한 연결에서 무오류 연속 통과」로 표현하지 않는다.

ACTIVE가 없었으므로 `0x50` 복구와 bit14의 실제 ACTIVE 복구 분기는 실기 미실시이며 모의 검증 범위이다. 1005 전체 계측·장기/부하·반복 전원·운전 중 리셋 및 정밀 속도 성능은 검증하지 않았다. 소프트웨어 종료 증거와 별도로, 시험 후 실제 정지·이상 여부는 현장 답변을 받은 뒤 판정한다.

일반 앱 entrypoint인 `lib/main.dart`로 최종 debug APK를 다시 빌드해 단말 H03124D1F00327에 설치했다(ADB Success). 자동 구동 검증 러너를 남기지 않았다. 최종 APK SHA256은 `f09703eca39c94e74cbd3d9f0a28460032123f63c622491041a72fba2f6e8f3d`이며 보존본은 `build/ac_servo_v059_normal.apk`이다.

구간별 원시 로그·JSONL은 `build/v059_baseline_*`, `build/v059_postpower_*`, `build/v059_cache_*`, `build/v059_resume_*`이다. 운전 표본·STOP 시각 요약은 `build/v059_motion_summary.json`에 있다.

첫 실패 APK는 `build/ac_servo_v059_postpower.apk`(SHA256 `fee1de4279ee0d12b30a2ce4f4fc9e7e40581e69544adfd75b26edd52eadf087`), 재개 APK는 `build/ac_servo_v059_resume.apk`(SHA256 `3a3bb2d149f98ee0827ed1e1ef482cb77454a83594a731491b1166bbb92077d4`)로 구분한다.
