# 레포 설계

- 기준일: 2026-12-13 (디렉터리 재배치 반영)
- 드라이버 문서(Tuya IR): [아키텍처](../drivers/tuya/ir-wifi-controller-v3_5/docs/ARCHITECTURE.md) · [피처](../drivers/tuya/ir-wifi-controller-v3_5/docs/FEATURES.md) · [상태](../drivers/tuya/ir-wifi-controller-v3_5/docs/STATUS_AND_NEXT_STEPS.md) · [작업 이력](../drivers/tuya/ir-wifi-controller-v3_5/docs/WORK_LOG.md)

## 1. 목적과 범위

ChangYongsil은 **스마트홈 관련 유틸리티와 드라이버를 모아 두는 레포**입니다. 레포에 들어가는 결과물은 세 종류입니다.

| 종류 | 위치 | 실행 위치 |
|---|---|---|
| 엣지 드라이버 | `drivers/<제조사>/<제품>/` | SmartThings Hub |
| 부가 도구 | `tools/` | 개발 Mac |
| 레포 공통 문서 | `docs/` | GitHub |

개인정보(Local Key, 클라우드 토큰, 계정 정보)는 이 레포에 넣지 않습니다. 비공개 저장소 **erebor**에 보관합니다(§6).

## 2. 설계 원칙

1. **드라이버 하나 = 디렉터리 하나.** `smartthings edge:drivers:package <dir>`는 디렉터리 단위로 패키징합니다. 그래서 드라이버마다 `config.yml`, `src/`, `profiles/`가 자기 디렉터리 안에 모두 들어 있어야 합니다.
2. **제조사 → 제품 2단계로 나눕니다.** 제품 디렉터리 이름에는 그 드라이버가 지원하는 프로토콜이나 하드웨어 세대를 넣습니다(`ir-wifi-controller-v3_5`). 같은 제품군의 다른 세대가 생기면 디렉터리를 새로 만듭니다.
3. **실측이 스펙보다 우선합니다.** 실제 기기에서 확인한 사실과 가정을 구분해서 적습니다. 실측 근거는 드라이버의 `docs/SPEC_GAPS.md`에 남깁니다.
4. **비밀 정보는 레포 밖에 둡니다.**
   - 이 레포는 **공개 저장소**입니다.
   - 코드와 로그에서 비밀 값을 마스킹합니다.
   - 공인 IP, MAC 같은 식별 정보도 일부를 가려서 적습니다.
5. **기기 없이 테스트할 수 있게 만듭니다.**
   - 프로토콜, 암호, 저장소 로직은 SmartThings API에 의존하지 않는 순수 Lua 모듈로 만듭니다.
   - Hub 전용 API(`st.*`, `cosock`)는 진입점 `init.lua`에만 둡니다.
6. **표준 capability를 먼저 씁니다.** 앱의 문구는 device presentation(JSON patch)으로 바꿉니다.

## 3. 디렉터리 구조

```
ChangYongsil/
├── README.md                          # 레포 소개, 결과물 목록
├── .gitignore                         # tuya-local/, tuyadevices.json, tuyacreds.json, snapshot.json, .DS_Store
├── docs/
│   └── REPO_DESIGN.md                 # (이 문서) 레포 공통 설계
├── drivers/                           # 엣지 드라이버
│   └── tuya/                          #   제조사
│       └── ir-wifi-controller-v3_5/   #     제품 (Tuya Smart IR, LAN 프로토콜 3.5)
│           ├── README.md              #       사용 가이드
│           ├── config.yml             #       패키지 정의 (packageKey tuya-ir-wifi-controller)
│           ├── profiles/              #       디바이스 프로필 3개
│           ├── presentation/          #       device presentation 원본
│           ├── src/                   #       Hub에 올라가는 코드
│           │   └── crypto/
│           ├── tests/                 #       단위 테스트와 기준값
│           │   └── vectors/
│           └── docs/                  #       드라이버 문서
│               ├── ARCHITECTURE.md
│               ├── FEATURES.md
│               ├── STATUS_AND_NEXT_STEPS.md
│               ├── WORK_LOG.md
│               ├── SPEC_GAPS.md
│               └── tuya_ir_smartthings_edge_driver_spec_review.md   # 원 스펙
├── tools/                             # 부가 도구 (개발 Mac 전용)
│   ├── inspect_tuya_dump.py           #   TuyaWizard export를 키 없이 요약
│   └── live_test.lua                  #   Tuya IR 드라이버의 프로토콜 계층을 LuaSocket으로 실기 시험
└── tuya-local/                        # (git 제외) 로컬 작업용 export 사본. 원본은 erebor
```

### 3.1 디렉터리별 규칙

| 경로 | 규칙 |
|---|---|
| `drivers/<제조사>/` | 제조사 이름은 소문자 한 단어로 씁니다(`tuya`, `aqara` 등) |
| `drivers/<제조사>/<제품>/` | kebab-case로 씁니다. 버전의 점은 밑줄로 바꿉니다(`v3_5`). 디렉터리를 옮기거나 이름을 바꿔도 **`config.yml`의 `packageKey`가 같으면 Hub는 같은 드라이버로 인식합니다** |
| `<제품>/src/` | Hub에 올라가는 코드만 둡니다. `st.*`와 `cosock`은 `init.lua`에서만 `require`합니다 |
| `<제품>/profiles/` | 프로필 `name`은 `<기기>.v<N>`입니다. 같은 name으로 고쳐 배포하면 기존 기기에 자동으로 반영됩니다. 호환되지 않게 바꿀 때만 버전을 올립니다 |
| `<제품>/presentation/` | CLI로 등록하는 원본입니다. 등록하면 받는 `vid`를 프로필의 `metadata.vid`에 적습니다 |
| `<제품>/tests/` | 어느 디렉터리에서 실행해도 동작합니다. 경로는 스크립트 위치를 기준으로 계산합니다. 기준값을 만든 방법은 테스트 주석에 적습니다 |
| `<제품>/docs/` | 드라이버의 설계, 상태, 이력, 실측 문서입니다. 날짜는 절대 날짜로 적습니다 |
| `tools/` | 개발 Mac에서만 씁니다. 비밀 값을 읽어도 출력하지 않습니다. 드라이버 코드가 필요한 도구는 스크립트 위치를 기준으로 드라이버의 `src/`를 찾습니다 |
| `docs/` | 여러 드라이버와 도구에 공통으로 적용되는 문서만 둡니다 |

### 3.2 명명 규칙

| 대상 | 규칙 | 예 |
|---|---|---|
| Lua 모듈 | `snake_case.lua`, 모듈 테이블 `M` 반환 | `command_store.lua` |
| 클래스형 모듈 | `Name.new{...}`, 메서드는 `:` | `Connection.new`, `conn:send_dps` |
| 디바이스 필드 키 | `<드라이버 접두사>_<의미>` | `tuya_conn`, `tuya_learn_timer` |
| 영속 저장 키 | `<접두사>_<의미>_v<N>` (스키마 버전 포함) | `tuya_ir_store_v2` |
| 컴포넌트 ID | lowerCamelCase | `learnPower`, `volumeUp` |
| 문서 | 레포 공통은 `docs/`, 드라이버 전용은 `<제품>/docs/`. 이름은 대문자 스네이크 | `ARCHITECTURE.md` |

## 4. 개발 흐름

드라이버 명령은 **드라이버 디렉터리**에서, 도구 명령은 **레포 루트**에서 실행하는 것을 기준으로 적었습니다.

| 단계 | 명령 |
|---|---|
| 단위 테스트 | `lua tests/run_tests.lua` (레포 루트에서는 `lua drivers/tuya/ir-wifi-controller-v3_5/tests/run_tests.lua`) |
| 문법 검사 | `luac -p src/*.lua src/crypto/*.lua` |
| 오프라인 빌드 | `smartthings edge:drivers:package --build-only /tmp/driver.zip .` |
| 업로드·설치 | `smartthings edge:drivers:package . --channel <채널> --hub <허브>` |
| 로그 | `smartthings edge:drivers:logcat <driverId>` (인증서 신뢰 질문은 사용자가 답합니다) |
| 화면 설정 등록 | `smartthings presentation:device-config:create -j -i presentation/<file>.json` |
| 실기 시험 (루트) | `lua tools/live_test.lua <tuyadevices.json> <ip> interactive` (LuaSocket 필요) |
| export 요약 (루트) | `python3 tools/inspect_tuya_dump.py <tuyadevices.json>` |

### 4.1 Git 규칙
- 기본 브랜치는 `main`입니다. 작업은 `feature/...` 브랜치에서 하고 PR로 합칩니다.
- 커밋 전에 비밀 값이 들어가지 않았는지 erebor의 원본과 대조합니다.
- 커밋 메시지는 영어로, 문서는 한국어로 씁니다.

## 5. SmartThings 자원 (Tuya IR 드라이버)

| 자원 | 값 |
|---|---|
| 채널 | `ChangYongSil` (`be482e69-5843-44ec-8962-51385d6fc00a`) |
| Hub | 스마트 홈 허브 (`54faf714-6321-4b3b-9762-09fb3912925e`) |
| 드라이버 | `tuya-ir-wifi-controller` (`83373747-ed7e-488a-a9a4-7745c3eabd7a`) |
| 화면 설정 | 컨트롤러 `5e76be2a-6a24-3b2a-8557-752b9538e514`, 리모컨 `5e4f067b-17e6-322d-b1f7-25ec60396e34` (mnmn `SmartThingsCommunity`) |

## 6. 비공개 자료 (erebor)

| erebor 경로 | 내용 |
|---|---|
| `smarthome/tuya/tuyadevices.json` | 기기 목록 (Device ID, Local Key, IP, 위치) |
| `smarthome/tuya/tuyacreds.json` | Tuya 클라우드 토큰, 계정 정보 |

- ChangYongsil의 `tuya-local/`은 이 파일들의 로컬 사본이고, git에서 제외됩니다.

## 7. 구조 개선 제안 (미적용)

| # | 제안 | 효과 | 적용 시점 |
|---|---|---|---|
| 1 | `tools/`를 대상별로 나눔: `tools/tuya/`, `tools/smartthings/` | 도구가 늘어도 찾기 쉽고, 도구마다 무엇에 의존하는지 드러남 | 도구가 5개 이상이 될 때 |
| 2 | 공유 라이브러리 `libs/lua/` (`crypto/`, `tuya/` 프로토콜). 패키징 전에 드라이버 `src/`로 복사하는 스크립트를 둠 | 두 번째 Tuya 드라이버가 3.5 프로토콜과 암호 코드를 함께 쓸 수 있음 | Tuya 드라이버가 둘이 될 때 |
| 3 | 루트에 `Makefile` 또는 `scripts/`를 둠: `make test`, `make package DRIVER=tuya/ir-wifi-controller-v3_5` | 경로를 외우지 않아도 되고, 모든 드라이버를 같은 방식으로 다룸 | 지금 바로 가능 |
| 4 | GitHub Actions로 push마다 모든 드라이버의 단위 테스트와 `luac -p`를 실행 | 회귀를 막고 PR 품질을 확인함 | 지금 바로 가능 |
| 5 | 드라이버마다 `smartthings.json`을 두어 채널, 드라이버 ID, presentation vid를 기록 | 문서 표 대신 스크립트가 읽을 수 있는 원본이 생김 | #3과 함께 |
| 6 | `tuya-local/`을 없애고, 도구는 환경 변수(`TUYA_EXPORT=~/projects/erebor/smarthome/tuya/tuyadevices.json`)로 export 위치를 받음 | 비밀 사본이 하나로 줄고, 공개 레포에 실수로 넣을 위험이 사라짐 | 지금 바로 가능 |
| 7 | 드라이버마다 `CHANGELOG.md`를 두고 WORK_LOG와 역할을 나눔: 배포 버전별 변경 요약은 CHANGELOG, 조사·결정 과정은 WORK_LOG | 사용자는 CHANGELOG만 봐도 됨 | 다음 배포 때 |
| 8 | 큰 설계 결정은 `docs/decisions/NNNN-*.md`(ADR)로 분리. 예: 리모컨별 자식 기기, `study_exit` 규칙 | 결정 이유가 WORK_LOG에 묻히지 않음 | 지금 바로 가능 |

### 7.1 코드 리팩터링 후보 (다음 사이클)
- **`init.lua`(592줄) 분리:** 연결 관리(`connection_manager.lua`), 학습 상태(`learning.lua`), 리모컨 자식 관리(`remotes.lua`), 진입점(`init.lua`)으로 나눕니다. 그러면 학습·송신 로직을 가짜 `device` 객체로 단위 테스트할 수 있습니다.
- **로그 함수 통일:** 마스킹과 기기 이름 접두사를 붙이는 `logger.lua`를 만들어 `string.format(...)`의 반복을 줄입니다.
- **설정 칸 적용 규칙 공통화:** 이름 변경·삭제의 "바뀌었을 때만 적용" 로직을 함수 하나로 묶습니다.
- **상수 정리:** 학습 시간, heartbeat, 백오프 같은 시간 상수를 한곳에 모읍니다.
