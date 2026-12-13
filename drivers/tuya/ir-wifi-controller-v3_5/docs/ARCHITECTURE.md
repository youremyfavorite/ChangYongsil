# 아키텍처: Tuya Smart IR (LAN 3.5) Edge 드라이버

- 기준일: 2026-12-13
- 드라이버 버전: Hub 설치본 `2026-12-12T17:16:29` (packageKey `tuya-ir-wifi-controller`)
- 관련 문서: [REPO_DESIGN.md](../../../../docs/REPO_DESIGN.md) · [FEATURES.md](FEATURES.md) · [SPEC_GAPS.md](SPEC_GAPS.md)

## 1. 시스템 구성

```mermaid
flowchart LR
  subgraph Cloud["SmartThings Cloud"]
    APP["SmartThings 앱<br/>(화면: device presentation)"]
    ROUT["Routines"]
  end
  subgraph LAN["집 LAN (KT 공유기 172.30.1.0/24)"]
    HUB["SmartThings Hub<br/>Edge 드라이버 (Lua 5.3, cosock)"]
    IR["Tuya Smart IR 컨트롤러<br/>wnykq · 172.30.1.79:6668<br/>LAN 프로토콜 3.5"]
  end
  APPL["가전 (Yamaha SR-B20A 등)"]

  APP -- 명령/상태 --> HUB
  ROUT -- 명령 --> HUB
  HUB -- "TCP 6668, AES-128-GCM<br/>DP 201 쓰기 / DP 202 보고" --> IR
  IR -- 적외선 --> APPL
```

- **Hub와 컨트롤러 사이:** Hub는 Tuya 클라우드를 거치지 않고 컨트롤러와 **LAN에서 직접** 통신합니다.
- **클라우드를 쓰는 부분:** 앱 화면과 Routines 명령은 SmartThings 클라우드를 거쳐 Hub로 전달됩니다.
- **동시 연결:** 컨트롤러는 동시에 여러 LAN 세션을 받습니다. Hub 드라이버와 Mac의 tinytuya가 함께 연결된 상태에서도 DP 202 보고가 양쪽에 모두 전달됐습니다(2026-12-13 실측).
- **연결 경로:** Hub의 유선 인터페이스는 공인 IP를 받는 구성입니다. 컨트롤러로의 연결은 Hub Wi-Fi 인터페이스(172.30.1.65)를 거쳐 성립합니다(WORK_LOG 9~10절).

## 2. 기기 모델

```mermaid
flowchart TB
  C["컨트롤러 기기 (LAN)<br/>profile tuya-ir-controller.v1"]
  R1["리모컨 기기 (EDGE_CHILD)<br/>key rc-1 · profile tuya-ir-remote.v1"]
  R2["리모컨 기기 (EDGE_CHILD)<br/>key rc-2"]
  L["레거시 명령 기기 (EDGE_CHILD)<br/>key ir-N · profile tuya-ir-command.v1"]
  C --> R1
  C --> R2
  C -.v1 데이터만.-> L
```

| 기기 | 컴포넌트 → capability (앱 라벨) | 설정 |
|---|---|---|
| 컨트롤러 | `main`: `switch` ("학습"), `refresh` ("다시 연결")<br/>`learnPower` / `learnVolumeUp` / `learnVolumeDown` / `learnMute`: `momentary` ("학습: 전원" 등) | IP, TCP 포트, Device ID, Local Key(password), 학습 대상 리모컨, 학습할 명령 이름 |
| 리모컨 | `main`: `mode` ("명령", 목록 = 학습한 명령 이름)<br/>`power` / `volumeUp` / `volumeDown` / `mute`: `momentary` ("전원" 등) | 이름 바꿀 명령, 새 이름, 삭제할 명령 이름 |
| 레거시 (v1) | `main`: `momentary` | 없음 |

- **라벨 한글화:** 표준 capability 라벨은 device presentation의 JSON patch(`/0/label` replace)로 바꿉니다. 원본은 `presentation/*.json`에 있습니다.
- **`switch`의 의미:** 대상 가전의 전원이 아니라 **컨트롤러의 학습 모드**를 나타냅니다. IR 송신은 가전에 신호가 닿았는지 확인할 수 없습니다. 그래서 드라이버가 실제로 아는 상태만 표시합니다.
- **실행 시점의 데이터:** 모든 실행 상태와 저장소는 **컨트롤러 기기**에 붙어 있습니다. 리모컨 기기는 `get_parent_device()`로 컨트롤러의 저장소와 연결을 사용합니다.

## 3. 모듈 구조

```mermaid
flowchart TB
  subgraph HubOnly["Hub 전용 (st.*, cosock)"]
    INIT["init.lua<br/>수명주기 · capability 핸들러 · 타이머 · 자식 기기"]
  end
  subgraph Pure["순수 Lua (Mac에서 단위 테스트)"]
    CONN["tuya_connection.lua<br/>세션 · 수신 루프 · heartbeat"]
    PROTO["tuya_protocol.lua<br/>프레임 · 세션 키 · payload"]
    IRH["ir_handler.lua<br/>DP 201/202 · 코드 검증"]
    STORE["command_store.lua<br/>리모컨·명령 저장소"]
    FIX["fixed_keys.lua"]
    JSON["json_compat.lua"]
    subgraph CR["crypto/"]
      AES["aes.lua"]; GCM["gcm.lua"]; SHA["sha256.lua"]
    end
  end
  INIT --> CONN & IRH & STORE & FIX
  CONN --> PROTO & JSON
  PROTO --> GCM & SHA
  GCM --> AES
  IRH --> JSON
```

| 모듈 | 책임 | 주요 API | 외부 의존 |
|---|---|---|---|
| `init.lua` | SmartThings 수명주기(added/init/infoChanged/removed), capability 핸들러, 연결·학습 타이머, 자식 기기 생성·갱신, 로그 마스킹 | `Driver(...)` 등록 | `st.driver`, `st.capabilities`, `cosock`, `log` |
| `tuya_connection.lua` | TCP 연결, 3.5 세션 협상, 수신 루프, DP 쓰기, heartbeat, 종료 통지 | `Connection.new{socket, spawn, log, host, port, device_id, local_key, on_dps, on_close}`, `:connect()`, `:send_dps(dps)`, `:heartbeat()`, `:close(reason, silent)` | socket과 spawn을 주입받음 (Hub: cosock, Mac: LuaSocket·fake) |
| `tuya_protocol.lua` | 6699 프레임 인코딩·디코딩, 버전 헤더, 세션 키 유도, control/heartbeat payload, DPS 추출 | `encode_frame`, `decode_frame(key, data, raw)`, `parse_header`, `negotiation_step3`, `derive_session_key`, `control_payload`, `heartbeat_payload`, `extract_dps` | crypto |
| `ir_handler.lua` | 학습·송신 DP 값 생성, 학습 코드 검증·요약 | `study_start_dps`, `study_exit_dps`, `send_dps(code)`, `learned_code(dps)`, `inspect_code(code)`, `base64_decode` | json |
| `command_store.lua` | 리모컨·명령 CRUD, ID 발급, 이름 정규화, v1 마이그레이션 | `add_remote`, `find_remote_by_name`, `rename_remote`, `delete_remote`, `put_command`, `find_command`, `rename_command`, `delete_command`, `command_names`, `default_command_name`, `get`/`delete`(v1) | device 필드 API만 사용 |
| `fixed_keys.lua` | 고정 키와 컴포넌트·이름 대응표 | `by_component`, `by_learn_component`, `by_name` | 없음 |
| `json_compat.lua` | JSON 구현 선택 (`st.json` → `dkjson` → 내장) | `encode`, `decode` | 선택적 |
| `crypto/*` | AES-128 블록 암호, GCM, SHA-256·HMAC | `aes.expand_key/encrypt_block`, `gcm.encrypt/decrypt`, `sha256.digest/hmac` | 없음 (Lua 5.3 정수·비트 연산) |

### 3.1 의존성 원칙
- `init.lua`만 SmartThings API를 직접 씁니다. 나머지 모듈은 인자로 받은 객체(device 필드 API, socket, spawn, log)만 씁니다. 그래서 `tests/run_tests.lua`에서 가짜 객체로 바꿔 끼울 수 있습니다.
- 암호 모듈은 PyCryptodome·tinytuya로 만든 기준값과 바이트 단위로 같은 결과를 냅니다(`tests/vectors/crypto_vectors.json`).

## 4. 통신 계층 (Tuya LAN 3.5)

### 4.1 프레임
```
prefix 0x00006699 | reserved(4)=0 | seq(4) | cmd(4) | len(4)    ← header 18 bytes
iv(12) | ciphertext | tag(16) | suffix 0x00009966               ← len = 12 + |ct| + 16
AAD = header[4..18)
```
- 암호: AES-128-GCM. IV는 세션마다 새로 뽑은 4바이트 salt와 8바이트 카운터를 이어 붙입니다. 같은 세션 키로 IV가 반복되지 않습니다.
- 버전 헤더 `"3.5" + 0x00×12`: 협상(3/4/5), heartbeat(9) 등 일부 명령을 빼고 payload 앞에 붙입니다.
- 컨트롤러에서 오는 payload는 앞에 `retcode(4)`가 붙습니다. 그 뒤에 버전 헤더와 JSON이 옵니다. `decode_frame`이 이 둘을 떼어 냅니다.
- 프레임 길이 상한은 1440바이트입니다. 학습 코드 상한(1200자)은 이 상한을 넘지 않도록 정한 값입니다.

### 4.2 세션 협상
```mermaid
sequenceDiagram
  participant D as 드라이버
  participant T as 컨트롤러
  D->>T: cmd 3 SESS_KEY_NEG_START (local_nonce 16B), key=localKey
  T-->>D: cmd 4 (retcode, remote_nonce 16B, HMAC(localKey, local_nonce))
  Note over D: HMAC 검증 실패 → 협상 실패 (잘못된 Local Key)
  D->>T: cmd 5 SESS_KEY_NEG_FINISH (HMAC(localKey, remote_nonce))
  Note over D: session_key = GCM_enc(localKey, iv=local_nonce[0:12],<br/>local_nonce XOR remote_nonce) 의 암호문
  D->>T: cmd 13 CONTROL_NEW / cmd 9 HEART_BEAT (session_key)
  T-->>D: cmd 8 STATUS 등 (DP 202 보고)
```

### 4.3 연결 수명주기
```mermaid
stateDiagram-v2
  [*] --> Unconfigured: 설정 누락/형식 오류
  Unconfigured --> Connecting: infoChanged (설정 변경)
  [*] --> Connecting: init
  Connecting --> Connected: TCP 연결 + 협상 성공
  Connecting --> Backoff: 실패 (No route, 협상 실패 등)
  Backoff --> Connecting: 5→10→30→60→120초 (이후 120초 반복)
  Connected --> Backoff: 수신 30초 무응답 / 송수신 오류 / heartbeat 실패
  Connected --> Connecting: 연결 설정 변경 (즉시 재연결)
  Connected --> [*]: removed
```
- **heartbeat:** 연결되면 10초마다 heartbeat를 보냅니다. 수신 루프가 30초 동안 아무것도 받지 못하면 연결을 끊고 재연결을 예약합니다.
- **연결 상태 표시:** 연결되면 컨트롤러와 모든 자식 기기를 `online`으로, 끊기면 `offline`으로 표시합니다.
- **즉시 재연결:** 송신이나 학습을 할 때 연결이 없으면 그 자리에서 `connect()`를 시도합니다.

## 5. IR 기능 흐름

### 5.1 DP 명세 (실측)
| DP | 방향 | 값 |
|---|---|---|
| 201 | 쓰기 | JSON 문자열. 학습 시작 `{"control":"study"}`, 학습 종료 `{"control":"study_exit"}`, 송신 `{"control":"send_ir","head":"","key1":"1"+<code>,"type":0,"delay":300}` |
| 202 | 장치 보고 | 학습 코드: little-endian uint16 µs 펄스 표의 base64 |

- 상태 조회(DP_QUERY)는 지원하지 않습니다. 응답이 `json obj data unvalid`입니다.
- 학습 중에도 LED는 깜박이지 않습니다.

### 5.2 학습
```mermaid
sequenceDiagram
  actor U as 사용자
  participant C as 컨트롤러 기기 (init.lua)
  participant S as command_store
  participant T as IR 컨트롤러
  U->>C: "학습" on 또는 "학습: 전원" push
  C->>T: DP 201 {"control":"study"}   ※ study_exit를 앞에 보내지 않음
  C->>C: switch=on, 30초 타이머, (고정 버튼이면 이름 고정)
  U->>T: 리모컨 버튼을 짧게 한 번
  T-->>C: DP 202 = base64 펄스 표
  alt 코드 검증 실패 (8펄스 미만, 홀수 바이트, 1200자 초과)
    C->>T: DP 201 study (다시 대기)
    Note over C: 경고 로그만 남기고 학습 유지
  else 정상 코드
    C->>T: DP 201 {"control":"study_exit"}
    C->>C: switch=off
    C->>S: find/add remote(learnRemote 또는 "기본 리모컨")
    C->>S: put_command(이름: 고정 버튼 > learnCommand > "명령 N")
    alt 리모컨 자식 없음
      C->>C: try_create_device(EDGE_CHILD, key=rc-N)
    else 있음
      C->>C: 리모컨 자식 supportedModes 갱신
    end
  end
  Note over C: 30초 동안 코드 없음 → study_exit, switch=off
```
- **`study_exit` 규칙:** `study_exit`는 학습을 끝낼 때만 보냅니다. 이미 학습 모드가 아닌 상태에서 `study_exit`를 한 번 더 보내면, 다음 `study`에서 DP 202가 오지 않습니다(Mac 시험 R1~R4, WORK_LOG 11절).
- **학습 모드가 아닐 때:** 이때 들어온 DP 202는 무시합니다. 예를 들어 다른 클라이언트가 시작한 학습의 결과입니다.

### 5.3 송신
```mermaid
sequenceDiagram
  actor U as 사용자/Routine
  participant R as 리모컨 기기
  participant C as 컨트롤러 기기
  participant T as IR 컨트롤러
  U->>R: mode.setMode("명령 3") 또는 power.push
  R->>C: store.find_command(rc-N, 이름)
  alt 미학습 / 학습 중 / 연결 실패
    R-->>U: 경고 로그 (상태 변화 없음)
  else
    C->>T: DP 201 send_ir (key1 = "1"+code)
    T-->>C: ACK
    R->>R: mode = 선택한 이름 (state_change)
    T->>T: 적외선 송출 (가전 반응은 알 수 없음)
  end
```

## 6. 데이터 모델 (영속 저장)

컨트롤러 기기의 persistent field에 저장합니다(`device:set_field(..., {persist=true})`).

| 키 | 내용 |
|---|---|
| `tuya_ir_store_v2` | `{ remotes = [{id, name}], commands = [{id, remote, name, payload, created_at}] }` |
| `tuya_ir_remote_seq_v1` | 마지막 리모컨 번호 (`rc-N`) |
| `tuya_ir_command_seq_v1` | 마지막 명령 번호 (`ir-N`). v1과 공유하고, 번호를 재사용하지 않습니다 |
| `tuya_ir_commands_v1` | v1 목록. v2 저장소가 없을 때 한 번 읽어서 옮깁니다 |

- **제약**
  - 리모컨 최대 10개, 명령 최대 60개(전체 합계)
  - 이름은 앞뒤 공백을 제거하고 최대 32자(UTF-8 기준)
  - 이름은 리모컨 안에서만 고유하면 됩니다
- **고정 키 연결:** 고정 키는 별도 필드를 두지 않습니다. 고정 키와 **이름이 같은 명령**을 그 키의 명령으로 봅니다(`fixed_keys.by_name`).
- **읽기와 쓰기:** 읽을 때는 깊은 복사본을 돌려줍니다. 쓰기는 학습·이름 변경·삭제 때만 일어납니다. 플래시 저장소라서 쓰기 횟수를 줄이려는 것입니다.

## 7. 실행 상태 (휘발성 필드, 컨트롤러 기기)

| 필드 | 의미 |
|---|---|
| `tuya_conn` | 현재 `Connection` 객체 |
| `tuya_heartbeat_timer` | 10초 주기 heartbeat 타이머 |
| `tuya_reconnect_timer`, `tuya_reconnect_attempt` | 재연결 백오프 |
| `tuya_learn_timer` | 학습 중이면 30초 타임아웃 타이머. 학습 여부를 판단하는 기준입니다 |
| `tuya_learn_name` | 고정 학습 버튼이 정한 명령 이름 |

- 모든 핸들러와 타이머는 컨트롤러 기기의 `device.thread`에서 차례로 실행됩니다.
- 수신 루프는 `cosock.spawn`으로 따로 돌고, 받은 DPS는 `device.thread:queue_event`로 기기 스레드에 넘깁니다. 그래서 상태를 바꾸는 코드는 항상 같은 스레드에서 실행됩니다.

## 8. 보안·로그
- **Local Key:** 설정의 `password` 타입으로 받습니다. 로그, 오류 메시지, 문서 어디에도 출력하지 않습니다.
- **Device ID:** 로그에는 앞 4자와 뒤 4자만 남깁니다(`eb52…kpxn`).
- **학습 코드:** 로그에는 길이만 남깁니다(`202=<192 chars>`). 검증 실패 진단에는 앞 4개 펄스 값까지만 남깁니다.
- **무결성:** GCM 태그는 상수 시간으로 비교합니다. 태그가 맞지 않는 프레임을 받으면 수신 오류로 보고 세션을 닫은 뒤 재연결합니다. 협상 단계의 HMAC이 맞지 않으면 연결하지 않습니다.
