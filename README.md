# Academy LearningOps

학원 직원(관리자·선생님·조교)을 위한 **수업·출결·성적 관리와 학부모 성적 안내 메시지** 웹서비스입니다.
Java Swing 데스크톱 프로그램(v1.x)을 **FastAPI + React + PostgreSQL** 웹서비스(v2.0.0)로 전환했습니다.

**시연:** https://academy-message-manager.vercel.app (직원 계정 로그인 필요, 가상 데이터만 있음)

> 학부모 메시지 발송은 **모의 발송(Mock)** 입니다. 실제 문자·이메일은 보내지 않습니다.

저장소 이름 AcademyMessageManager는 v1.x(Java) 시절 이름이며, v2.0.0부터 Academy LearningOps로 바뀌었습니다.

## 한눈에 보기

학원 조교로 일하며 직접 겪은 반복 업무(출결·성적 정리, 학부모 성적 안내 메시지 작성)를 웹서비스로 자동화했습니다.

| 영역 | 한 일 | 근거 |
|---|---|---|
| **정합성·동시성** | 메시지 발송과 출결·성적 저장 사이의 경쟁 상태(TOCTOU) 등 4건 수정. 발송 전에 원본 행을 잠그고 원본이 바뀌면 발송을 막으며, 멱등 키와 "메시지당 발송 성공 1회" 제약으로 같은 메시지의 중복 발송을 막음. 새 회귀 테스트 23건이 수정 전 실패 → 수정 후 통과 | [정합성 수정 보고서](docs/reviews/phase11_3_integrity_remediation.md) · [발송 코드](backend/app/modules/notifications/service.py) · [멱등·원본 변경 테스트](backend/tests/test_phase8_notifications_integration.py) |
| **SQL 성능** | 반 단위 출결 쿼리 369.8 ms → 45.9 ms(`EXPLAIN ANALYZE`, 합성 출결 55,682행. API 전체 응답 시간이 아님) | [Phase 10 보고서 14절](docs/archive/phases/phase10-learning-analytics.md#14-성능-테스트-db-합성-데이터에서-실측-끝나면-rollback) |
| **품질 자동화** | PR마다 백엔드·프론트엔드·브라우저 E2E를 CI로 실행하고, 세 검사가 모두 통과해야 `main`에 병합(Ruleset). 의존성은 Dependabot이 매주 제안 | [CI 설정](.github/workflows/ci.yml) · [main Ruleset](docs/ci/main-ruleset.md) |
| **AI 활용 판단** | 학생 개인정보를 외부 AI로 보낼 수 없어 서비스에는 AI 기능을 넣지 않고 규칙 기반으로 자동화. 개발에는 AI 코딩 에이전트를 쓰되 공통 규칙, 작성자와 다른 검증자, CI로 통제 | [AI 범위 제외 결정](docs/plans/v2.1-v3.0/00_README.md#ai-범위-제외-결정) · [AGENTS.md](AGENTS.md) |

## 개발 배경

학원 조교로 근무하며 학생별 출결·과제·시험 결과를 정리하고 학부모에게 성적 안내 메시지를 작성하는 반복 업무의 비효율성을 발견했습니다. 이를 해결하기 위해 Excel·CSV 기반의 데이터 처리부터 메시지 자동 생성 및 이메일 발송까지 지원하는 Java Swing 데스크톱 프로그램을 개발했습니다.

이후 기능이 확장됨에 따라 비즈니스 로직과 데이터 접근 계층 간의 높은 결합도, 유지보수 및 테스트의 어려움, 단일 사용자 중심의 실행 환경이라는 한계가 드러났습니다.

이를 개선하기 위해 다음과 같은 과정을 거쳐 시스템을 발전시켰습니다.

- **v1.1 — 백엔드 리팩토링:** 도메인 로직 분리 및 의존성 역전·주입을 통한 유지보수성과 테스트 가능성 개선
- **v1.2 — 데이터베이스 재설계:** Oracle에서 PostgreSQL로 전환하고, 프로젝트 전용 데이터베이스 구성 및 성적 데이터의 저장 구조 개선을 통해 데이터 관리 체계를 정비
- **v2.0 — 웹서비스 전환:** FastAPI와 React 기반의 다중 사용자 웹서비스 구축 및 인증·인가, 데이터 정합성, 동시성 제어 강화

최종적으로 단순한 메시지 자동 생성 프로그램을 넘어, 학원 직원이 역할에 따라 학생·수업·출결·성적 데이터와 메시지 처리 현황을 통합적으로 관리할 수 있는 웹서비스로 발전시켰습니다.

자세한 개발 과정과 기술적 개선 사항은 [Development History](docs/DEVELOPMENT_HISTORY.md)를 참고해 주세요.

현재 웹서비스는 실제 학원 운영에 적용되지 않았으며, 가상 데이터를 기반으로 기능 및 업무 처리 성능을 검증했습니다.

## 주요 기능

| 업무 영역 | 기능 |
|---|---|
| 학생·반·수강 관리 | 반 등록·종료, 학생 등록과 수강 등록, 반별 학생, 휴원·복귀, 보호자 메일 주소 변경(관리자) |
| 수업·출결·성적 관리 | 수업 회차, 출결(출석·지각·결석·인정결석), 과제 등급, 평가·점수, 진도표. 동시 수정 충돌 감지 |
| 주간 엑셀 검증·반영 | 시간대(시트) 선택 → 미리보기(저장 안 함) → 확정. 앱과 같은 행은 건너뛰고, 신규·복귀 학생을 판단 |
| 학부모 안내 메시지 | 템플릿 → 초안 생성 → 검토 → 확정 → **모의 발송** → 실패 재시도. 반 단위 일괄 처리, 누락·예외 생성, 처리 현황, 대시보드 할 일 |
| 학습 분석·직원 권한 | 출결 입력 완료율·출석률, 성적 분석, 관심 필요 학생, 학생 학습 현황. 직원 계정(관리자·선생님·조교)과 담당 반 배정, 서버 세션·CSRF, 로그인 시도 제한, 60분 유휴 시 자동 로그아웃, 비밀번호 변경·재설정 코드 |

권한은 서버가 판정합니다. 선생님·조교는 배정된 반의 데이터만 볼 수 있습니다.

## 화면

> 모든 화면은 가상 데이터로 촬영했습니다.

**대시보드**: 오늘 수업과 남은 성적 안내 할 일

<img src="docs/images/web-dashboard.png" alt="대시보드" width="820">

| 출결 입력 | 주간 엑셀 업로드 |
|---|---|
| <img src="docs/images/web-attendance.png" alt="출결 입력" width="400"> | <img src="docs/images/web-excel-upload.png" alt="엑셀 업로드" width="400"> |
| **메시지 처리 현황**(검토·확정·모의 발송) | **출결 분석** |
| <img src="docs/images/web-message-status.png" alt="메시지 처리 현황" width="400"> | <img src="docs/images/web-attendance-analytics.png" alt="출결 분석" width="400"> |

<details>
<summary>Java 데스크톱(v1.x)과 웹(v2.0.0) 화면 비교</summary>

| 업무 | Java 데스크톱(v1.x) | 웹(v2.0.0) |
|---|---|---|
| 성적 안내 메시지 | 전체 생성 → 학생별 수정 → 발송 대상 선택·확인 → Gmail로 실제 발송. 발송 로그·실패 재시도 | 초안 → 검토 → **확정(승인 기록)** → 모의 발송. 원본이 바뀌면 발송 차단, 중복 발송 방지, 반 단위 일괄 처리 |
| | <img src="docs/images/java-message-generation.png" alt="Java 메시지 생성" width="380"> | <img src="docs/images/web-message-status.png" alt="웹 메시지 처리 현황" width="380"> |
| 학생 관리 | 한 PC에서 분반별 학생 조회·수정 | 관리자가 학생·수강을 등록하고, 선생님·조교는 담당 반만 조회 |
| | <img src="docs/images/java-students.png" alt="Java 학생 관리" width="380"> | <img src="docs/images/web-students.png" alt="웹 학생 관리" width="380"> |

</details>

항목별 비교와 개선 근거는 [Development History 9절](docs/DEVELOPMENT_HISTORY.md#9-legacy--web-비교-개선-항목별-근거)에 있습니다.

## 핵심 기술 성과

| 성과 | 결과 | 측정 조건 | 근거 |
|---|---|---|---|
| 메시지 발송 정합성·동시성 | 원본 검사와 출결·성적 저장 사이의 경쟁 상태(TOCTOU) 등 4건 수정. 신규 회귀 테스트 23건 모두 수정 전 실패 → 수정 후 통과, 당시 전체 회귀 204건 통과 | 격리 PostgreSQL 테스트 DB, Phase 11-3(2026-11) | [정합성 수정 보고서](docs/reviews/phase11_3_integrity_remediation.md) |
| 출결 분석 SQL 최적화 | 반 단위 출결(학생별) 쿼리 실행 시간 369.8 ms → 45.9 ms | `EXPLAIN ANALYZE` Execution Time, 테스트 DB 합성 데이터(출결 55,682행, 1년, 30명 반). API 전체 응답 시간이 아님 | [Phase 10 보고서 14절](docs/archive/phases/phase10-learning-analytics.md#14-성능-테스트-db-합성-데이터에서-실측-끝나면-rollback) |
| 로그인 시도 제한 동시성 결함 수정 | 같은 계정 병렬 오답 30건 중 차단(429) 0건 → 25건 | 격리 DB, 단일 프로세스. 카운터가 서버 메모리에 있어 워커 1개 전제 | [보안 후속 검증](docs/reviews/phase11_2_b2_followup_results.md) |
| 관측성 실험(ADR A16 검증) | 기존 구조화 로그로 충분하다는 A16을 부하 측정으로 검증해 **"Gap 없음"** 판정. 동시 5명 이하 p95 87~91 ms(지표), 5xx 0건. 보충 실행(H2-L)에서 풀 타임아웃 503 60건이 모두 로그 `error_type=TimeoutError`로 남아, DB 정지 503 269건(`OperationalError`)과 구분됨. 계획 단계의 "구분할 수 없다"는 가설은 틀렸다 | 로컬 PC 1대, k6 VU 1~40, uvicorn 워커 1, 격리 테스트 DB, 가상학생 60명·5개 반(2026-12-21). 운영(Render·Neon) 성능이 아님 | [측정 기록과 판정](docs/experiments/observability-results.md#판정-계획서-9절) · [ADR A16 메모](docs/plans/v2.1-v3.0/03_ARCHITECTURE_ADR.md#a16-메모-운영-로그-판단의-측정-근거-2026-12-21) |
| 엑셀 업로드 서버 처리 시간 | 가상 학생 1,000명·50개 반 파일: 미리보기 중앙값 637.5 ms(481~696), 확정(저장+초안 생성) 16,176.5 ms(14,690~16,703). 60 → 1,000명(16.7배)에서 확정 시간 14.7배, 학생당 15.6~18.4 ms. 15회 모두 오류 없이 저장 행 수 = 엑셀 행 수 | 로컬 PC 1대(API·DB·클라이언트 동일), 워커 1, 격리 테스트 DB, 동시 사용자 없음, 규모마다 5회 중 2~5회차 중앙값(2026-12-21). 운영 성능·실제 학원 규모가 아님 | [BENCHMARK 10절](docs/BENCHMARK.md#10-서버-처리-시간--엑셀-미리보기확정-603001000명) |

가상 학생 60명의 메시지 검토부터 모의 발송·결과 확인까지의 업무 시간 실측(1회, 약 5분)과 그 조건은 [BENCHMARK](docs/BENCHMARK.md)에 있습니다. Java와 웹의 조작 단계 수를 코드에서 센 비교(실측 아님)는 [BENCHMARK 11절](docs/BENCHMARK.md#11-업무-조작-단계-비교-코드-기준)에 있습니다.
다른 검증 보고서는 [기술 검증 인덱스](docs/troubleshooting/README.md)에서 찾을 수 있습니다.

## 아키텍처

```text
React (Vite, Ant Design)
  │  /api  (세션 쿠키 + X-CSRF-Token)
  ▼
FastAPI ── 미들웨어: Origin 허용 목록, 본문 크기 제한, 보안 헤더, 개인정보 없는 오류 로그
  │  Router → Service(업무 규칙·트랜잭션·권한·감사) → Repository(SQLAlchemy)
  ▼
PostgreSQL 17 (FK·CHECK·UNIQUE·EXCLUDE 제약, Alembic Migration 001~011)
```

- 구조: FastAPI 앱 하나와 PostgreSQL 하나로 이루어진 **모듈형 모놀리스**입니다. 마이크로서비스(MSA)와 Kafka는 쓰지 않습니다. 출결·성적 저장과 메시지 발송 검사를 한 DB 트랜잭션과 행 잠금으로 묶어 정합성을 지키기 때문입니다([ADR 0002 모듈형 모놀리스](docs/decisions/0002-modular-monolith.md), [이벤트 설계 보류](docs/archive/phases/phase6-event-architecture-design.md))
- 백엔드 모듈: `auth`, `learningops`, `academics`, `lesson_upload`, `notifications`, `message_operations`, `analytics`
- 동시성: 행 잠금과 버전 검사, 멱등 키, 메시지당 발송 성공 1회 제약, 엑셀 확정의 반별 잠금
- 데이터베이스 구조: [ERD](docs/database/ERD.md)(테이블 20개, 코드에서 자동 생성)
- API 명세: [API 요약](docs/api/README.md)(엔드포인트 82개, 권한·CSRF 표시) · [openapi.json](docs/api/openapi.json)(코드에서 자동 생성, ERD와 함께 CI가 최신 여부를 검사)

## 기술 스택

| 구분 | 사용 기술 |
|---|---|
| Backend | Python 3.12, FastAPI, Pydantic, SQLAlchemy 2.1, Alembic, Psycopg 3, Uvicorn, Argon2, openpyxl + defusedxml |
| Frontend | React 19, TypeScript, Vite, Ant Design, TanStack Query, Axios, React Router |
| Database | PostgreSQL 17 |
| Test·Quality | pytest, Vitest, Testing Library, Playwright, Ruff, oxlint, GitHub Actions CI |
| Infra | Docker Compose(로컬 DB), 배포: Vercel(React) · Render(FastAPI) · Neon(PostgreSQL) |

## 버전 이력

| 버전 | 날짜 | 내용 |
|---|---|---|
| [`v1.0-legacy`](https://github.com/MyungjuKim0524/AcademyMessageManager/tree/v1.0-legacy) | 2026-08-21 | Java Swing + Oracle 데스크톱 프로그램 |
| [`v1.1.0`](https://github.com/MyungjuKim0524/AcademyMessageManager/tree/v1.1.0) | 2026-09-01 | 도메인·포트 계층 분리, 단위 테스트 도입(Refactoring 1) |
| [`v1.2.0`](https://github.com/MyungjuKim0524/AcademyMessageManager/tree/v1.2.0) | 2026-09-03 | PostgreSQL 재설계 |
| [`v2.0.0`](https://github.com/MyungjuKim0524/AcademyMessageManager/tree/v2.0.0) | 2026-11-21 | FastAPI + React 웹서비스로 전환 |
| [`v2.1.0`](https://github.com/MyungjuKim0524/AcademyMessageManager/tree/v2.1.0) | 2026-11-30 | GitHub Actions CI(`.github/workflows/ci.yml`), 학습 분석 재사용 증빙(R12~R14), Playwright 핵심 E2E 5건(로컬 격리 환경 2회·PR #6 CI `e2e` job 5/5 통과). 범위 동결 및 개인정보 보호 원칙에 따라 LLM 리포트·AI 평가·범용 Job/Worker 및 P1 백업 훈련(`12-03`)은 제외 |

v1.x의 Java 코드는 이 브랜치에 포함하지 않고, 각 태그에 남아 있습니다. 버전별 변경 내용은 [Development History](docs/DEVELOPMENT_HISTORY.md) 2·3절에 있습니다.

## 프로젝트 구조

```text
backend/            FastAPI 앱(app/), Alembic Migration(alembic/), 테스트(tests/), 운영 스크립트(scripts/)
frontend/           React 앱(src/)
sql/                기준 스키마(schema_postgresql.sql, Migration 001이 읽음), 시드·검증 SQL
tests/fixtures/     메시지 미리보기 계약 fixture(Python 테스트가 사용)
docs/               개발 이력·가이드, API·ERD, 리뷰·배포·트러블슈팅, 단계별 작업 기록(archive/)
scripts/            로컬 실행·검증 PowerShell 스크립트
data/               가상 샘플 데이터(벤치마크용 업로드 엑셀 포함)
```

## 시작하기

준비물: Python 3.12+, Node.js 24.15 이상(24.x, 테스트 도구 jsdom 31의 요구 버전), Docker Desktop

처음 한 번은 의존성 설치와 DB 컨테이너 생성이 필요합니다([개발 가이드 3절](docs/DEVELOPMENT_GUIDE.md#3-로컬-db와-실행)). 그다음:

```powershell
.\scripts\migrate-dev-db.ps1    # 개발 DB에 Migration 적용
.\scripts\bootstrap-admin.ps1   # 최초 관리자 생성
.\scripts\start-fastapi.ps1     # API  http://127.0.0.1:8000
.\scripts\start-frontend.ps1    # 화면 http://127.0.0.1:5173
```

환경변수, 데이터 위치 정책 등 자세한 절차는 [개발 가이드](docs/DEVELOPMENT_GUIDE.md)에 있습니다.

## 테스트

```powershell
.\scripts\verify-all.ps1        # Ruff → pytest → lint → Vitest → build (DB 불필요)
```

| 범위 | 결과 | 실행일 |
|---|---|---|
| 백엔드 DB 없는 테스트 | 227개 통과 + 1 skip(로컬 전용 샘플 엑셀(`.dev-data`, Git 미포함)이 없어 `test_every_sample_workbook_row_has_a_planned_student` skip) | 2026-12-21 |
| PostgreSQL 통합 테스트(격리 테스트 DB) | 141개 실행 · 통과 | 2026-12-21 |
| 프론트엔드 Vitest | 16개 파일 · 123개 실행 · 통과 (PR #23에서 분석 화면 버튼 테스트 2개 추가) | 2026-12-21 |
| Playwright 브라우저 E2E (`frontend/e2e/`) | 5건 실행 · 통과 | 2026-12-21 |

- 수치는 CI에서 **실행해서 통과한 테스트 수**이며(모두 `main` `376cf59`의 CI, 2026-12-21, Backend·Frontend·E2E 3개 job 성공), 커버리지는 측정하지 않았습니다. 모든 PR은 같은 검사를 통과해야 병합됩니다.
- 통합 테스트는 격리된 테스트 DB에서만 실행됩니다([개발 가이드 4절](docs/DEVELOPMENT_GUIDE.md#4-테스트)).

### E2E 실행 절차 (격리 테스트 DB 전용)

E2E 테스트는 격리 테스트 DB 상태를 변경하므로 **실행할 때마다 `seed_e2e.py`를 다시 실행**해야 합니다.

1. 격리 테스트 DB 기동 (`compose.postgres-test.yml`의 `postgres-test`, `ACADEMY_TEST_DB_PASSWORD` 필요)
2. 테스트 DB 시드 (`ACADEMY_DB_MODE=test`, `ACADEMY_DB_TEST_MODE=1`, `ACADEMY_DATABASE_URL`, `ACADEMY_E2E_PASSWORD` 설정 후 `backend/scripts/seed_e2e.py` 실행 → `frontend/e2e-seed.json` 생성)
3. 백엔드(`uvicorn app.main:app`, `ACADEMY_ENABLE_DB_APIS=1`, `ACADEMY_COOKIE_SECURE=0`) 및 프론트엔드(`npm run dev`) 서버 기동
4. `frontend`에서 `npm run test:e2e` 실행 (`ACADEMY_E2E_PASSWORD`, `ACADEMY_E2E_SEED_FILE` 필요)

## 배포

2026-11-24에 배포를 완료했습니다: **https://academy-message-manager.vercel.app**
- 구성: Vercel(React) · Render(FastAPI) · Neon(PostgreSQL). Vercel이 `/api` 요청을 Render로 전달합니다(`frontend/vercel.json`).
- 운영 DB에는 시연용 가상 데이터만 있습니다. 실제 학원 데이터는 넣지 않기로 했고, 넣으려면 [실데이터 도입 전 체크리스트](docs/deployment/real-data-readiness-checklist.md)를 먼저 통과해야 합니다([ADR 0003](docs/decisions/0003-virtual-data-only.md)).
- Render 무료 인스턴스는 유휴 시간 뒤 잠듭니다. 로그인 화면이 먼저 `/api/health`로 서버를 깨우고(최대 90초 대기), 응답이 온 뒤에 로그인 요청을 보냅니다.
- 배포 실행 모드(`ACADEMY_DB_MODE=production`)는 시작할 때 설정을 검증하고, 안전하지 않으면 시작을 거부합니다.
- 배포 후 점검: Render 기동·환경변수, Neon 연결, 워커·인스턴스 1개, 세션 쿠키 속성, API 문서 비공개를 확인했습니다.
  로그인 시도 제한은 구성 A′(Vercel 송신 주소 단위)로 운영합니다. 무료 플랜 유휴 정지 시간은 측정하지 않았습니다. 자세한 결과는 [Development History 3절](docs/DEVELOPMENT_HISTORY.md#3-development-timeline) Phase 11에 있습니다.
- 절차: [보안 배포 설정 가이드](docs/deployment/phase11_5_security_deployment_guide.md), [Neon 가이드](docs/deployment/phase11_5_a_neon_guide.md), [릴리스 준비도·배포 인계](docs/reviews/phase11_4_release_readiness.md)

## 문서

| 확인 목적 | 문서 |
|---|---|
| 설치·실행·테스트 | [개발 가이드](docs/DEVELOPMENT_GUIDE.md) · [backend/README](backend/README.md) · [frontend/README](frontend/README.md) |
| 버전별 변경 이력 | [Development History](docs/DEVELOPMENT_HISTORY.md) |
| 기술적 의사결정 근거 | [Engineering Retrospective](docs/ENGINEERING_RETROSPECTIVE.md) · [ADR 0001 로컬 세션 인증](docs/decisions/0001-local-session-authentication.md) · [ADR 0002 모듈형 모놀리스(MSA 미도입)](docs/decisions/0002-modular-monolith.md) · [ADR 0003 가상 데이터만 운영](docs/decisions/0003-virtual-data-only.md) |
| 데이터베이스 구조·백업 | [ERD](docs/database/ERD.md)(현재, 자동 생성) · [Oracle → PostgreSQL 전환](docs/database/oracle-to-postgresql-migration.md) · [개발 DB 백업·복원 런북](docs/database/restore-runbook.md) · 이전 ERD(v1.2·v1.3, `docs/database/`) |
| API 계약 | [API 명세](docs/api/README.md) · [openapi.json](docs/api/openapi.json) |
| 분석 지표 산식 | [분석 지표 정의](docs/analytics/phase10-metric-definitions.md) |
| v2.1 계획·증빙 | [v2.1 문서 인덱스](docs/plans/v2.1-v3.0/00_README.md) · [Phase 12 기준선](docs/plans/v2.1-v3.0/evidence/phase12_baseline.md) · [Phase 13 분석 재사용 추적](docs/plans/v2.1-v3.0/evidence/phase13_analytics_traceability.md) · [시연 절차와 남은 항목](docs/plans/v2.1-v3.0/evidence/phase14_demo_and_open_items.md) |
| 업무 시간·서버 처리 시간·조작 단계 수 | [BENCHMARK](docs/BENCHMARK.md) · [관측성 실험](docs/experiments/observability-results.md) |
| 기술적 문제 해결·검증 | [기술 검증 인덱스](docs/troubleshooting/README.md) · [docs/reviews/](docs/reviews/) |
| 배포·운영 | [보안 배포 설정 가이드](docs/deployment/phase11_5_security_deployment_guide.md) · [Neon 가이드](docs/deployment/phase11_5_a_neon_guide.md) |
| 단계별 작업 기록 | [docs/archive/](docs/archive/README.md)(Phase 1~11, Java 시절 문서. Phase 12~14는 위 v2.1 증빙) |

## 알려진 제한

- 학부모 메시지는 모의 발송만 합니다. Java 버전의 실제 Gmail SMTP 발송은 옮기지 않았습니다.
- Java 버전의 보강 신청 관리 기능은 아직 웹에 없습니다.
- 로그인 시도 제한과 비밀번호 재설정 코드가 서버 메모리에 있어서, 워커 1개로 운영해야 하고 재시작하면 초기화됩니다.
- 커버리지 측정은 아직 구성하지 않았습니다.
- Playwright E2E는 핵심 흐름 5건만 다룹니다. 그 밖의 화면 이동은 실제 서버와 연결한 브라우저 테스트가 없습니다. 분석 화면의 이동 버튼은 가짜 API를 쓰는 Vitest로 확인합니다.

## 향후 계획

미구현이며 범위·일정은 정하지 않았습니다.
- 보호자 휴대전화 기반 SMS/LMS 발송 검토. 그 전에 외부 발송과 DB 트랜잭션 분리(INT-I1)가 필요함
- Java 버전에 있던 보강 신청 관리의 웹 이식 검토
- 조건부 v3.0은 착수하지 않고 보류했습니다(2026-12-21). 운영상 Gap이 재현되고 별도 승인이 있을 때만 단일 주제(감사 이력 보완·백업 복구 검증·관측성 등)를 검토합니다([계획](docs/plans/v2.1-v3.0/06_V30_CONDITIONAL.md)). 관측성 용량 실험은 Gap이 재현되지 않아 착수 근거가 아닙니다([판정](docs/experiments/observability-results.md#판정-계획서-9절))

## 라이선스

라이선스는 아직 지정하지 않았습니다.
