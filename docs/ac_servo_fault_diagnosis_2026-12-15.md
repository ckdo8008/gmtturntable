# AC서보 FAULT / STOP NOT_READY 진단 요청

작성일: 2026-12-15. 현장 Android 앱에서 확인한 값과 펌웨어 확인 요청이다. 장치의 FAULT 복구가 완료되었다는 보고가 아니다.

후속 실기에서 CLAIM은 성공했으나 RECOVER(0x50)가 RECOVERY(15)로 실패했다. 최신 관찰값과 펌웨어 요청은 [자동 복구 실패 요청서](ac_servo_recovery15_firmware_request_2026-12-15.md)에 정리했다.

추가 읽기 전용 회신의 boot `3a91c1015f8957a0`은 이 문서의 십진 boot와 일치한다. ACTIVE33519/phase17과 관찰 진입 거부에 관한 [후속 기록](ac_servo_active33519_observation_2026-12-15.md)을 함께 확인한다.

## 현상

- BLE 연결은 성립한다. 연결 후 장치 상태 FAULT(10), 제어권 없음이 표시된다.
- 사용자가 정지 버튼을 누르면 CLAIM 후 STOP(0x23)이 전송되고 NOT_READY(11)로 거부된다.
- 정지 요청 뒤에는 STATUS의 제어권이 BLE, token=2로 확인된다. 따라서 이번 관찰에서는 CLAIM 실패가 FAULT 지속 원인은 아니다.
- 앱의 자동 INITIALIZE(0x10)는 FAULT를 확인해 전송하지 않았다. 현재 연결의 마지막 request_id는 2이며, 앱에 보존된 마지막 응답은 STOP 오류다.
- 사용자가 확인한 별도 드라이브 오류 코드는 없으며, 조회된 drive_error도 0이다. 그러나 피드백 유효 증거와 종료 증거도 모두 없다.

## 장치에서 읽은 값

Android 디버그 앱의 Dart VM 읽기 전용 조회로 현재 controller의 INFO·STATUS·최종 응답 객체를 확인했다. 실기 BLE 전문 원문 캡처는 아니다. 이 진단 과정에서 장치에 CLAIM·STOP·INITIALIZE·RECOVER·START·파라미터 쓰기를 실행하지 않았다. 위 STOP은 사용자가 앱에서 실행한 요청이다.

| 항목 | 실제 관찰값 |
|---|---|
| 광고 장치 | ECAT_TURNTABL |
| 장치 주소 | 44:BD:8D:D0:9D:2A |
| INFO 프로토콜 | 2.3 |
| INFO features | 0x000000FF |
| INFO 최대 메시지 | 220 bytes |
| boot | `4220366537464829856` |
| 앱 token / STATUS token | `2` / `2` |
| STATUS state / owner | FAULT(10) / BLE(1) |
| control session | `0` |
| evidence | 0x0000 (OFF·INIT·DONE·피드백 유효 모두 미확인) |
| snapshot_seq / feedback_us | 0 / `0` |
| age_us | 4294967295 (유효 피드백 없음) |
| Controlword / Statusword | 0x0000 / 0x0000 |
| drive_error / WKC | 0x0000 / 0 |
| target_raw / velocity_raw / position_raw | 0 / 0 / 0 |
| 감속비 | 10 / 1 |
| 최종 응답 | kind=3(ERROR), opcode=0x23, request_id=2, status=11(NOT_READY) |
| 최종 응답 prefix | `0A 01 00 00 00 00 00 00 00 00 00 00` (FAULT, BLE, evidence=0, session=0) |

INFO의 버전과 features만으로 펌웨어 commit·실행 이미지 hash·FAULT 내부 원인은 확정할 수 없다. 피드백 없는 0값은 정상 드라이브 또는 물리적 정지 확인으로 취급하지 않는다.

## 펌웨어 담당 확인 요청

1. 동일 boot의 부팅·초기화 로그에서 FAULT에 진입한 최초 단계와 실패 코드를 확인해 달라. SOEM/드라이브 검색·INIT 전이·PDO 준비·통신 실패 중 어디서 실패했는지 구분이 필요하다.
2. drive_error=0, session=0, evidence=0인 상태에서 FAULT가 유지되는 원인을 확인해 달라. STATUS만으로 드라이브 알람과 상위 제어기의 준비·보호 오류를 구분할 수 없다.
3. 읽기 전용 진단으로 journal 상태/phase, boot_journal_locked, SII fault, quarantine, recovery_attempted 및 마지막 실패 단계·코드를 제공해 달라. 우선 USB 진단 로그로 제공해도 된다. BLE 확장은 기존 INFO20·STATUS92·명령 의미를 보존하고 별도 계약을 합의한다.
4. 이 장치가 제한된 RECOVER(0x50)의 적용 대상인지 확인해 달라. ACTIVE/phase28 등 명세 조건을 충족하는지와 같은 boot의 복구 시도 이력이 필요하다. 실패한 호출도 기회를 소모할 수 있으므로 앱에서 가능성을 추측해 호출하지 않는다.
5. 적용 대상이면 사용자가 요청할 수 있는 기존 복구 절차와 성공 판정(IDLE, OFF·INIT·DONE, 새 STATUS)을 알려 달라. 대상이 아니면 원인별 정상 복구 절차 또는 펌웨어 수정이 필요하다.

## 1차 진단 당시 앱 측 처리

- FAULT와 제어권 상태를 별도로 설명하고, 오류 코드가 0이어도 피드백이 없으면 정상으로 표시하지 않는다.
- 기본/설정화면 상단에 FAULT 진단값, 상태 새로고침, 진단 정보 복사를 제공한다. 새로고침은 STATUS 읽기만 수행한다.
- 일반 초기화는 명세상 UNINIT/IDLE에서만 실행한다. FAULT에서 INITIALIZE 또는 START로 복구를 강행하지 않는다.
- RECOVER(0x50)는 일반 Fault Reset이 아니다. 현재 앱의 STOP 오류 처리에서 자동 호출하지 않는다.

근거: [BLE 2.2 통합 명세](reference/android_ble_2_2_2026-12-15.md)의 상태 정의, INITIALIZE 명령표 및 「기존 장애 복구의 Android 연동 범위」. 참고 후보인 [BLE 2.3 명세](reference/android_ble_2_3_live_telemetry_rc1_2026-12-15.md)도 같은 복구 제한을 유지한다.

## 추가 요구: FAULT 자동 복구

이후 사용자가 「폴트를 자동으로 복구해야 한다」고 명시적으로 요청했다. 앱의 호출 정책을 다음과 같이 변경한다. 기존 펌웨어 명령의 의미·내부 보호 조건은 바꾸지 않는다.

- 연결 완료 또는 STATUS에서 FAULT를 확인하면 복구 지원(INFO bit4), 최신 상태, 소유권과 진행/미확정 요청을 검사한다.
- 조건이 맞으면 장치 ID·boot별 자동 복구 시도를 먼저 영속 기록하고, BLE 제어권 확보 후 RECOVER(0x50)를 1회 요청한다. 앱 재시작·재연결로 같은 boot의 호출을 반복하지 않는다.
- 드라이브 알람, USB 등 다른 제어권, 미확정 명령, 상태 조회 또는 시도 기록 저장 실패가 있으면 자동 복구를 강행하지 않는다.
- 실제 완료 응답과 새 STATUS에서 IDLE 및 OFF·INIT·DONE을 확인해야 성공으로 표시한다. 자동 START·Servo ON·게인 쓰기·Fault Reset은 추가하지 않는다.
- RECOVER 거부·실패·타임아웃은 보존한다. 0x50의 대상이 아닌 일반 FAULT는 이 자동 호출로 해제된다고 약속할 수 없다.

펌웨어 측에는 위 실제 관찰값의 FAULT가 0x50 대상인지, 대상이 아니면 어떤 기존 복구가 필요한지 확인을 요청한다. 현재 BLE로 제공되지 않는 복구가 필요하면 자동 복구가 허용되는 원인·명령·전제 조건·완료 증거를 별도로 합의해야 한다. 임의 번호나 Controlword로 Fault Reset을 구현하지 않는다.
