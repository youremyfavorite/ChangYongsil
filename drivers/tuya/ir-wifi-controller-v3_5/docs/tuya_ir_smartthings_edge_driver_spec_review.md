# Tuya IR Wi-Fi Controller --- SmartThings Edge Driver 개발 스펙 검토서

-   문서 버전: 0.1 (1차 검토안)
-   작성일: 2026-12-12
-   목적: Tuya IR Wi-Fi Controller를 SmartThings Hub V4에 로컬 연결하기
    위한 Edge Driver 개발 사양 검토

> **문서 상태:** 개발 착수 전 검토안. 공유 대화의 전체 본문은 현재
> 확인할 수 없어, 현재 대화에 남아 있는 장치 정보와 기술 논의만
> 반영했다. 확인되지 않은 프로토콜·DPS·명령 구조는 확정 사양이 아니라
> 검증 항목으로 표시한다.

## 1. 개발 목적 및 범위

Tuya IR Wi-Fi Controller를 SmartThings에 직접 연결하고 SmartThings 앱 및
자동화(Routines)에서 적외선 리모컨 기능을 사용할 수 있도록 전용 Edge
Driver를 개발한다.

### 1.1 기본 설계 원칙

1.  가능한 한 Tuya Cloud에 의존하지 않고 로컬 LAN 통신을 사용한다.
2.  SmartThings Hub V4에서 Edge Driver를 실행한다.
3.  장치 검색·등록, 연결 관리, 상태 조회, IR 학습, IR 송신을 단계적으로
    구현한다.
4.  장치에서 실제로 지원하는 기능과 응답을 확인한 뒤 Capability와 UI를
    설계한다.
5.  IR 송신 성공 여부와 실제 피제어 기기의 상태를 구분한다. 단방향 IR
    장치는 실제 전원 상태를 알지 못할 수 있다.

### 1.2 범위

**포함** - Tuya LAN 연결 및 인증 - 장치 식별 및 등록 - DPS 조회·분석 -
IR 학습 시작 및 결과 수신 - 학습된 IR 데이터 저장·관리 - 저장된 IR 명령
송신 - 연결 복구 및 진단 로그 - SmartThings Capability 및 앱 UI 연동

**초기 범위에서 제외하거나 별도 검토** - Tuya Cloud API 의존 기능 - RF
송신 지원 여부(장치가 실제 지원하는 경우 별도 추가) - 제조사별 에어컨
상태 동기화 및 양방향 제어 - 여러 IR 허브를 동시에 관리하는 고급 기능

## 2. 현재 확인된 개발 환경 및 장치 정보

현재 대화에서 확인 가능한 정보는 다음과 같다.

  항목                현재 확인 내용                     비고
  ------------------- ---------------------------------- ------------------------------
  대상 장치           Tuya IR Wi-Fi Controller           정확한 모델명 미확인
  플랫폼              Samsung SmartThings                
  허브                SmartThings Hub V4                 
  개발 방식           SmartThings Edge Driver            Lua 기반
  네트워크            장치와 허브가 동일 공유기에 연결   사용자 확인
  장치 category       `wnykq`                            `tuyadevices.json` 일부 출력
  `biz_type`          `18`                               `tuyadevices.json` 일부 출력
  `active_time`       `1793167017`                       원본 JSON 일부
  `create_time`       `1793167017`                       원본 JSON 일부
  Tuya 도구           TuyaWizard 0.1.10                  이전 실행 이슈 존재
  Python 환경         Python 3.15.3                      이전 대화에서 확인
  cryptography        51.0.1 설치 시도                   실행 환경 문제 해결 필요
  예상 LAN 프로토콜   Tuya LAN 3.3 가능성                아직 검증되지 않음

**주의:** `category=wnykq`와 `biz_type=18`만으로 정확한 제품 모델,
프로토콜 버전, DPS 구조 또는 IR 기능을 확정할 수 없다. `active_time` 및
`create_time` 역시 장치 기능을 설명하는 값이 아니다.

## 3. 목표 아키텍처

``` text
┌──────────────────────────────┐
│        SmartThings App       │
│  장치 UI / IR 명령 / 자동화  │
└──────────────┬───────────────┘
               │ Capability events/commands
┌──────────────▼───────────────┐
│      SmartThings Hub V4      │
│       Edge Driver (Lua)      │
│                              │
│  ┌────────────────────────┐  │
│  │ Device lifecycle       │  │
│  │ Capability handlers   │  │
│  │ IR command manager     │  │
│  │ Persistent storage     │  │
│  │ LAN protocol module    │  │
│  └────────────────────────┘  │
└──────────────┬───────────────┘
               │ Local TCP/IP
┌──────────────▼───────────────┐
│     Tuya IR Wi-Fi Controller │
│  Tuya LAN protocol / DPS     │
│  IR learning / IR transmit   │
└──────────────┬───────────────┘
               │ Infrared
┌──────────────▼───────────────┐
│       TV / Air conditioner   │
│       Audio / Other devices  │
└──────────────────────────────┘
```

### 3.1 네트워크 전제

-   IR Controller와 SmartThings Hub는 IP 연결이 가능한 동일 LAN에 있어야
    한다.
-   장치 IP가 DHCP로 변경될 수 있으므로 IP 재탐색 또는 재등록 절차를
    고려한다.
-   공유기에서 AP 격리(Client Isolation)가 활성화되어 있으면 로컬 통신이
    차단될 수 있다.
-   로컬 통신에 필요한 포트와 프로토콜은 패킷 분석으로 확인한다.
-   SmartThings Edge Driver가 사용하는 LAN API와 Lua 런타임 제약을 실제
    Hub에서 검증한다.

### 3.2 통신 방식 결정

우선 Tuya LAN 프로토콜을 조사한다. 버전 3.3을 전제로 구현을 시작하지
말고, 장치 정보와 실제 패킷을 통해 버전을 확정한다.

확인할 항목: - TCP 또는 UDP 사용 여부 - 기본 포트 및 장치별 포트 -
프로토콜 버전 - Local Key를 이용한 인증·암호화 방식 - 메시지 프레이밍 및
길이 필드 - 시퀀스 번호와 응답 처리 - heartbeat 및 keep-alive 요구사항 -
DPS JSON 구조와 IR 전용 명령

## 4. 장치 식별 및 등록 사양

### 4.1 확보해야 할 장치 정보

  필드               용도                      상태
  ------------------ ------------------------- ----------------------
  Device ID          장치 고유 식별            미확인
  Local Key          LAN 인증·암호화           미확인
  IP Address         로컬 연결                 공유기에서 확인 필요
  Protocol Version   패킷 인코딩·디코딩        미확인
  Product ID         제품 식별                 미확인
  Category           장치 분류                 `wnykq` 확인
  DPS 목록           장치 기능과 상태 매핑     미확인
  MAC Address        네트워크 식별·탐색 보조   미확인

### 4.2 등록 방식 검토

초기 개발에서는 장치의 Device ID, Local Key, IP 주소 및 프로토콜 버전을
수동 설정하는 방식이 구현과 디버깅에 유리하다. 이후 필요하면 LAN 자동
탐색 및 장치 자동 등록을 추가한다.

Local Key는 민감한 인증 정보로 취급하고 로그에 평문으로 출력하지 않는다.

## 5. 기능 요구사항

우선순위: - **P0:** 첫 번째 동작 가능한 버전에 필수 - **P1:** 안정화
이후 추가 - **P2:** 선택 기능 또는 후속 확장

  기능                  요구사항                                        우선순위
  --------------------- --------------------------------------------- ----------
  장치 연결             지정 IP·포트로 LAN 연결                               P0
  인증                  장치 Local Key 및 프로토콜 버전에 맞는 인증           P0
  상태 조회             DPS 및 연결 상태 조회                                 P0
  IR 송신               지정한 IR 데이터를 장치에 전달                        P0
  IR 학습 시작          장치의 학습 모드 진입                                 P0
  IR 학습 결과 수신     학습 완료·실패 및 결과 데이터 처리                    P0
  명령 저장             학습 데이터를 이름·ID와 함께 저장                     P0
  명령 재송신           저장된 명령을 선택해 송신                             P0
  재연결                네트워크 단절 후 재접속                               P0
  명령 삭제             저장된 IR 명령 제거                                   P1
  명령 편집·이름 변경   명령 메타데이터 관리                                  P1
  RF 지원               장치가 RF를 지원하는 경우 확장                        P2
  복수 허브·장치        다중 장치 관리                                        P2

## 6. SmartThings Capability 및 UI 설계

### 6.1 설계 원칙

-   표준 Capability가 의미상 맞는 경우 우선 사용한다.
-   IR 명령 송신은 실제 기기 상태 변경과 동일하게 표현하지 않는다.
-   IR 학습·명령 관리처럼 표준 Capability로 표현하기 어려운 기능은
    커스텀 Capability 또는 별도 명령 인터페이스를 검토한다.
-   커스텀 Capability를 사용할 경우 SmartThings 개발자 문서의
    스키마·명령·상태·UI 제약을 확인한다.

### 6.2 후보 Capability

  -----------------------------------------------------------------------
  Capability              검토 목적               비고
  ----------------------- ----------------------- -----------------------
  `refresh`               상태 갱신               표준 기능

  `healthCheck`           연결 상태 표현          지원 방식 확인

  `button`                사전 정의된 IR 명령     버튼 개수·명령 매핑
                          실행                    검토

  `switch`                단순 전원 명령 표현     실제 상태 피드백이 있을
                                                  때만 신중히 사용

  Custom Capability       학습 시작, 명령 관리 등 필요 시 생성
  -----------------------------------------------------------------------

### 6.3 UI 구성 목표

``` text
Tuya IR Controller
├── 연결 상태
├── IR 명령
│   ├── 전원
│   ├── 온도 +
│   ├── 온도 -
│   ├── 모드
│   ├── 풍량
│   └── 회전
├── IR 학습
│   ├── 학습 시작
│   ├── 학습 상태
│   └── 학습 결과
└── 명령 관리
    ├── 저장된 명령 목록
    ├── 명령 실행
    ├── 이름 변경
    └── 삭제
```

위 항목은 목표 UI 예시다. 실제 SmartThings 앱에서 지원되는 표현 방식과
커스텀 Capability UI 제약을 확인한 후 확정한다.

## 7. IR 데이터 및 명령 관리

### 7.1 논리 데이터 모델

다음은 드라이버 내부에서 사용할 수 있는 논리 모델 예시이며, 실제 Tuya
장치의 패킷 구조를 의미하지 않는다.

``` json
{
  "commands": [
    {
      "id": "aircon_power",
      "name": "에어컨 전원",
      "type": "ir",
      "payload": "<learned_ir_data>",
      "created_at": "<timestamp>"
    },
    {
      "id": "aircon_temp_up",
      "name": "온도 올리기",
      "type": "ir",
      "payload": "<learned_ir_data>",
      "created_at": "<timestamp>"
    }
  ]
}
```

### 7.2 저장 요구사항

-   명령마다 고유 ID를 부여한다.
-   표시 이름과 실제 IR Payload를 분리한다.
-   학습 결과가 유효한 경우에만 저장한다.
-   중복 이름 및 ID 충돌을 처리한다.
-   Hub 또는 Driver 재시작 후 데이터가 유지되어야 한다.
-   명령 삭제 시 저장 데이터와 UI 상태가 일관되게 갱신되어야 한다.
-   저장 가능한 최대 데이터 크기와 개수는 Edge Driver 저장소 제약을
    확인한 후 정한다.

### 7.3 저장 위치 검토

SmartThings Edge Driver의 영속 저장 기능을 우선 검토한다. 장치별 데이터
범위, 저장 용량, 직렬화 방식 및 API 제약을 확인한 후 구현한다. Hub 로컬
파일시스템에 임의 파일을 저장하는 방식은 지원된다고 가정하지 않는다.

## 8. Edge Driver 내부 모듈 구조 제안

``` text
tuya-ir-edge/
├── config.yml
├── fingerprints.yml
├── profiles/
│   └── tuya-ir.yml
├── src/
│   ├── init.lua
│   ├── device_handler.lua
│   ├── discovery.lua
│   ├── tuya_protocol.lua
│   ├── tuya_crypto.lua
│   ├── lan_connection.lua
│   ├── dps_handler.lua
│   ├── ir_handler.lua
│   ├── command_store.lua
│   └── logger.lua
└── README.md
```

### 모듈 책임

  모듈                   책임
  ---------------------- ------------------------------
  `init.lua`             Driver 생성 및 초기화
  `device_handler.lua`   장치 생명주기 및 이벤트
  `discovery.lua`        LAN 장치 탐색
  `tuya_protocol.lua`    Tuya 메시지 프레이밍·파싱
  `tuya_crypto.lua`      프로토콜 버전에 맞는 암호화
  `lan_connection.lua`   Socket 연결·송수신·재연결
  `dps_handler.lua`      DPS 요청·응답 해석
  `ir_handler.lua`       IR 학습 및 송신
  `command_store.lua`    학습 데이터 영속 저장
  `logger.lua`           진단 로그 및 민감정보 마스킹

모듈 분리는 제안 구조다. 실제 SmartThings Edge Lua 라이브러리와
런타임에서 사용 가능한 API에 맞춰 조정한다.

## 9. 개발 환경 및 도구

  도구                 목적
  -------------------- ---------------------------------
  SmartThings CLI      Edge Driver 패키징·배포·로그
  Lua                  Edge Driver 구현
  SmartThings Hub V4   실제 실행 및 통합 테스트
  TuyaWizard           Tuya 장치 정보 추출
  Python               추출 데이터 분석 및 테스트 보조
  Wireshark            LAN 패킷 분석
  TCP 테스트 도구      연결·응답 검증

### 9.1 TuyaWizard 실행 환경 이슈

이전 대화에서 확인된 문제: - TuyaWizard 0.1.10 사용 - Python 3.15.3
환경 - `cryptography` 51.0.1 설치 시도 -
`pipx run --spec tuyawizard tuyawizard --postprocess` 실행 시
`ModuleNotFoundError: cryptography` 발생 - 실행 파일 경로:
`/Users/shawn/.local/bin/tuyawizard`

개발 전에 격리된 Python 환경에서 TuyaWizard와 의존성 설치 상태를
정리하고, 장치 정보 추출이 재현 가능하게 동작하도록 해야 한다. Python
3.15와 패키지 호환성을 가정하지 말고 해당 도구가 지원하는 Python 버전을
확인한다.

## 10. 테스트 및 검증 계획

  ID    테스트             합격 기준
  ----- ------------------ ------------------------------------------
  T01   장치 IP 연결       Hub에서 장치에 연결 가능
  T02   인증               유효한 Local Key로 응답 수신
  T03   잘못된 인증        명확한 오류 처리, 민감정보 미노출
  T04   DPS 조회           응답을 안정적으로 파싱
  T05   IR 학습 시작       장치가 학습 모드에 진입
  T06   IR 학습 완료       유효한 Payload 수신
  T07   IR 송신            대상 기기가 명령에 반응
  T08   명령 저장          저장 후 재조회 가능
  T09   Hub 재시작         저장된 명령 유지
  T10   장치 재시작        자동 재연결 가능
  T11   공유기 연결 단절   오류 표시 후 복구
  T12   반복 송신          연속 명령에서 데이터 손상·응답 혼선 없음
  T13   잘못된 Payload     Driver가 중단되지 않고 오류 처리
  T14   장시간 연결        메모리·Socket 누수 없이 안정 동작

IR 송신 테스트에서는 Driver가 명령을 전송했다는 사실과 실제 피제어
기기가 동작했다는 사실을 별도로 확인한다.

## 11. 주요 리스크 및 대응

  -----------------------------------------------------------------------
  리스크                  영향                    대응
  ----------------------- ----------------------- -----------------------
  프로토콜 버전 오판      통신 실패               패킷과 장치 응답으로
                                                  버전 확정

  DPS 구조 미확인         IR 기능 구현 불가       Tuya 앱·도구·패킷
                                                  분석으로 매핑

  Local Key 오류          인증 실패               원본 장치 정보 재확인

  암호화 구현 차이        Payload 해석 실패       프로토콜 버전별
                                                  공식·검증된 구현 확인

  DHCP IP 변경            장치 연결 단절          재탐색 및 IP 갱신

  IR 학습 비동기 처리     결과 누락·타임아웃      상태 머신 및 타임아웃
                                                  설계

  저장 공간 제한          학습 명령 저장 실패     용량·개수 제한 및 오류
                                                  안내

  단방향 IR 특성          실제 기기 상태 불일치   명령 송신과 상태
                                                  피드백을 구분
  -----------------------------------------------------------------------

## 12. 개발 단계 및 완료 조건

### 1단계 --- 장치 분석

-   `tuyadevices.json` 전체 확보
-   Device ID, Local Key, Product ID, IP 확인
-   프로토콜 버전 확인
-   DPS 목록 확보
-   IR 학습·송신 패킷 식별

**완료 조건:** 장치의 인증·상태 조회·IR 관련 DPS 및 명령 구조가
문서화되어야 한다.

### 2단계 --- LAN 통신 구현

-   TCP/UDP 연결 방식 확인
-   메시지 프레이밍 구현
-   암호화·복호화 구현
-   DPS 요청 및 응답 파싱
-   오류·재접속 처리

**완료 조건:** Hub 또는 개발 테스트 환경에서 인증 후 DPS 응답을
안정적으로 읽을 수 있어야 한다.

### 3단계 --- IR 기능 구현

-   학습 시작
-   학습 완료·실패 처리
-   Payload 저장
-   저장된 명령 송신
-   명령 삭제 및 이름 관리

**완료 조건:** 학습한 명령을 저장하고 Hub 재시작 후에도 다시 송신할 수
있어야 한다.

### 4단계 --- SmartThings 통합

-   Driver 및 Profile 구성
-   Capability 연결
-   앱 UI 검증
-   자동화에서 명령 실행
-   장치 상태 및 연결 오류 표시

**완료 조건:** SmartThings 앱과 자동화에서 핵심 IR 기능을 사용할 수
있어야 한다.

### 5단계 --- 안정화

-   Hub·장치·공유기 재시작 테스트
-   장시간 연결 테스트
-   반복 송신 테스트
-   오류 로그 및 민감정보 마스킹 검증

**완료 조건:** 일반적인 네트워크 단절과 재시작 상황에서 수동 재설정 없이
복구되어야 한다.

## 13. 개발 착수 전 확정해야 할 질문

아래 정보가 확보되면 추정이 아닌 실제 장치 사양에 기반해 구현 명세를
확정할 수 있다.

1.  IR Controller의 제조사·모델명 또는 제품 상세 페이지
2.  `tuyadevices.json` 전체 내용
3.  TuyaWizard가 추출한 Device ID, Local Key, IP, 프로토콜 버전, DPS
    정보
4.  Tuya 앱에서 IR 학습 및 송신이 정상 동작하는지
5.  IR만 필요한지, RF 기능도 필요한지
6.  기존에 검토한 Callaway의 `Tuya IR Remote (LAN)` 드라이버에서
    재사용하고 싶은 기능 또는 코드가 있는지

## 14. 1차 결론

현재 조건에서는 **SmartThings Hub V4에서 실행되는 Tuya LAN 기반 전용
Edge Driver**를 개발하는 방향이 타당하다. 장치와 Hub가 동일 공유기에
연결되어 있다는 점은 로컬 통신 설계에 유리하다.

다만 `category=wnykq`, `biz_type=18` 및 프로토콜 3.3 예상 정보만으로
실제 IR 기능을 구현할 수는 없다. 개발의 첫 번째 관문은 장치의 실제
프로토콜 버전, DPS 구조, IR 학습·송신 명령을 확인하는 것이다.

따라서 다음 작업 순서는 다음과 같이 권장한다.

1.  TuyaWizard 실행 환경을 정상화한다.
2.  장치 정보와 DPS를 추출한다.
3.  IR 학습 및 송신 과정의 실제 명령·응답을 분석한다.
4.  LAN 통신 모듈을 먼저 구현하고 검증한다.
5.  검증된 프로토콜을 기반으로 Edge Driver와 SmartThings UI를 구현한다.

------------------------------------------------------------------------

## 부록 A. 확인된 정보와 미확인 정보 구분

  -----------------------------------------------------------------------
  구분                                항목
  ----------------------------------- -----------------------------------
  확인                                SmartThings Hub V4 사용

  확인                                Tuya IR Wi-Fi Controller와 Hub가
                                      동일 공유기에 연결

  확인                                `tuyadevices.json` 일부에
                                      `category=wnykq`, `biz_type=18`
                                      존재

  확인                                TuyaWizard 0.1.10 관련 실행 오류가
                                      있었음

  미확인                              정확한 IR Controller 모델명

  미확인                              Device ID 및 Local Key

  미확인                              실제 프로토콜 버전

  미확인                              TCP/UDP 포트

  미확인                              DPS 전체 구조

  미확인                              IR 학습·송신의 실제 패킷 및 Payload

  미확인                              RF 지원 여부
  -----------------------------------------------------------------------

## 부록 B. 참고 자료

-   SmartThings Edge Drivers 개발 문서:
    https://developer.smartthings.com/docs/edge-device-drivers/
-   SmartThings CLI 문서:
    https://developer.smartthings.com/docs/sdks/cli/
-   Tuya 개발자 문서: https://developer.tuya.com/en/docs/
-   Tuya LAN 프로토콜 관련 구현은 실제 장치 프로토콜 버전을 확인한 뒤
    참고한다.

> 이 문서는 개발 방향과 검증 항목을 정리한 1차 검토서다. 프로토콜·DPS·IR
> Payload에 관한 미확인 사항은 구현 전에 실측 또는 재현 가능한 자료로
> 검증해야 한다.
