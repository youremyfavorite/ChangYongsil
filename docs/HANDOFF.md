# 작업 인수인계 (다른 PC에서 이어서 작업하기)

- 작성: 2026-12-13
- 이 문서만 읽고 새 PC에서 작업을 이어갈 수 있게 정리했습니다. 자세한 근거는 각 항목의 링크를 보세요.
- 이 레포는 **공개 저장소**입니다. Local Key, 토큰, 계정 정보는 여기에 적지 않았고, 비공개 저장소 erebor에 있습니다.

## 1. 한눈에 보기

| 항목 | 현재 |
|---|---|
| 결과물 | Tuya Smart IR(LAN 3.5) SmartThings Edge 드라이버 **v1.1.0** |
| 위치 | [`drivers/tuya/ir-wifi-controller-v3_5/`](../drivers/tuya/ir-wifi-controller-v3_5/README.md) |
| 작업 브랜치 | `feature/tuya-ir-ui-v1.1` (원격에 푸시됨) |
| PR | [youremyfavorite/ChangYongsil#2](https://github.com/youremyfavorite/ChangYongsil/pull/2): `feature/tuya-ir-ui-v1.1` → `main`, **열림, 머지 전** |
| 버전 태그 | `tuya-ir-v1.0.0` (471e8ff, 되돌릴 지점), `tuya-ir-v1.1.0` (c6ffed6) |
| Hub 설치본 | v1.1.0 (업로드 버전 `2026-12-13T10:14:48`) |
| 단위 테스트 | 20/20 통과 |
| 비공개 자료 | `youremyfavorite/erebor` (비공개): `smarthome/tuya/`에 Tuya export |

## 2. 지금까지의 흐름

| 단계 | 내용 | 결과 |
|---|---|---|
| 1 | 스펙 검토, LAN에서 기기 식별 | 컨트롤러 172.30.1.79:6668, 프로토콜 3.5 확인 |
| 2 | tinytuya로 학습·송신 실측 | DP 201(제어 JSON) / DP 202(학습 코드) 확정. 상태 조회는 지원하지 않음 |
| 3 | 순수 Lua 드라이버 구현 | AES-GCM, SHA-256, 3.5 세션 협상, 6699 프레임. tinytuya 기준값과 바이트 단위로 같음 |
| 4 | SmartThings CLI 설치, 채널·Hub 등록, 설치 | Hub와 컨트롤러가 Wi-Fi 인터페이스로 연결됨 |
| 5 | 설계 변경: 명령마다 기기 → **리모컨마다 기기 + 명령 목록** | 사용자 요구 |
| 6 | 연속 학습 실패 원인 분석 | `study_exit`를 중복으로 보내면 다음 학습 코드가 오지 않음 → 학습 시작 때는 `study`만 보냄 |
| 7 | v1.0: 고정 버튼(전원·볼륨·음소거), 한글 화면 문구, 설정 칸으로 이름 변경 | 태그 `tuya-ir-v1.0.0` |
| 8 | 레포 재배치: `drivers/<제조사>/<제품>/`, `tools/` | [REPO_DESIGN.md](REPO_DESIGN.md) |
| 9 | 시험 기기로 앱 화면 검토 (iOS) | `keypadInput` = 원형 방향키, `tvChannel` = [+][−], 커스텀 textField 동작 확인 |
| 10 | v1.1: 방향키, 볼륨 [+][−], 고정 키 12개, 화면에서 이름 변경 | 태그 `tuya-ir-v1.1.0`, PR #2 |

날짜별 상세 기록은 [WORK_LOG.md](../drivers/tuya/ir-wifi-controller-v3_5/docs/WORK_LOG.md), 피처별 정의·테스트·제약은 [FEATURES.md](../drivers/tuya/ir-wifi-controller-v3_5/docs/FEATURES.md)에 있습니다.

## 3. 새 PC 준비

### 3.1 도구 (기존 PC에서 쓴 버전)
| 도구 | 버전 | 용도 |
|---|---|---|
| Lua | 5.5.1 (5.3 이상이면 됨) | 단위 테스트 |
| SmartThings CLI | 2.1.2 | 패키징·설치·로그·화면 설정 |
| Python | 3.9 이상 | 도구, tinytuya |
| tinytuya | 1.20.0 (venv에 설치) | 기기 실측·탐지 |
| LuaSocket | (선택) | `tools/live_test.lua` 실기 시험 |
| gh | (선택, 기존 PC에는 없음) | PR 상태를 앱에서 보기 |

### 3.2 순서
1. 두 저장소를 받습니다.
   ```bash
   git clone https://github.com/youremyfavorite/ChangYongsil.git
   ```
   ```bash
   git clone https://github.com/youremyfavorite/erebor.git
   ```
2. 작업 브랜치로 바꿉니다.
   ```bash
   cd ChangYongsil && git checkout feature/tuya-ir-ui-v1.1
   ```
3. Tuya export를 로컬 작업 경로에 복사합니다. `tuya-local/`은 `.gitignore`로 커밋에서 빠집니다.
   ```bash
   mkdir -p tuya-local && cp ../erebor/smarthome/tuya/*.json tuya-local/
   ```
4. 단위 테스트를 돌려 봅니다.
   ```bash
   lua drivers/tuya/ir-wifi-controller-v3_5/tests/run_tests.lua
   ```
5. SmartThings CLI에 로그인합니다. 처음 명령을 실행하면 브라우저 로그인이 열립니다.
   ```bash
   smartthings devices
   ```
6. 로그를 봅니다. Mac과 Hub가 같은 LAN에 있어야 합니다. 처음 연결할 때 나오는 인증서 신뢰 질문(y/N)에는 직접 답하세요.
   ```bash
   smartthings edge:drivers:logcat 83373747-ed7e-488a-a9a4-7745c3eabd7a
   ```
7. (선택) tinytuya 환경을 만듭니다.
   ```bash
   python3 -m venv .venv && .venv/bin/pip install tinytuya
   ```

## 4. SmartThings 자원

| 자원 | ID / 값 |
|---|---|
| 채널 | `ChangYongSil` — `be482e69-5843-44ec-8962-51385d6fc00a` |
| Hub | 스마트 홈 허브 — `54faf714-6321-4b3b-9762-09fb3912925e` |
| 드라이버 | packageKey `tuya-ir-wifi-controller` — `83373747-ed7e-488a-a9a4-7745c3eabd7a` |
| 커스텀 capability namespace | `winterschool45697` |
| 커스텀 capability | `winterschool45697.irTextInput` (사용 중, "새 이름" 입력칸), `winterschool45697.irVolumeStep` (시험용, 미사용) |
| 화면 설정(vid) v1.1 | 컨트롤러 `ec4f5f36-8b2b-36ce-a738-e796604ae20a`, 리모컨 `e33f81a4-4745-3f1f-9e26-5dfa15d5928e` |
| 화면 설정(vid) v1.0 | 컨트롤러 `5e76be2a-6a24-3b2a-8557-752b9538e514`, 리모컨 `5e4f067b-17e6-322d-b1f7-25ec60396e34` (되돌릴 때 자동으로 쓰임) |

### 4.1 기기
| 기기 | deviceId | 비고 |
|---|---|---|
| Tuya IR 학습 컨트롤러 | `41ea7627-2dfd-4d6b-8f4e-bfb83c19ac71` | 설정의 "학습 대상 리모컨"이 현재 **BENQ** |
| Yamaha sr-b20a (리모컨) | `d08e86ca-ef7d-4116-8f77-762c056a2890` | 명령 1~6, 전원, 볼륨 ±, 음소거. 방향키는 아직 학습하지 않음 |
| BENQ (리모컨) | `e85b00a9-f97c-4c0a-a94f-55de52315be9` | 전원, 볼륨 ±, 음소거 |
| UI 시험 | `0c36c4db-7555-4f2e-be6b-4693929f7234` | **삭제 필요** (시험용. 프로필이 패키지에서 빠짐) |

### 4.2 네트워크
- 컨트롤러: `172.30.1.79:6668`. 공유기에서 DHCP 예약을 하는 것을 권장합니다(아직 안 함).
- Hub: 유선 쪽은 공인 IP를 받는 구성이고, 컨트롤러에는 Wi-Fi 인터페이스를 통해 닿습니다. logcat은 `--hub-address` 없이 자동 탐색으로 연결합니다.

## 5. 자주 쓰는 명령

모두 드라이버 디렉터리 `drivers/tuya/ir-wifi-controller-v3_5`에서 실행합니다.

| 작업 | 명령 |
|---|---|
| 단위 테스트 | `lua tests/run_tests.lua` |
| 문법 검사 | `luac -p src/*.lua src/crypto/*.lua` |
| 오프라인 빌드 | `smartthings edge:drivers:package --build-only /tmp/driver.zip .` |
| 업로드·설치 | `smartthings edge:drivers:package . --channel be482e69-5843-44ec-8962-51385d6fc00a --hub 54faf714-6321-4b3b-9762-09fb3912925e` |
| 기기 상태 | `smartthings devices:status <deviceId> -j` |
| 명령 보내기 (시험) | `smartthings devices:commands <deviceId> 'editTarget:mode:setMode("명령 1")'` |
| 화면 설정 등록 | `smartthings presentation:device-config:generate <profileId> -j -o out.json` → label patch → `presentation:device-config:create -j -i out.json` → 받은 vid를 프로필 `metadata.vid`에 적고 다시 설치 |
| 되돌리기 | 레포 루트에서 `git checkout tuya-ir-v1.0.0` 후 위의 업로드·설치 명령 |

- **주의:** `devices:preferences`를 조회하면 Local Key가 출력될 수 있습니다. 출력에서 필요한 칸만 골라 보세요.

## 6. 꼭 기억할 사실

| 사실 | 근거 |
|---|---|
| 학습을 시작할 때는 `{"control":"study"}`만 보냄. 이미 학습 모드가 아닐 때 `study_exit`를 보내면 다음 `study`에서 코드가 오지 않음 | WORK_LOG 11절, SPEC_GAPS |
| 컨트롤러는 DP 201을 되돌려 보내지 않고, 상태 조회도 지원하지 않음. 학습 중에도 LED 표시가 없음 | SPEC_GAPS |
| 컨트롤러는 여러 LAN 클라이언트의 동시 연결을 허용함. Mac에서 tinytuya로 시험해도 Hub 연결은 유지됨 | WORK_LOG 11절 |
| 학습 코드는 base64로 된 uint16 µs 펄스 표. 8펄스 미만이나 1200자를 넘는 코드는 거부함 | FEATURES F06 |
| 고정 키는 **이름**으로 명령과 연결됨(전원, 볼륨 +, …, 메뉴) | `src/fixed_keys.lua` |
| 프로필 이름(`tuya-ir-controller.v1`, `tuya-ir-remote.v1`)을 유지하면 다시 설치할 때 기존 기기에 그대로 반영됨 | REPO_DESIGN 3.1 |
| 앱 화면 배치: 컴포넌트×capability마다 한 줄. 버튼 3개를 한 줄에 놓을 수는 없음 | FEATURES "UI 시험 결과" |
| 드라이버는 속성을 빈 문자열로 둘 수 없어서, 입력칸 초기값은 공백 한 칸 | FEATURES "UI 시험 결과 2차" |

## 7. 남은 일

### 바로 할 일
1. **v1.1 앱 화면 확인** (iOS): 리모컨 화면의 순서와 문구, 방향키, 볼륨 [+][−], 이름 변경, 컨트롤러의 고정 키 학습 목록
2. **"UI 시험" 기기 삭제** (앱에서)
3. **PR #2 머지**: 앱 확인 후 GitHub에서. 머지하면 `feature/tuya-ir-edge-driver` 브랜치는 정리해도 됨
4. 방향키 학습: 컨트롤러 설정의 "학습 대상 리모컨"을 원하는 리모컨으로 바꾼 뒤 고정 키 학습에서 위/아래/…를 고름

### 검증 (STATUS 5.2~5.3)
- 루틴에서 명령 목록, 전원, 볼륨, 음소거 실행
- 설정 칸 방식의 명령 삭제
- 리모컨 기기 이름 변경 후 학습 대상과 맞추기
- T09 Hub 재시작, T10 컨트롤러 재시작, T11 공유기 단절, T14 장시간 연결
- 컨트롤러 IP DHCP 예약

### 개선 제안 (REPO_DESIGN 7절)
- 루트 `Makefile`, GitHub Actions CI(단위 테스트 + `luac -p`)
- `tuya-local/` 대신 환경 변수로 erebor 경로 사용
- `init.lua` 분리(연결 관리 / 학습 / 리모컨), `logger.lua`
- 쓰지 않는 커스텀 capability `irVolumeStep` 정리

## 8. 기존 PC에만 있던 것 (옮기지 않음)

기존 PC의 세션 임시 폴더에 있던 파일들입니다. 레포에 들어 있지 않아서 새 PC에는 없습니다. 결과는 모두 문서에 기록되어 있습니다.

| 파일 | 내용 | 기록 위치 |
|---|---|---|
| `repeat_study.py`, `repeat_study.json` | 연속 학습 실험 R1~R4 (tinytuya) | WORK_LOG 11절 |
| `study_test.py`, `study_interactive.py`, `send_test.py`, `probe_dp.py`, `query35*.py`, `detect_ir.py` | 학습·송신·DP 실측 스크립트 | WORK_LOG, SPEC_GAPS |
| `gen_vectors.py` | 단위 테스트 기준값 생성기 (tinytuya, PyCryptodome) | 결과는 `tests/vectors/` |
| 드라이버 zip, 시험용 presentation JSON | 빌드 산출물 | 재생성 가능 |

## 9. 작업 규칙 (지금까지 지켜 온 것)
- 문서와 대화는 한국어로 씁니다. 커밋 메시지는 영어로 쓰고, 끝에 `Co-Authored-By` 줄을 붙입니다.
- 커밋하기 전에 스테이징한 파일을 erebor의 export 값(키·토큰)과 대조합니다. 공인 IP와 MAC 주소는 일부를 가립니다.
- 로그에는 Local Key를 남기지 않습니다. Device ID는 앞뒤 4자만, 학습 코드는 길이만 남깁니다.
- 새 버전 작업은 새 브랜치에서 합니다. 버전마다 `DRIVER_VERSION`, `CHANGELOG.md`, 태그 `tuya-ir-v<버전>`을 갱신합니다.
- 인증서 신뢰, sudo, 계정 로그인 같은 보안 관련 입력은 사용자가 직접 합니다.
