# v0.5.4-sameboot-resync-rc1 후보 구현 보고

등록일: 2026-12-16. 사용자가 전달한 P4 후보 README 내용을 정리한 기록이다. 이 앱 작업공간에서 P4 소스·바이너리·호스트 시험 출력을 직접 수령하거나 독립 검증한 것은 아니다.

## 전달된 구현·검증 결과

- 실패 세션·세대·pending 슬롯·epoch와 원래 owner 반환 근거를 보존한다.
- `sameboot.c`의 coordinator, NIC 수명·slot 귀속·epoch/nonce, RX descriptor checkpoint ACK 및 PHY callback 참조를 연결한 별도 후보를 구현했다.
- 제한된 새 관찰과 기존 phase28 복원을 연결하고 최종 검증 후에만 정상 DONE으로 진행한다. 기존 정식·후보 보존본과 외부 ESP-IDF 설치본은 수정하지 않았다.
- 신규 실제 함수 기반36개 시나리오와 기존 회귀 시험을 통과했다고 보고했다. MAC/DMA/RTOS와 일부 플랫폼 I/O는 모의했으며 실제 장치 수명 종료·정지·복구 검증은 아니다.
- ESP-IDF v6.0.1/ESP32-P4 빌드 통과, 앱756,384 bytes, 파티션 여유28%로 보고했다.
- source.tar.gz, SOURCE-SHA256SUMS, changes.patch, candidate.json, 시험 로그와 실행 이미지 정보를 보존했다. 새 Git commit은 생성하지 않았다.

보고된 앱 이미지 SHA256:

```text
1aed975091d854d08130205d1eee9befd849ca4bcb1bd76e9721b18e21477c57
```

## 현재 확인된 API 개요

| 항목 | 제공된 개요 |
|---|---|
| 지원 | INFO protocol2.3, bit11(0x800). 후보 전체 features0xFFF |
| 0x56 | 저장된 관찰 조회. 새 AL/SDO 관찰 자체를 의미하지 않음 |
| 0x57 action0 | 종료·인수 및 관찰. INIT에서 SDO를 얻기 위한 상태 전환은 수행하지 않음 |
| 0x57 action1 | 관찰 성공 후 명시적 복원. mailbox·AL 전환은 복구 동작 |
| 예산 | boot당 인수1회, 관찰 성공 후 복원1회. 재접속·새 request로 초기화하지 않음 |
| 범위 | 후보가 실행된 같은 boot에서 보존한 실패에 대한 새 종료 근거 필요 |

0x50/0x51의 의미와 시도 예산은 유지한다. 새 알람·CW/목표 비영·기존 정지 조건 미충족은 거부한다. 무조건 OFF 쓰기·자동 Fault Reset·속도/게인/필터/모드 기본값 변경은 추가하지 않았다.

## 실제 장치와 후보 검증의 구분

이번 P4 작업에서 업로드·BLE 접속·시리얼 개방·복구·구동·전원 재인가는 수행하지 않았다고 보고했다. 현재 ACTIVE34335는 복구 미확인이다. 업로드 이전 실패는 새 종료 근거가 없어 UNOBSERVED이며, 업로드 이후 시험을 현재 boot 복구로 보고할 수 없다.

새 경로의 실제 DMA/PHY·지연 RX·Watchdog·종료 상한·INIT/DONE·설정 일치는 실기 미검증이다. 후보 빌드나 이미지 hash를 현재 탑재본 식별로 대체하지 않는다.

## 통합 계약 수령

2026-12-16 [통합 Android 명세](android_ble_integrated_v0_5_4_2026-12-16.md)를 추가로 수령했다. 원문은 그대로 보관하며 SHA256은 `5470d3a2622e2cc00ebac629a8ad5ea32bf2a3f50fadb1d85aa56cba447deba7`이다. 아래 계약 요청 목록은 수령 전 이력이다. 실제 앱 연동 범위는 [Android 연동 기록](../ac_servo_sameboot_integration_2026-12-16.md)에 정리한다.

## 수령 전 계약 요청 이력

처음 받은 내용은 후보 README였으며 아래 통합 명세의 본문을 추가 요청했다.

```text
/Users/changu/Documents/ChatGPT/misumi/GMTTurn/T_ETH_Lite_EtherCAT/applications/turntable-standalone/v0.5.4-sameboot-resync-rc1/docs/Android_BLE_2.2_통합_인터페이스_명세서.md
```

필수 계약은 다음과 같다.

1. 0x56 요청·응답의 정확한 길이, schema·필드 오프셋과 형식, 유효성·출처·시각, 상태·적격·실패 사유 값.
2. 0x57 action0/1의 정확한 payload. 기대 boot/session/저널 세대/epoch 및 nonce 등 결속 필드가 있다면 해당 배치와 값의 출처.
3. action별 접수·진행·거부·완료·실패 응답과 timeout, QUERY_RESULT 및 미확정 결과 처리, 단계 재개와 중복 요청 규칙.
4. 인수와 복원의 개별 예산·허용 상태·거부 조건·정상 종료 증거.
5. 길이·헤더·payload를 검증할 수 있는 합성 요청/응답 HEX.

README의 API 이름과 action 설명만으로 신규 바이트 배치를 추정하지 않았다. 추가 수령한 정확한 계약을 기준으로 별도0x56/0x57 파서를 사용하며 기존0x50/0x51 파서와 시도 예산을 재사용하지 않는다.
