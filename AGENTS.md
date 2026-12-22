# AGENTS.md — AI 코딩 에이전트 공통 규칙

이 저장소에서 일하는 모든 AI 에이전트(Antigravity, Claude Code, Codex 등)가 버전과 관계없이 지키는 규칙이다.
프로젝트 소개는 [README](README.md), 실행·테스트 방법은 [개발 가이드](docs/DEVELOPMENT_GUIDE.md), 현재 범위는 [v2.1~v3.0 문서 인덱스](docs/plans/v2.1-v3.0/00_README.md)를 본다.
규칙이 다른 문서와 충돌하면 이 파일의 개인정보·안전 규칙이 우선하고, 충돌 사실을 사용자에게 보고한다.

## 0. 세션 시작

도구가 이 파일을 자동으로 읽더라도, 작업을 맡기는 프롬프트에 아래 문장을 함께 넣는다. 자동 인식과 규칙 준수는 별개이기 때문이다.

```text
작업 전에 저장소 루트의 AGENTS.md를 읽고, 이번 작업에 해당하는 규칙(개인정보·git 금지·테스트 DB 사용 등)을 3줄 이내로 요약한 뒤 시작한다. AGENTS.md와 이 프롬프트가 충돌하면 더 엄격한 쪽을 따르고 충돌을 보고한다.
```

에이전트는 시작할 때 해당 규칙을 요약해 보이고, 요약에 빠진 규칙이 있으면 사용자가 바로잡는다.

## 1. 개인정보와 비밀값 (예외 없음)

이 서비스는 학생·보호자 데이터(이름, 연락처, 출결, 성적)를 다룬다. 학생은 미성년자일 수 있다.

- 읽지 않는다: `.env`, `.env.*`(`.env.example` 제외), `.claude/`, `.dev-data/`, 저장소 밖의 실제 학원 엑셀 파일.
- 저장소의 `data/`, `tests/fixtures/`, `sql/seed_postgresql.sql`는 가상 데이터다. 새 데이터도 가상으로 만들고 `example.invalid` 같은 예약 도메인을 쓴다.
- 코드·문서·커밋·로그·프롬프트에 실명, 연락처, 비밀번호, 토큰, 접속 URL(DB·관리 콘솔)을 쓰지 않는다. 비밀값은 현재 셸의 환경변수로만 다룬다.
- `git log`를 출력할 때 작성자 이메일이 보이는 형식을 쓰지 않는다(예: `git log --format='%h %ad %s'`).
- 학생 데이터나 재식별 가능한 학습 데이터를 외부 AI API에 보내는 기능을 만들지 않는다(2026-11-28 AI 범위 제외 결정).
- 실제 문자·이메일을 보내지 않는다. 발송은 `MockSender`만 쓴다.

## 2. 역할 분담

| 작업 | 담당 |
|---|---|
| 코드 작성 | 주로 Antigravity(외부 네트워크 사용 없음) |
| 로컬 테스트 실행 | Antigravity · Claude Code · Codex 중 사용자가 지정한 에이전트 |
| 코드 검증·리뷰 | Claude Code 또는 Codex |
| 브랜치·커밋·push·PR·CI 확인 | Claude Code만 |
| 범위·정책·병합·배포 결정 | 사용자 |

- git 쓰기 작업(commit·push·PR·태그)은 Claude Code만 한다. 다른 에이전트가 요청받으면 거절하고 사용자에게 알린다. 한 작업 트리에서 여러 에이전트가 git을 만지면 충돌한다.
- 검증은 코드를 작성한 세션이 아닌 다른 에이전트나 새 세션이 한다. 다른 에이전트의 보고를 믿지 않고 직접 실행해서 확인한다. 실행한 적 없는 코드를 "통과"로 보고하지 않는다([사례](docs/troubleshooting/v2.1-e2e-first-run.md)).
- 여러 에이전트가 동시에 일할 때는 같은 파일을 함께 고치지 않는다. 격리 테스트 DB(`55432`)는 한 번에 한 에이전트만 쓴다. 통합 테스트와 E2E 시드가 테이블을 비우므로, 동시에 돌려야 하면 각자 일회용 컨테이너를 쓴다.

## 3. Git과 GitHub

- `main`은 Ruleset으로 보호된다. 모든 변경은 브랜치 → PR → CI(`Backend`·`Frontend`·`E2E`) 통과 → 병합 순서다. force push 금지.
- CI Job 이름을 바꾸지 않는다. 바꾸면 필수 검사가 영원히 대기 상태가 된다([`docs/ci/main-ruleset.md`](docs/ci/main-ruleset.md)).
- commit·push·병합·태그는 사용자가 승인한 뒤에만 한다. 커밋 전에 추가된 내용에 비밀값·개인정보가 없는지 확인한다.

## 4. 데이터베이스

- 개발 DB(`55431`)에서는 파괴적 테스트를 하지 않는다. `TRUNCATE`하는 통합 테스트와 E2E 시드는 격리 테스트 DB(`55432`)나 일회용 컨테이너에서만 돌린다.
- 스키마는 Alembic Migration으로만 바꾼다. 개발 DB에 Migration을 적용하기 전에 백업한다. 운영 DB(Neon)는 건드리지 않는다.
- Migration을 바꾸면 ERD를, API를 바꾸면 OpenAPI를 다시 만들고 `--check`로 확인한다(개발 가이드 5절). CI `Backend` job도 같은 검사를 하므로, 다시 만들지 않으면 병합할 수 없다.
- Docker 컨테이너·볼륨은 옮기거나 지우거나 초기화하지 않는다. 멈출 때는 `stop`만 쓴다.

## 5. 로컬 환경 (Windows)

- C 드라이브 공간이 부족하다. 캐시·임시 파일·백업·결과물은 D 드라이브에 둔다. 명령 전에 `. .\scripts\use-d-drive-dev-env.ps1`을 현재 세션에만 적용한다.
  - 예외: 개발 DB 덤프의 C: 사본(`%LOCALAPPDATA%\AcademyLearningOps\backups`, KB 단위)은 허용한다. Docker 데이터와 다른 디스크에 사본을 두기 위해서다(2026-12-21 사용자 승인, [복원 런북](docs/database/restore-runbook.md)).
- Docker 데이터 드라이브는 USB 저장장치다. 오래 걸리는 실행(측정 등)을 시작하기 전에 `scripts/check-dev-environment.ps1`을 실행하고, `Get-CimInstance Win32_DiskDrive`에 예전 microSD 리더(`SMI USB DISK`)가 보이면 사용자에게 알린다([장애 기록](docs/troubleshooting/docker-data-disk-corruption-2026-12.md) 4.3절).
- 정상 동작하는 `backend/.venv`와 `node_modules`는 다시 설치하지 않는다. 새 의존성은 사용자 승인 후에만 추가한다.
- Dependabot PR(`.github/dependabot.yml`)은 자동 병합하지 않는다. CI 세 Job 통과와 사용자 승인 후에만 병합한다. 백엔드 PR은 Dependabot이 `pyproject.toml`과 `backend/requirements/ci-constraints.txt`를 함께 고친다(2026-12-15 확인). 한쪽만 바뀌어 Backend가 실패하면 constraints를 다시 만든다(설정 파일 주석 참고).
- major 업데이트는 CI 통과만으로 병합하지 않는다. 패키지의 `engines`가 로컬·CI Node 버전과 맞는지 보고, 일회용 작업 트리에서 Windows 빌드를 확인한다.

## 6. 범위와 완료 기준

- 승인된 범위 안에서만 구현한다. 새 화면·API·테이블·인프라는 기존 기능으로 해결할 수 없을 때만 제안하고 승인을 받는다.
- 조건부 v3.0은 운영에서 재현된 Gap과 별도 승인이 있어야 시작한다([06_V30_CONDITIONAL](docs/plans/v2.1-v3.0/06_V30_CONDITIONAL.md)).
- "오늘"은 `app.clock.business_today()`(한국 날짜)로 구한다. 서버 시계를 쓰는 `date.today()`는 앱 코드에 쓰지 않는다. UTC 서버에서는 한국 시간 00~09시에 하루 어긋나기 때문이며, `tests/test_clock.py`가 막는다.
- 지켜야 할 지표 의미: 출석률 = (출석+지각) ÷ (입력 − 인정결석). 미입력은 결석도 0점도 아니며, 분모가 0이면 N/A다.
- 테스트가 실패하면 단언을 지우거나 기준을 낮추지 않는다. 원인을 찾아 보고한다.
- 완료 보고에는 실행한 명령, 실제 결과, 실행하지 못한 검사를 구분해 적는다. 빌드 성공·테스트 통과·배포 성공을 섞어 말하지 않는다.

## 7. 검증 명령

```powershell
. .\scripts\use-d-drive-dev-env.ps1
.\scripts\verify-all.ps1                 # Ruff → DB 없는 pytest → oxlint → Vitest → build
.\scripts\run-postgres-integration.ps1   # 격리 테스트 DB 전용
```

전체 Vitest는 약 5~10분 걸린다. 수정 중에는 영향받는 폴더만 돌리고 마지막에 전체를 한 번 돌린다. E2E 절차는 개발 가이드 4절에 있다.
