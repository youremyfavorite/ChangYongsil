# ChangYongsil

Chang Yŏngsil: 스마트홈 관련 드라이버와 유틸리티 모음입니다.

## 결과물

| 종류 | 경로 | 설명 |
|---|---|---|
| SmartThings Edge 드라이버 | [`drivers/tuya/ir-wifi-controller-v3_5`](drivers/tuya/ir-wifi-controller-v3_5/README.md) | Tuya Smart IR 컨트롤러(LAN 프로토콜 3.5)를 클라우드 없이 Hub에서 제어. IR 학습과 송신 |
| 도구 | [`tools/`](tools) | Tuya export 요약(`inspect_tuya_dump.py`), 드라이버 프로토콜 실기 시험(`live_test.lua`) |

## 문서
- [레포 설계](docs/REPO_DESIGN.md): 디렉터리 구조, 규칙, 개발 흐름, 구조 개선 제안
- [작업 인수인계](docs/HANDOFF.md): 새 PC 준비, SmartThings 자원, 현재 상태, 남은 일
- 드라이버 문서는 각 드라이버의 `docs/`에 있습니다.

## 보안
이 저장소는 공개 저장소입니다. Local Key, 토큰 같은 비밀 값은 커밋하지 않습니다(`.gitignore` 참조).
