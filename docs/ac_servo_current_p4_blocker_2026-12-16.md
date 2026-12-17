# 현재 P4 복구 차단 확인 및 전달 사항

2026-12-16. 사용자가 앱에서 「P4 미완료 세션 종료 필요」를 보고해 Android 단말로 실제 INFO·STATUS·PREP_STATUS를 다시 조회했다. 단말 로그 시각은01:45:45이다. 앱 자동 복구를 끈 별도 진단으로 확인했으며 이번 조회에서 실제 전송한 opcode는 CLAIM0x01, PREP_STATUS0x51뿐이다.0x50/0x56/0x57·Fault Reset·구동·설정 쓰기·P4 업로드는 실행하지 않았다. 조회 후 BLE 연결을 종료했다.

## 실제 조회 결과

| 항목 | 값 |
|---|---|
| INFO protocol | 2.3 |
| INFO features | 0x000007FF; bit11(0x800)=0 |
| P4 boot | 7970414508562534212 |
| control session | 2083350925017227236 |
| PREP_STATUS | ACTIVE34335 / phase28 |
| 보호 | quarantine1, raw/effective frame fault1 |
| transport | SOEM 있음, 내부 owner0, seed1 |
| 슬롯 | 사용1개, bitmap0x00000400, 번호10 |
| STATUS | FAULT10, evidence0 |
| PDO 유효성 | feedback_us0 / age0xFFFFFFFF; 현재 드라이브 상태 미확인 |
| 마지막 알람·SW | 0x5441 / 0x06B8; 무효 캐시이며 현재 알람으로 판정하지 않음 |
| CW·목표 raw | 0 / 0; 무효 캐시만으로 실제 정지 증명하지 않음 |
| 새 sameboot 기록 | 미지원이므로0x56을 보내지 않음 |

PREP_STATUS payload76바이트 원본:

```text
0a010000e41f22d4a08ce91c01000000011c00001f86000000000000000000000000010101010100000001010100040000010000000000000000000000000000000000000000000000000000
```

원시 앱 로그는 `build/p4_sameboot_status_probe_log.txt`, 전체 단말 로그는 `build/p4_sameboot_status_probe_device_log.txt`에 보존했다. CLAIM 후 앱 token은7이었다. BLE 연결 종료 후 최신 owner를 추가 조회하지 않았으므로 이후 owner 상태는 이 기록에서 단정하지 않는다. INFO는 정확한 빌드 버전·이미지 hash를 제공하지 않는다.

[조회값 JSON](reference/p4_live_blocker_2026-12-16.json)에는 u64 boot/session/token을 문자열로 보존했다. 원시 앱 로그 SHA256은 `0cb6bad5a355632643e7eb02bd96cfe329fb3742302fe76247e3686ae4c3d654`이다.

## 원인 구분

앱은 새 bit11 경로를 구현했으나 현재 연결 P4가 이를 광고하지 않아0x56/0x57을 사용할 수 없다. 기존0x50은 현재 quarantine·seed·잔여 슬롯 상태를 처리하는 경로가 아니므로 추가 시험 호출하지 않았다. 앱의 기존0x50 시도 기록 때문에 새 경로가 차단된 것은 아니다.

앱 제목은 ACTIVE 여부를 우선 표시해 실제 미지원 원인을 가렸다. 제목에 「P4 재동기화 기능 미지원」과 실제 protocol/features를 표시하도록 수정했다. 이 표시 수정이 장치의 FAULT나 미완료 저널을 해제하지는 않는다.

## P4 담당자 전달 요청

1. 현재 위 boot·ACTIVE34335가 그대로이며 새 bit11 API가 없는 것을 확인해 달라. 후보 README·호스트 시험 완료와 실제 탑재 상태를 구분해 달라.
2. 현재 boot/RAM/슬롯 증거와 저널 원본을 보존한 상태에서 이 기존 세션의 종료·원복을 수행할 지원 경로나 정비 절차를 판단해 달라. 기존0x50 반복, 슬롯/latch 강제 삭제, 임의 DONE 처리로 해결하지 않는다.
3. v0.5.4 후보가 탑재 전 장애의 새 종료 근거를 소급 생성하지 않는다는 제한을 유지해 달라. 후보 업로드 후 새 boot에서의 검증을 현재 boot의 복구로 보고하지 않는다. 현재 세션 정상화와 후속 후보 실기 검증을 각각 보고해 달라.
4. 정상화 결과에는 새 저널 DONE·세대, STATUS IDLE/evidence7, 필요한 새 AL/SDO 관찰과 유효성, transport 종료 증거 및 사용자 설정 원복 결과를 포함해 달라. 자동 Servo ON/옛 속도 복원은 하지 않는다.

정확한 신규 계약과 Android 연동 내역은 [동일 boot 앱 연동 기록](ac_servo_sameboot_integration_2026-12-16.md)에 있다. 현재 장치의 실제 복구 성공은 확인되지 않았다.

## 앱 검증·복원

전체 Flutter 회귀457개(패널30개 포함)와 수정 파일의 정적 분석이 통과했다. 일반 앱 entrypoint `lib/main.dart`로 debug APK를 다시 빌드해 진단 앱을 대체 설치했다(ADB Success). 일반 MainActivity 실행을 확인했으며 진단용 자동 연결 앱을 남기지 않았다.

APK SHA256은 `034dc38dfc6b65a3afe15cf42c3271b36f09f404782608c48308db2ec9088e18`이다. APK 보존본은 `build/ac_servo_p4_blocker_normal.apk`, 검증 로그는 `build/p4_blocker_full_tests.txt`, `build/p4_blocker_analyze.txt`, `build/p4_blocker_apk_build.txt`다.
