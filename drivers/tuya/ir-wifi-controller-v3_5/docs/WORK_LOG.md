# 작업 이력 — Tuya IR Wi-Fi Controller SmartThings Edge Driver

- 기간: 2026-12-12 ~ 2026-12-13
- 기준 문서: [`tuya_ir_smartthings_edge_driver_spec_review.md`](tuya_ir_smartthings_edge_driver_spec_review.md) (스펙 검토서 v0.1)
- 실측 결과 기록: [`SPEC_GAPS.md`](SPEC_GAPS.md)
- 현재 상태와 향후 계획: [`STATUS_AND_NEXT_STEPS.md`](STATUS_AND_NEXT_STEPS.md)

> 민감정보 취급: Local Key, Tuya 클라우드 토큰, 계정 정보는 이 문서와 로그에 기록하지 않았다. Device ID는 마스킹해서 적는다.

---

## 1. 초안 드라이버 검증 (2026-12-12)

### 1.1 검토 대상
- `config.yml`, `profiles/tuya-ir.yml`, `src/*.lua`(init, lan_client, tuya_protocol, ir_handler, command_store), `tests/test_command_store.lua`, `tools/inspect_tuya_dump.py`
- `tuya-local/tuyadevices.json`, `tuya-local/tuyacreds.json` (비밀값은 가린 상태로 구조만 확인)

### 1.2 Tuya export에서 확인한 내용
| 항목 | 값 |
|---|---|
| 허브 | `Smart IR`, category `wnykq`, product_id `ey1hp66jpfofo0r9`, Device ID `eb5224…kpxn` |
| 프로토콜 | `version: 3.5`, `support_local: true` |
| IP | `172.30.1.79` |
| DPS | `status`/`function`/`status_range` 모두 비어 있음 |
| 서브 기기 | 프로젝터(`infrared_projector`, 13키), 소리(`infrared_amplifier`, 8키). 둘 다 `support_local: false`이고 키 이름만 있으며 IR 데이터는 없음 |

### 1.3 초안 코드에서 발견한 문제
1. discovery 핸들러가 `try_create_device`를 호출하지 않음 → 설치해도 기기가 생성되지 않음
2. 프로토콜·IR 모듈이 모두 "미구현"만 반환함
3. `init.lua:9` `capabilities.refresh.refresh()`: attribute가 없는 capability를 호출하는 런타임 오류
4. 프로필의 `deviceId`가 `minLength: 1`인데 기본값이 `""`여서 충돌
5. healthCheck(online/offline 표시)와 `infoChanged` 핸들러가 없고, 테스트는 메모뿐이었음

### 1.4 조치
- `.gitignore` 추가: `tuya-local/`, `tuyacreds.json`, `tuyadevices.json`, `.DS_Store`가 커밋되지 않도록 막음
- 확인한 사실을 `SPEC_GAPS.md`에 기록함

## 2. LAN 식별 (2026-12-12)

| 회차 | 조건 | 결과 |
|---|---|---|
| 1차 | Mac 172.30.1.100 | 172.30.1.79 `No route to host`, TCP 6668 닫힘, UDP 브로드캐스트 없음 → 컨트롤러가 LAN에서 보이지 않음 |
| 2차 | 사용자가 컨트롤러 Wi-Fi 연결을 변경함. Mac 172.30.1.85 | ping 약 3 ms, MAC `d0:32:e7:xx:xx:xx`, **TCP 6668 열림**(6666/6667/6669/7000/80/443은 닫힘). 장치가 먼저 보내는 데이터는 없음. UDP 브로드캐스트는 30초 동안 관측되지 않음(macOS 앱 방화벽이 켜져 있었고, tcpdump는 sudo가 없어 실행 불가) |

## 3. 프로토콜 확인 — tinytuya (2026-12-12)

- 환경: 스크래치 venv, Python 3.9.6, tinytuya 1.20.0
- `cryptography`는 빌드에 실패해서, tinytuya가 지원하는 PyCryptodome 4.7.0을 대신 사용함

| 시도 | 결과 |
|---|---|
| 3.5 세션 키 협상 + AES-GCM | **성공** → Local Key와 버전 3.5 확정 |
| `status()` / `DP_QUERY_NEW` | `json obj data unvalid` (상태 조회 미지원) |
| heartbeat / `updatedps` / 수신 대기 | 빈 ACK만 옴. 기기가 먼저 보내는 DP 보고 없음 |
| tinytuya IR 자동 감지 | 실패 (두 DP 방식 모두 판별 불가) |
| `study_exit` (dp1, dp201) | 둘 다 빈 ACK |

## 4. IR 학습 테스트 (2026-12-12)

### 4.1 1차 시도 (자동 실행)
- 두 방식에 45초씩 학습 모드를 걸었으나 DP 보고가 없었음. 시작 약 32초 후 빈 프레임(오류 904)만 1개씩 옴
- 원인: 사용자에게 버튼을 누를 시점을 실시간으로 알려 줄 수 없었음 → 이 결과는 판정에 쓰지 않음

### 4.2 2차 시도 (터미널 패널에서 대화형 실행)
| 구간 | 명령 | 결과 | LED |
|---|---|---|---|
| DP 1–13 방식 | `dp1 = "study"` | DP 보고 없음, 빈 프레임 1개 | 깜박이지 않음 |
| DP 201/202 방식 | `dp201 = {"control":"study"}` | **DP 202로 학습 코드 수신** (약 14초 후) | 깜박이지 않음 |

- 학습 코드: base64 192자 → 리틀엔디언 uint16 µs 값 72개
- 헤더 8969/4532 µs, NEC 프레임(주소 `0x78`, 명령 `0x1E`, 반전 체크 통과)과 반복 코드가 들어 있음
- 결론: **이 허브는 DP 201(제어)과 DP 202(학습 결과) 방식을 쓴다**

## 5. IR 송신 테스트 — T07 (2026-12-12 23:48:51)

- 명령: `dp201 = {"control":"send_ir","head":"","key1":"1"+<학습코드>,"type":0,"delay":300}` (264바이트)
- 기기 응답: 빈 ACK만 오고 완료 보고는 없음
- **사용자 확인: 대상 기기가 반응함** → T07 통과

## 6. 드라이버 구현 (2026-12-12 ~ 13)

### 6.1 참고한 자료
tinytuya 1.20.0 소스에서 다음 부분의 동작을 그대로 옮김.
- 3.5 프레이밍: `pack_message`, `unpack_message`
- 세션 협상: `_negotiate_session_key*`
- GCM 처리 방식

### 6.2 작성·변경한 파일
| 파일 | 내용 |
|---|---|
| `src/crypto/aes.lua` | 순수 Lua AES-128 정방향 블록 암호 |
| `src/crypto/gcm.lua` | AES-128-GCM (96비트 IV, 128비트 tag, AAD, 상수 시간 tag 비교) |
| `src/crypto/sha256.lua` | SHA-256, HMAC-SHA256 |
| `src/json_compat.lua` | `st.json` → `dkjson` → 내장 JSON 순으로 사용 (Hub 밖 테스트용) |
| `src/tuya_protocol.lua` | 6699 프레임 인코딩·디코딩, retcode와 버전 헤더 제거, 세션 협상, payload 생성 |
| `src/tuya_connection.lua` | cosock TCP 영속 세션. 협상 → 수신 루프 → heartbeat → 종료 콜백. IV는 랜덤 4바이트 + 64비트 카운터 |
| `src/ir_handler.lua` | 확정된 DP 201/202 명령, base64·펄스 표 검증, 최대 1200자 제한 |
| `src/command_store.lua` | 허브별 영속 저장. 재사용하지 않는 ID, 이름 변경, 최대 50개, 복사본 반환 |
| `src/init.lua` | 허브(LAN) + 명령별 자식(EDGE_CHILD) 구조, 학습 모드 switch, 재연결 백오프, 10초 heartbeat, infoChanged, 수동 등록 discovery, 로그 마스킹 |
| `profiles/tuya-ir.yml` | 허브: `switch`(학습 모드), `refresh`, 설정 항목(IP·포트·Device ID·Local Key) |
| `profiles/tuya-ir-command.yml` | 명령 자식: `momentary` |
| `config.yml` | 이름·설명·packageKey 갱신 |
| `src/lan_client.lua` | 삭제 (connection 모듈로 대체) |
| `tests/run_tests.lua` | 단위 테스트 16개: 암호 vector, 프레임, 협상, IR, 저장소, 가상 장치를 상대로 한 연결 흐름 |
| `tests/vectors/crypto_vectors.json` | tinytuya·PyCryptodome으로 만든 기준값 (더미 키) |
| `tests/vectors/learned_nec_sample.txt` | 실측한 NEC 학습 코드 |
| `tests/test_command_store.lua` | 삭제 (`run_tests.lua`로 대체) |

### 6.3 테스트 실행 (2026-12-13)
- 처음 `brew install lua`는 실패함: `/usr/local/Homebrew`의 소유자가 다른 macOS 사용자였음. 사용자가 권한을 정리한 뒤 Lua 5.5.1을 설치함
- 첫 실행: 15개 통과, 1개 실패
  - 원인: 테스트용 가상 장치가 클라이언트 프레임을 해석하면서 장치→클라이언트용 retcode 제거 로직을 그대로 씀 → nonce 앞 4바이트가 잘림
  - 수정: `tuya_protocol.decode_frame`에 `raw` 옵션 추가(원문 그대로 반환), 가상 장치가 이 옵션을 쓰도록 변경. 드라이버의 수신 경로는 바뀌지 않음
- 재실행: **16개 전부 통과**. `luac -p`로 모든 소스 문법 검사도 통과
- 한계
  - Edge 런타임은 5.3인데 테스트는 5.5.1에서 돌림
  - `init.lua`는 `st.*` 모듈이 필요해서 Hub 밖에서는 실행할 수 없고, 문법만 검사함

## 7. Lua 구현 실기 시험 (2026-12-13)

### 7.1 준비
- `brew install luarocks` 실패: `/usr/local/var/homebrew/locks`에 그룹 쓰기 권한이 없음
- 대신 LuaSocket v3.1.0 공식 소스(lunarmodules/luasocket, sha256 `bf033aeb…cca6e`)를 받아 스크래치 폴더에서 Lua 5.5용으로 빌드함. 시스템에는 설치하지 않음
- 하네스 `tools/live_test.lua`: 드라이버의 `tuya_connection`, `tuya_protocol`, `ir_handler`를 그대로 쓰고, 소켓만 cosock 대신 LuaSocket을 씀. Local Key는 출력하지 않음

### 7.2 결과
| 단계 | 결과 |
|---|---|
| 자동 시험 (00:13:59) | 3.5 협상 422 ms, heartbeat ACK 해독, 40초 유지 → **3/3 통과** |
| 터미널 1차 (00:14:48) | `No route to host`. 직후 Bash에서는 ping과 6668 포트 모두 정상 → 기기 Wi-Fi가 일시적으로 응답하지 않은 것으로 판단 |
| 터미널 재시도: 협상·heartbeat·40초 유지 | 통과 (협상 34 ms) |
| 학습 | DP 202 수신, 192자, 72펄스, 헤더 8983/4500 µs. NEC 주소 `0x78`, 명령 `0x1E`로 이전 샘플과 같은 버튼 (타이밍만 약간 다름) |
| 송신 (00:17:07) | CONTROL_NEW ACK 수신, **대상 기기 반응 확인 (사용자 관측)** |

- 결론: **드라이버의 Lua 프로토콜·IR 코드가 실제 컨트롤러와 동작함 (6/6 통과)**
- 남은 검증: cosock 런타임, `st.*` API(`init.lua`), Hub 설치

## 8. SmartThings CLI 설치 (2026-12-13)
- Node.js가 없어서 npm 대신 GitHub 릴리스의 단일 실행 파일을 사용함
- 장비가 Intel Mac(i5-8259U)이고 3.x는 arm64만 배포 → x64를 지원하는 마지막 버전 **2.1.2**를 설치
  - 파일: `smartthings-mac-x64.tgz`
  - sha256 `e822ee5f…b974bd`, GitHub digest와 일치
- 설치 위치: `~/.local/bin/smartthings` (sudo 불필요). 이 디렉터리는 PATH에 등록되어 있지 않음
- `edge:drivers:package --build-only` 성공: 15개 파일, 17.5 KB, 비밀값 파일은 포함되지 않음

## 9. Hub 설치와 네트워크 문제 발견 (2026-12-13)
- 사용자가 터미널에서 진행
  - 로그인 → 채널 `ChangYongSil`(`be482e69-…c00a`)
  - Hub "스마트 홈 허브"(`54faf714-…925e`)를 채널에 등록
  - 업로드·설치: `edge:drivers:package . --install` 성공. Driver Id `83373747-…bd7a`, version `2026-12-12T15:30:52`. 업로드 성공 = **프로필이 서버 검증 통과**
- logcat이 Hub 주소를 `183.96.x.x:9495`(공인 IP 대역)로 잡음
- `172.30.1.1`~`254`에서 9495 포트를 스캔했지만 응답하는 기기 없음
- 사용자 확인: **Hub 랜선이 Wi-Fi 공유기가 아니라 통신사 모뎀에 연결되어 있음**
- 결론
  - Hub는 공유기 바깥(모뎀 쪽, 공인 IP)에 있고, 컨트롤러 `172.30.1.79`는 공유기 NAT 안쪽에 있음
  - 이 상태에서는 Hub에서 컨트롤러로 TCP 6668 연결을 할 수 없음
  - 스펙 §3.1 전제("동일 LAN")가 성립하지 않음
- 조치 권고: Hub 랜선을 Wi-Fi 공유기의 LAN 포트로 옮긴다

## 10. Hub 실기 동작 (2026-12-13 01:10~01:21 KST)
- Hub 네트워크 재확인
  - Hub 전원을 재시작하고 다른 LAN 포트로 옮긴 뒤에도 유선 쪽은 공인 IP(`183.96.x.x`, MAC `…30:48`)를 받음
  - 같은 Hub의 **Wi-Fi 쪽은 내부망 `172.30.1.65`**(MAC `…30:49`)에 연결되어 있음
- 기기 추가: 주변 기기 검색으로 "Tuya IR 컨트롤러" 생성. `added`/`init`/`doConfigure` 정상, 설정값 검증 경고도 정상 출력
- 처음 입력한 설정은 IP `172.30.1.98`, Device ID `eb81…oefu`로 검증된 값과 달랐음 → `No route to host`
  - 사용자가 `172.30.1.79` / `eb52…kpxn`으로 수정
- **16:19:39Z `connected to 172.30.1.79:6668 (protocol 3.5, id eb52…kpxn)`**
  - 이후 10초 주기 heartbeat가 유지됨 → Hub에서 컨트롤러로의 연결(Wi-Fi 경유)이 동작함
  - 드라이버 런타임 확인: cosock, `st.json`(또는 fallback), 순수 Lua GCM이 Hub에서 동작
- 학습 모드 switch
  - 1차: 1.7초 만에 DP 202 수신 → `invalid pulse table`로 거부되고 학습이 종료됨
  - 2차: 30초 동안 코드 없음 → 시간 초과
- 로그 마스킹: Device ID는 가려지고 Local Key는 출력되지 않음
- 수정 (로컬 반영, Hub에는 아직 재설치 안 함)
  - `ir_handler.inspect_code`: 최소 8펄스 기준을 추가하고, 거부할 때 길이·바이트 수·앞 4개 펄스를 로그에 남김
  - `init.handle_dps`: 잘못된 코드를 받으면 학습을 끝내지 않고 `study`를 다시 보내 시간 초과까지 계속 대기
  - 단위 테스트에 NEC 반복 프레임 거부 케이스 추가 → 16/16 통과, 패키지 오프라인 빌드 성공
- 재설치 (16:22:29Z): `edge:drivers:package . --channel … --hub …` → version `2026-12-12T16:22:29.312523928`
  - 16:22:32Z 이전 드라이버 종료 → 16:22:38Z 새 버전 시작
  - `init` 시점에 저장된 설정으로 **자동 재연결 성공**(`connected to 172.30.1.79:6668`)
  - 기존 기기(`41ea7627…`)와 설정이 그대로 유지됨
- 학습 재시험 (16:23:30Z): 13초 뒤 `learned ir-1: 72 pulses, header 8956/4532 us` → 자식 기기 "IR 명령 1" 생성
  - 16:24:02Z, 16:24:05Z push 두 번 → `sent to hub`, **대상 기기 반응 확인**
  - 이로써 Hub 기준 T05~T07(학습·저장·송신)을 확인함

## 11. 구조 변경: 리모컨별 기기 + 명령 목록 (2026-12-13)
- 사용자 요구: 학습할 때마다 명령 하나당 기기가 생기면 안 됨
- 선택한 구조: **리모컨(대상 기기)당 자식 기기 1개**, 그 안에 학습한 명령을 목록으로 둠
- 표준 capability `mode`(v1, live)를 확인함: `setMode(mode)`, `supportedModes`, detailView·자동화 모두 list 형태
- 구현
  - `command_store`를 v2로 변경: remotes(`rc-N`) + commands(`ir-N`, remote, name, payload)
    - 같은 리모컨에서 같은 이름이면 덮어씀. 이름은 32자로 자름. 리모컨 최대 10개, 명령 최대 60개
    - v1 데이터를 마이그레이션하고, 기존 v1 자식(momentary)은 삭제할 때까지 계속 동작
  - Hub 설정에 `learnRemote`(학습 대상 리모컨), `learnCommand`(명령 이름) 추가
    - 비우면 각각 "기본 리모컨", "명령 N"으로 저장
  - 새 프로필 `tuya-ir-remote.v1`
    - `mode`: 명령 목록이며, 선택하면 송신
    - 설정 `deleteCommand`: 이름으로 명령 삭제
    - 자식 이름을 바꾸면 리모컨 이름이 바뀌고, 자식을 삭제하면 리모컨과 그 명령이 함께 지워짐
- 단위 테스트 17/17 통과, 오프라인 패키지 빌드 성공- v2 Hub 설치 (16:30:49Z) 후 시험
  - 기존 v1 자식 "IR 명령 1" 삭제됨 (removed 정상 처리)
  - 학습 설정을 비운 채 학습 (16:32:13Z) → 4초 뒤 `'기본 리모컨' / '명령 1'` 저장 (76 pulses)
    - 자식 "기본 리모컨" 생성, `supportedModes = ["명령 1"]`, mode = "대기"
  - 아직 안 한 시험: 목록에서 송신(setMode), 두 번째 명령 추가, 리모컨·명령 이름 지정  - 16:33:03Z "기본 리모컨"에서 목록으로 '명령 1' 송신(setMode) → `sent to hub` 확인
  - 16:33~16:36Z 학습 5회 시도(대상 'Yamaha sr-b20a' 설정 반영 확인) → **DP 202가 한 번도 오지 않음**
    - 자식 기기가 생기지 않은 원인은 학습 실패. 리모컨 이름 처리 문제가 아님
    - 수신 루프는 살아 있음 (receive timeout이 없음)
    - 의심 원인
      - 송신 직후 hub의 study 재진입 문제
      - exit/study 연속 전송
      - 해당 리모컨 신호 미지원
      - 같은 코드 재학습 시 DP 미보고
  - 대응 (16:37:10Z 설치)
    - 모든 DP 보고를 길이만 info 로그로 남김 (코드 본문은 출력하지 않음)
    - `study_exit` 후 0.5초 기다렸다가 `study`를 보냄- 16:40Z 재시험
  - 1회차: `DP report: 202=<192 chars>` → `'Yamaha sr-b20a' / '명령 1'` 학습, 리모컨 자식 생성
  - 2회차: DP 보고가 전혀 없음 (16:40:32~16:40:49, 사용자가 해제)
  - **패턴:** 지금까지 성공한 학습은 전부 "새 TCP 세션의 첫 학습"이었음
    - 16:20, 16:23, 16:32, 16:40이 모두 드라이버 재시작이나 재연결 직후
    - 같은 세션에서 두 번째 학습은 한 번도 DP 202가 오지 않음
    - DP 201 ack도 보고되지 않음
  - 대응 (16:42:06Z 설치): 학습을 시작할 때마다 기존 연결을 끊고 새 세션으로 협상한 뒤 `study`를 보냄- 16:46~16:47Z 재시험 (학습마다 재연결하는 버전)
  - 16:46:51 학습 → `'Yamaha sr-b20a' / '명령 2'` 성공. 이때는 4.5분 된 기존 연결이었음
  - 16:47:06, 16:47:28, 16:47:38 세 번은 새 연결이었는데도 코드가 오지 않음
    - 이 세 번은 재연결에 1.2~1.4초가 걸림 (평소 0.1초)
  - **"세션당 1회" 가설은 틀림**
  - 성공 패턴 재정리: 성공한 학습은 모두 직전 성공으로부터 4분 이상 지난 뒤였음
    - 6.5분(16:40→16:46), 8분(16:32→16:40), 8.5분(16:23→16:32)
    - 직전 성공 후 1~4분 안의 시도는 연결 상태와 관계없이 전부 실패
  - 다음 단계: Mac(tinytuya)에서 같은 연결·study만·새 연결 조건으로 연속 학습 시험 (`repeat_study.py`)- Mac 연속 학습 시험 (`repeat_study.py`, 01:53~01:54 KST)
  - 결과: R1=O, R2=X, R3=O, R4=X
    - R1 (exit→study): 성공
    - R2 (exit→study): 실패
    - R3 (study만): 성공, 204 chars
    - R4 (새 연결, exit→study): 실패
  - 각 라운드는 study_exit로 끝남. 실패한 R2·R4는 모두 **"이미 학습 밖인 상태에서 study_exit를 한 번 더 보낸 뒤" study**를 보낸 경우
    - R1은 앞선 exit에서 몇 분이 지나 있었음
  - 연결 여부(R4 새 연결)와는 관계없음 → 원인은 중복 study_exit로 판단
  - Hub 실패 기록과도 일치: 드라이버는 매번 "종료 시 exit + 시작 시 exit→study"로 exit을 중복해 보내고 있었음
- 수정 (16:55:45Z 설치)
  - 학습을 시작할 때 `study`만 보냄. 종료할 때 보내는 `study_exit`은 그대로 둠
  - 학습마다 재연결하던 코드와 0.5초 대기를 제거함- **연속 학습 확인 (study만 보내는 버전)**
  - 16:58:31 → 명령 3 (2초)
  - 17:00:09 → 명령 4 (3초)
  - 17:00:13 → 명령 5 (3초)
  - 명령 4 저장 1.6초 뒤 시작한 학습도 바로 성공 → 연속 학습 문제 해결
  - 목록 = 명령 1~5, 리모컨 자식은 1개로 유지 (사용자 요구 충족)

## 12. UI 개선: 학습 버튼 이름, 고정 버튼, 명령 이름 편집 (2026-12-13)
- 요청
  1. 학습 스위치 이름을 "학습"으로 변경
  2. 컨트롤러에 고정 학습 버튼 추가 (전원, 볼륨 +, 볼륨 -, 음소거). 누르면 바로 학습
  3. 리모컨 기기에도 고정 송신 버튼 추가
  4. 학습한 명령의 이름 편집
- 구현
  - device presentation(`presentation/*.json`)을 만들고 JSON patch로 표준 capability 라벨을 바꿈
    - 컨트롤러 vid `5e76be2a-6a24-3b2a-8557-752b9538e514`
      - 학습 / 학습: 전원 / 학습: 볼륨 + / 학습: 볼륨 - / 학습: 음소거 / 다시 연결
    - 리모컨 vid `5e4f067b-17e6-322d-b1f7-25ec60396e34`
      - 전원 / 볼륨 + / 볼륨 - / 음소거 / 명령
    - 두 프로필 모두 `metadata.mnmn/vid`로 연결
  - 컨트롤러 프로필: 컴포넌트 `learnPower`, `learnVolumeUp`, `learnVolumeDown`, `learnMute` (momentary)
    - 누르면 `start_learning(name)` 실행
    - 학습 대상 리모컨은 기존 설정 `learnRemote`를 따름
  - 리모컨 프로필: 컴포넌트 `power`, `volumeUp`, `volumeDown`, `mute` (momentary)
    - 누르면 같은 이름의 명령을 송신. 학습 전이면 경고 로그만 남김
    - 고정 명령도 일반 명령 목록(`mode`)에 함께 표시되어 루틴에서 쓸 수 있음
  - 명령 이름 편집: 리모컨 설정에 `renameFrom`/`renameTo`를 추가하고, 두 칸이 모두 채워지면 적용
    - 같은 이름이 이미 있으면 거부
  - `src/fixed_keys.lua`에 고정 키 정의를 모음
- 단위 테스트 19/19 통과
- 17:16:29Z Hub 설치: 기존 두 기기에 새 컴포넌트와 vid가 자동 반영됐고, 시작 오류는 없음
- 앱 화면과 버튼 동작은 사용자 확인 대기

## 13. 커밋 (2026-12-13)
- 지금까지의 드라이버, 테스트, 도구, 문서를 Git에 첫 커밋함
- `tuya-local/`(Local Key, 클라우드 토큰 포함)은 `.gitignore`로 제외함. 커밋 전에 민감 값이 포함되지 않았는지 검사함

## 14. 디렉터리 재배치 (2026-12-13)
- 레포를 여러 드라이버와 도구를 담는 구조로 바꿈 (`docs/REPO_DESIGN.md`)
  - 드라이버: `drivers/tuya/ir-wifi-controller-v3_5/`
    - 옮긴 것: `config.yml`, `profiles/`, `presentation/`, `src/`, `tests/`
    - 드라이버 문서와 원 스펙은 `docs/`로 옮김
  - 도구: 루트 `tools/`에 둠
- 이 문서의 이전 절에 나오는 `src/...`, `tests/...` 경로는 드라이버 디렉터리 기준임
- 테스트와 도구가 스크립트 위치를 기준으로 경로를 찾도록 고침. 어느 디렉터리에서 실행해도 19/19 통과함
- `packageKey`는 그대로이므로 Hub에서는 같은 드라이버로 인식됨
- 개인정보 원본(`tuya-local/`의 두 파일)은 비공개 저장소 erebor의 `smarthome/tuya/`에 커밋함

## 15. v1.1.0: 리모컨 UI 개편 (2026-12-13)
- 사용자 요구
  1. 볼륨 −/+/음소거를 한 줄에
  2. 방향키 고정 항목
  3. 커스텀 명령 이름을 화면에서 변경
- 시험 기기("UI 시험")로 앱 화면을 두 차례 확인함(iOS). 결과는 FEATURES.md의 "UI 시험 결과"
  - `keypadInput` → 원형 방향키로 표시됨
  - `tvChannel` → [+][−] 한 줄로 표시됨
  - 커스텀 textField → 입력한 이름이 명령으로 도착함
  - stepper → 숫자가 보이고 누름 하나가 유실됨 → 쓰지 않음
- 정확한 [음소거 | − | +] 한 줄은 앱이 지원하지 않아서, 볼륨 [+][−] 한 줄 + 음소거 한 줄로 구성함
- 롤백 대비
  - 1.0.0을 태그 `tuya-ir-v1.0.0`(471e8ff)으로 남김
  - 작업은 브랜치 `feature/tuya-ir-ui-v1.1`에서 함
  - 프로필 이름과 저장소 구조를 유지해서, 태그로 되돌려 다시 설치하면 1.0 화면으로 돌아감
- 구현
  - `fixed_keys.lua`: 키 12개. 키마다 송신 방법을 하나씩 정함(button / channel / keypad)
  - `init.lua`: sendKey, channelUp/Down, setText 핸들러 추가. learnKey 목록, 편집 대상 저장(persist), 고정 키 이름 보호. `DRIVER_VERSION = 1.1.0`
  - 커스텀 capability: `winterschool45697.irTextInput`(사용), `winterschool45697.irVolumeStep`(시험용, 미사용)
  - 새 device presentation: 컨트롤러 `ec4f5f36-8b2b-36ce-a738-e796604ae20a`, 리모컨 `e33f81a4-4745-3f1f-9e26-5dfa15d5928e`
  - 단위 테스트 20/20 통과
- Hub 설치
  - 10:14:48Z 버전을 설치함
  - 세 기기(컨트롤러, Yamaha, BENQ)에 새 컴포넌트와 vid가 반영됨
  - Yamaha의 편집 대상 목록은 `명령 1~6`으로 확인됨. 방향키는 학습 전이라 활성 키가 없음
- 시험용 "UI 시험" 기기는 프로필이 패키지에서 빠졌으므로 앱에서 삭제해야 함
- Hub 동작 확인 (CLI로 명령 전송, 10:17Z): 모두 의도대로 처리됨
  - 편집 대상 선택 → 이름 변경 `명령 6 → 시험 이름` → 원래대로 복구. 공백 제거 확인
  - 고정 키 이름(`전원`)으로 바꾸려 하자 거부됨
  - 학습 안 된 방향키 UP → 경고만 남김
  - 볼륨 [+] → `볼륨 +` 송신, [−] → `볼륨 -` 송신
  - 고정 키 학습 `위` → 학습 시작(대상 BENQ), 30초 시간 초과 후 스위치 off, 목록은 `대기`로 돌아옴
- 앱 화면 확인은 사용자 확인 대기

