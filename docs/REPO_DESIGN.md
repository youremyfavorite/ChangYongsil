# 레포 설계

- 기준일: 2026-12-13
- 관련 문서: [ARCHITECTURE.md](ARCHITECTURE.md) · [FEATURES.md](FEATURES.md) · [STATUS_AND_NEXT_STEPS.md](STATUS_AND_NEXT_STEPS.md) · [WORK_LOG.md](WORK_LOG.md)

## 1. 목적과 범위

ChangYongsil은 **스마트홈 관련 유틸리티와 드라이버를 모아 두는 레포**입니다. 레포에 들어갈 결과물은 세 종류입니다.

| 종류 | 예 | 실행 위치 |
|---|---|---|
| 드라이버 | SmartThings Edge 드라이버 (Lua) | SmartThings Hub |
| 유틸리티 | 장치 분석·export 점검·실기 시험 도구 (Python, Lua) | 개발 Mac |
| 문서 | 스펙, 실측 기록, 설계, 작업 이력 | GitHub |

현재 결과물은 **Tuya Smart IR (LAN 3.5) Edge 드라이버** 하나입니다. 그래서 드라이버 파일이 레포 루트에 있습니다(§3). 두 번째 결과물을 추가할 때 §4의 목표 구조로 옮깁니다.

## 2. 설계 원칙

1. **결과물 하나 = 디렉터리 하나.**
   - 드라이버는 `smartthings edge:drivers:package <dir>`로 패키징됩니다. 그래서 드라이버 하나가 디렉터리 하나에 독립적으로 들어 있어야 합니다.
2. **실측이 스펙보다 우선입니다.**
   - 문서에 적을 때는 실제 기기에서 확인한 사실과 가정을 구분합니다. 실측 근거는 `SPEC_GAPS.md`에 남깁니다.
3. **비밀 정보는 레포에 넣지 않습니다.**
   - Tuya Local Key, 클라우드 토큰, 계정 정보는 `tuya-local/`처럼 `.gitignore`가 제외하는 경로에만 둡니다.
   - 코드와 로그에서는 값을 마스킹합니다.
   - 이 레포는 **공개 저장소**입니다. 집 공인 IP, 기기 MAC 같은 식별 정보도 일부를 가려서 적습니다.
4. **기기 없이 테스트할 수 있어야 합니다.**
   - 프로토콜·암호·저장소 로직은 SmartThings API에 의존하지 않는 순수 Lua 모듈로 만듭니다. 이렇게 하면 Mac의 `lua`로 단위 테스트를 돌릴 수 있습니다.
   - Hub 전용 API(`st.*`, `cosock`)는 진입점 `init.lua`에만 둡니다.
5. **표준 capability를 우선합니다.**
   - 커스텀 capability를 쓰려면 namespace를 등록하고 관리해야 합니다.
   - 그래서 UI 문구는 device presentation(JSON patch)으로 바꾸고, 기능은 표준 capability로 만듭니다.

## 3. 현재 구조

```
ChangYongsil/
├── README.md
├── .gitignore                    # tuya-local/, tuyadevices.json, tuyacreds.json, snapshot.json, .DS_Store
├── tuya_ir_smartthings_edge_driver_spec_review.md   # 원 스펙 (v0.1, 읽기 전용)
├── SPEC_GAPS.md                  # 스펙 미확인 항목의 실측 결과
│
├── config.yml                    # Edge 드라이버 패키지 정의 (name, packageKey, lan/discovery 권한)
├── profiles/                     # 디바이스 프로필 (컴포넌트, capability, 설정 항목)
│   ├── tuya-ir.yml               #   tuya-ir-controller.v1 : 컨트롤러(Hub에 붙는 LAN 기기)
│   ├── tuya-ir-remote.yml        #   tuya-ir-remote.v1     : 리모컨 자식 기기
│   └── tuya-ir-command.yml       #   tuya-ir-command.v1    : v1 레거시(명령당 자식). 하위 호환용
├── presentation/                 # device presentation 원본 (CLI로 등록, vid를 프로필에 연결)
│   ├── controller-config.json
│   └── remote-config.json
├── src/                          # 드라이버 소스 (패키지에 포함되는 유일한 코드)
│   ├── init.lua                  #   진입점: SmartThings 수명주기·capability 핸들러
│   ├── tuya_connection.lua       #   TCP 세션 (협상, 송수신 루프, heartbeat)
│   ├── tuya_protocol.lua         #   6699 프레임, 3.5 세션 키, payload 형식
│   ├── ir_handler.lua            #   DP 201/202 명령 생성, 학습 코드 검증
│   ├── command_store.lua         #   리모컨·명령 영속 저장소 (v2, v1 마이그레이션)
│   ├── fixed_keys.lua            #   고정 키(전원, 볼륨 +/-, 음소거) 정의
│   ├── json_compat.lua           #   st.json → dkjson → 내장 구현 순으로 대체
│   └── crypto/
│       ├── aes.lua               #     AES-128 (암호화 방향만)
│       ├── gcm.lua               #     AES-GCM (GHASH, CTR, 상수 시간 태그 비교)
│       └── sha256.lua            #     SHA-256, HMAC-SHA256
├── tests/
│   ├── run_tests.lua             # 단위 테스트 19개 (외부 의존 없음)
│   └── vectors/                  # tinytuya·PyCryptodome로 만든 기준값, 실측 NEC 코드
├── tools/
│   ├── live_test.lua             # LuaSocket으로 실제 기기에 드라이버 스택 시험
│   └── inspect_tuya_dump.py      # TuyaWizard export를 키 없이 요약
├── docs/
│   ├── REPO_DESIGN.md            # (이 문서)
│   ├── ARCHITECTURE.md
│   ├── FEATURES.md
│   ├── STATUS_AND_NEXT_STEPS.md
│   └── WORK_LOG.md
└── tuya-local/                   # (git 제외) TuyaWizard export: Local Key, 토큰
```

### 3.1 디렉터리별 규칙

| 경로 | 규칙 |
|---|---|
| `src/` | **Hub에 올라가는 코드만** 둡니다. 모듈 하나에 책임 하나를 둡니다. `st.*`와 `cosock`은 `init.lua`에서만 `require`합니다. 다른 모듈은 의존성을 인자로 주입받습니다(예: `Connection.new{socket, spawn, log}`) |
| `profiles/` | 파일 이름은 자유이고, 프로필 `name`은 `<기기>.v<N>`입니다. 이미 설치된 기기의 프로필은 **같은 name으로 고쳐 배포하면 자동으로 반영됩니다.** 기존 기기와 호환되지 않게 바꿀 때만 버전을 올립니다 |
| `presentation/` | CLI로 등록하는 원본입니다. 등록하면 받는 `vid`를 프로필의 `metadata.vid`에 적습니다. 원본을 고치면 다시 등록하고 vid를 갱신해야 합니다 |
| `tests/` | Mac에서 `lua tests/run_tests.lua`로 실행합니다. 기준값은 외부 구현(tinytuya)으로 만들고, 만든 방법을 테스트 주석에 적습니다 |
| `tools/` | 개발 Mac에서만 씁니다. 비밀 값을 읽을 때는 출력하지 않습니다 |
| `docs/` | 설계·상태·이력 문서입니다. 실측과 가정을 구분하고, 날짜를 절대 날짜로 적습니다 |

### 3.2 명명 규칙

| 대상 | 규칙 | 예 |
|---|---|---|
| Lua 모듈 | `snake_case.lua`, 모듈 테이블 `M` 반환 | `command_store.lua` |
| 클래스형 모듈 | `Name.new{...}`, 메서드는 `:` | `Connection.new`, `conn:send_dps` |
| 디바이스 필드 키 | `tuya_<의미>` (드라이버 접두사로 충돌 방지) | `tuya_conn`, `tuya_learn_timer` |
| 영속 저장 키 | `tuya_ir_<의미>_v<N>` (스키마 버전 포함) | `tuya_ir_store_v2` |
| 저장소 ID | 리모컨 `rc-N`, 명령 `ir-N` (재사용하지 않음) | `rc-1`, `ir-7` |
| 컴포넌트 ID | lowerCamelCase | `learnPower`, `volumeUp` |

## 4. 목표 구조 (결과물이 둘 이상일 때)

두 번째 드라이버나 유틸리티를 추가할 때 아래 구조로 옮깁니다. **아직 옮기지 않았습니다.** 구조를 옮기면 패키징 명령의 경로가 `.`에서 `drivers/tuya-ir-lan`으로 바뀝니다.

```
ChangYongsil/
├── README.md                     # 결과물 목록과 문서 색인
├── docs/                         # 레포 공통 문서 (설계 원칙, 기여 규칙)
├── drivers/
│   ├── tuya-ir-lan/              # 현재 루트의 config.yml, profiles/, presentation/, src/, tests/, docs/
│   └── <next-driver>/
├── libs/
│   └── lua/
│       ├── crypto/               # aes, gcm, sha256 (여러 드라이버가 공유)
│       └── tuya/                 # tuya_protocol, tuya_connection
├── tools/
│   ├── tuya/                     # inspect_tuya_dump.py, live_test.lua, 연속 학습 시험 스크립트
│   └── smartthings/              # 패키징·로그 수집 보조 스크립트
└── local/                        # (git 제외) 기기별 비밀 값과 export
```

### 4.1 공유 코드 처리

Edge 패키지에는 **드라이버 디렉터리 안의 `src/`만** 들어갑니다. 그래서 `libs/`의 코드는 패키징 전에 드라이버의 `src/`로 복사해야 합니다.

- 방법: 드라이버별 `sync-libs` 스크립트로 `libs/lua/*`를 `src/` 아래로 복사하고, 복사본은 `.gitignore`로 제외합니다.
- 테스트는 원본(`libs/`)에 두고, 드라이버 테스트는 복사본을 검증합니다.
- 공유 라이브러리가 하나뿐인 동안에는 복사하지 않고 드라이버 안에 둡니다(현재 방식).

### 4.2 옮기는 순서

1. `git mv`로 드라이버 파일을 `drivers/tuya-ir-lan/`에 옮깁니다. 이력을 유지하기 위해서입니다.
2. 문서 안의 경로와 패키징 명령을 고칩니다.
3. `tuya-local/`을 `local/tuya/`로 옮기고 `.gitignore`를 고칩니다.
4. 단위 테스트와 오프라인 패키지 빌드(`--build-only`)를 확인합니다. 이어서 Hub에 다시 설치해 기존 기기가 그대로 유지되는지 확인합니다.
   - Hub 쪽 식별자는 `packageKey`입니다. 디렉터리를 옮겨도 이 값만 그대로면 같은 드라이버로 인식됩니다.

## 5. 개발 흐름

| 단계 | 명령 | 비고 |
|---|---|---|
| 단위 테스트 | `lua tests/run_tests.lua` | Lua 5.3 이상. 외부 모듈이 필요 없습니다 |
| 문법 검사 | `luac -p src/*.lua src/crypto/*.lua` | |
| 실제 기기 시험 (Mac) | `lua tools/live_test.lua <export> <ip> interactive` | LuaSocket이 필요합니다 |
| 오프라인 빌드 | `smartthings edge:drivers:package --build-only <zip> .` | 프로필 문법 확인 |
| 업로드·설치 | `smartthings edge:drivers:package . --channel <채널> --hub <허브>` | 채널 `ChangYongSil` |
| 로그 | `smartthings edge:drivers:logcat <driverId>` | 인증서 신뢰 질문은 사용자가 답합니다 |
| 화면 설정 등록 | `smartthings presentation:device-config:create -j -i presentation/<file>.json` | 받은 vid를 프로필에 적습니다 |

### 5.1 Git 규칙
- 기본 브랜치 `main`. 작업은 기능 브랜치(`feature/...`)에서 하고 PR로 합칩니다.
- 커밋하기 전에 비밀 값이 들어가지 않았는지 확인합니다. `tuya-local/`의 값과 대조합니다(WORK_LOG 13절).
- 커밋 메시지는 영어 요약 한 줄과 본문으로 씁니다. 문서는 한국어로 씁니다.

## 6. SmartThings 쪽 자원 (현재)

| 자원 | 값 |
|---|---|
| 채널 | `ChangYongSil` (`be482e69-5843-44ec-8962-51385d6fc00a`) |
| Hub | 스마트 홈 허브 (`54faf714-6321-4b3b-9762-09fb3912925e`) |
| 드라이버 | `tuya-ir-wifi-controller` (`83373747-ed7e-488a-a9a4-7745c3eabd7a`) |
| 화면 설정 | 컨트롤러 `5e76be2a-6a24-3b2a-8557-752b9538e514`, 리모컨 `5e4f067b-17e6-322d-b1f7-25ec60396e34` (mnmn `SmartThingsCommunity`) |
