# 개발 가이드 (로컬 환경·테스트·개발 정책)

이 문서는 저장소를 직접 실행·수정하는 개발자를 위한 안내다. 프로젝트 소개는 [README](../README.md)를 본다.

## 1. 준비물

- Python 3.12 이상, Node.js 24.15 이상(24.x. 테스트 도구 jsdom 31의 요구 버전, 로컬 검증 24.22)과 npm
- Docker Desktop(PostgreSQL 17.6 컨테이너)
- Windows PowerShell 기준으로 스크립트를 작성했다(`scripts/*.ps1`).

설치·환경변수:
- 백엔드: [`backend/README.md`](../backend/README.md), `backend/.env.example`
- 프론트엔드: [`frontend/README.md`](../frontend/README.md), `frontend/.env.example`

## 2. 로컬 데이터 위치 정책

pip·npm·Ruff·pytest 캐시, coverage, 임시 파일은 프로젝트 안의 `.dev-data/`에 모은다(Git 제외).
테스트나 의존성 명령 전에 아래 스크립트를 현재 PowerShell 세션에만 dot-source한다. 사용자·시스템 전역 환경변수는 바꾸지 않는다.

```powershell
. .\scripts\use-d-drive-dev-env.ps1
```

- 이미 정상 동작하는 가상환경(`backend/.venv`)과 `node_modules`는 다시 설치하지 않는다.
- Docker 컨테이너·볼륨·디스크 이미지는 검증 작업 중에 옮기거나 지우거나 초기화하지 않는다. Docker 데이터 위치는 각자의 PC 설정을 따른다.
- Docker 데이터가 있는 드라이브의 **여유 공간을 유지한다.** `docker_data.vhdx`는 쓰는 만큼 커지는 파일이라, 호스트 드라이브의 공간이 부족하거나 드라이브가 응답하지 않아 PC가 강제 재부팅되면 안의 파일시스템이 손상되어 DB 볼륨이 통째로 사라질 수 있다([2026-12-19 장애 기록](troubleshooting/docker-data-disk-corruption-2026-12.md)). `.\scripts\check-dev-environment.ps1`이 여유 공간(기본 경고 100GB, 위험 30GB), 최신 개발 DB 덤프의 경과일(기본 7일), 그 덤프의 C: 사본 유무를 점검하고, `start-fastapi.ps1`이 시작할 때 자동으로 경고한다.
- 드라이브를 교체하거나 분리하거나 PC를 오래 절전에 두기 전에 **Docker Desktop을 먼저 종료한다.**
- Docker 데이터가 USB 저장장치에 있으면 **USB 선택적 절전을 끈다.** 2026-12-19 장애에서 PC 정지의 직접 원인은 USB 저장장치(예전 microSD 리더)가 전원 복귀 요청에 응답하지 않은 것이었다(장애 기록 4.3절). 관리자 권한이 필요 없고, 현재 전원 구성에만 적용된다.
  ```powershell
  powercfg /setacvalueindex SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 0
  powercfg /setdcvalueindex SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 0
  powercfg /setactive SCHEME_CURRENT
  powercfg /q SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226   # 색인이 0x00000000이면 적용됨
  ```
- 장애를 일으킨 예전 microSD 리더(`SMI USB DISK`)는 연결해 두지 않는다. 연결 여부는 `Get-CimInstance Win32_DiskDrive | Where-Object InterfaceType -eq 'USB'`로 본다.

## 3. 로컬 DB와 실행

PostgreSQL은 서로 분리된 두 컨테이너를 쓴다(`compose.postgres-test.yml`).

| 용도 | 컨테이너 | 주소 | DB·사용자 | 파괴적 테스트 |
|---|---|---|---|---|
| 개발 | `academy-learningops-postgres-dev` | `127.0.0.1:55431` | `academy_learningops_dev` / `academy_dev` | 금지 |
| 테스트 | `academy-learningops-postgres-test` | `127.0.0.1:55432` | `academy_learningops_test` / `academy_test` | 허용 |

처음 한 번은 의존성을 설치하고 두 컨테이너를 만든다(저장소 루트 기준).

```powershell
# 의존성
cd backend; python -m venv .venv; .\.venv\Scripts\python.exe -m pip install -e ".[dev]"; cd ..
cd frontend; npm ci; cd ..

# DB 컨테이너: compose 파일이 두 비밀번호를 모두 요구한다. 값은 현재 세션에만 둔다.
$env:ACADEMY_DEV_DB_PASSWORD = '<로컬 개발 DB 비밀번호>'
$env:ACADEMY_TEST_DB_PASSWORD = '<다른 로컬 테스트 DB 비밀번호>'
docker compose -f compose.postgres-test.yml up -d --wait
Remove-Item Env:ACADEMY_DEV_DB_PASSWORD, Env:ACADEMY_TEST_DB_PASSWORD
```

- 컨테이너를 만든 뒤에는 아래 스크립트가 비밀번호를 컨테이너 설정에서 읽으므로 다시 입력하지 않는다.
- 멈출 때는 `docker compose -f compose.postgres-test.yml stop`을 쓴다. `stop`은 볼륨을 지우지 않는다.

```powershell
.\scripts\backup-dev-db.ps1     # 개발 DB 덤프 → data/backups/(Git 제외). 무결성·내용을 검증하고 manifest를 남긴 뒤 C: 사본까지 만듦. auto 덤프는 최근 8개만 남김
.\scripts\restore-drill.ps1     # 최신 C: 사본을 일회용 컨테이너에 복원하고 manifest와 대조(개발·테스트 DB는 건드리지 않음)
.\scripts\migrate-dev-db.ps1    # 개발 DB에 Alembic Migration 적용(먼저 검증된 백업을 자동으로 만들고, 실패하면 적용하지 않음)
.\scripts\bootstrap-admin.ps1   # 최초 관리자 생성(ACADEMY_BOOTSTRAP_EMAIL·PASSWORD를 현재 세션에만 설정)
.\scripts\start-fastapi.ps1     # FastAPI 127.0.0.1:8000
.\scripts\start-frontend.ps1    # React(Vite) 127.0.0.1:5173, /api는 FastAPI로 proxy
```

- 각 스크립트는 개발 DB 컨테이너의 라벨·포트를 확인한 뒤에만 실행되고, DB 비밀번호를 출력하지 않는다.
- `start-fastapi.ps1`은 시작 전에 사전 점검(`backend/scripts/auth_preflight.py`)을 한다. 점검 항목은 DB 정체, **Alembic revision이 코드의 head와 같은지**, 활성 관리자 존재다.
  - 새 Migration을 받은 뒤 `migrate-dev-db.ps1`을 실행하지 않으면 "Alembic head … is not applied" 오류로 멈춘다.
  - 개발 DB에는 Migration을 자동으로 적용하지 않는다. 적용 전 백업은 `migrate-dev-db.ps1`이 자동으로 만든다(`docs/DEVELOPMENT_HISTORY.md` 3절 "개발 DB Migration 011 적용" 사례).
- 개발 DB 덤프는 **주 1회 이상** 직접 만든다(`.\scripts\backup-dev-db.ps1`). 개발 DB가 Docker 볼륨 한 곳에만 있어, 2026-12-19에 최신 덤프(11-21)보다 새로운 변경분을 모두 잃었다.
- 백업은 D:(`data/backups/`)와 C:(`%LOCALAPPDATA%\AcademyLearningOps\backups`)에 자동으로 남고, 구글 드라이브에는 사람이 올린다. 복원 리허설은 Migration 추가, PostgreSQL·Docker 이미지 변경, 백업·복원 스크립트 수정 때와 포트폴리오 제출 직전에 다시 돌린다([복원 런북](database/restore-runbook.md)).

## 4. 테스트

```powershell
. .\scripts\use-d-drive-dev-env.ps1

# 한 번에(DB 불필요): Ruff → pytest(DB 없는 테스트) → lint → Vitest → build
.\scripts\verify-all.ps1

# 개별 실행
cd backend
.\.venv\Scripts\pytest.exe -m "not postgres"
.\.venv\Scripts\ruff.exe check .
cd ..\frontend
npm run lint
npm test
npm run build
```

**PostgreSQL 통합 테스트**는 격리 테스트 DB에서만 실행한다.
- 일부 테스트가 테이블을 `TRUNCATE`하므로, 테스트 DB 외에는 절대 실행하지 않는다.
- 실행 스크립트가 컨테이너 라벨(`academy.environment=isolated-test`)·포트·DB 이름·사용자를 확인하고, 하나라도 다르면 실행을 거부한다.

```powershell
$env:ACADEMY_TEST_DB_PASSWORD = '<로컬 테스트 DB 비밀번호>'   # 현재 세션에만
.\scripts\run-postgres-integration.ps1
Remove-Item Env:ACADEMY_TEST_DB_PASSWORD
```

**브라우저 E2E(Playwright, 5건)** 도 격리 테스트 DB에서만 실행한다. 시드(`backend/scripts/seed_e2e.py`)가 모든 테이블을 `TRUNCATE`하고 합성 데이터를 넣는다. DB 안전 가드 허용 목록(`ACADEMY_DB_MODE=test`, `ACADEMY_DB_TEST_MODE=1`, DB·사용자·호스트·포트)이 맞지 않으면 실행을 거부한다. 테스트가 DB 상태를 바꾸므로 **실행할 때마다 시드부터 다시** 돌린다.

```powershell
# 1) 격리 테스트 DB 기동 (compose는 dev·test 비밀번호 변수를 모두 요구한다)
$env:ACADEMY_DEV_DB_PASSWORD = 'unused'                 # dev 컨테이너는 띄우지 않음
$env:ACADEMY_TEST_DB_PASSWORD = '<로컬 테스트 DB 비밀번호>'
docker compose -f compose.postgres-test.yml up -d --wait postgres-test

# 2) 공통 환경
$env:ACADEMY_DB_MODE = 'test'; $env:ACADEMY_DB_TEST_MODE = '1'
$env:ACADEMY_DATABASE_URL = "postgresql+psycopg://academy_test:$($env:ACADEMY_TEST_DB_PASSWORD)@127.0.0.1:55432/academy_learningops_test"
$env:ACADEMY_E2E_PASSWORD = '<12자 이상 합성 비밀번호>'   # 시드 계정 공통 비밀번호
$env:ACADEMY_E2E_SEED_FILE = "$PWD\frontend\e2e-seed.json"

# 3) 시드 → 서버 2개(각각 별도 창, 같은 환경 변수) → E2E
cd backend; .\.venv\Scripts\python.exe scripts\seed_e2e.py | Out-File -Encoding ascii ..\frontend\e2e-seed.json; cd ..   # ASCII JSON(BOM 없음)
#   창 A: $env:ACADEMY_ENABLE_DB_APIS='1'; $env:ACADEMY_COOKIE_SECURE='0'; cd backend; .\.venv\Scripts\python.exe -m uvicorn app.main:app --host 127.0.0.1 --port 8000
#   창 B: cd frontend; npm run dev
cd frontend; npm run test:e2e

# 4) 정리: 비밀번호 변수 삭제, 컨테이너는 stop만(볼륨 유지)
Remove-Item Env:ACADEMY_TEST_DB_PASSWORD, Env:ACADEMY_E2E_PASSWORD, Env:ACADEMY_DATABASE_URL
docker stop academy-learningops-postgres-test
```

- 브라우저는 `npx playwright install chromium`으로 한 번 설치한다.
- 시드 결과(`frontend/e2e-seed.json`, `frontend/e2e-upload.xlsx`)와 `test-results/`는 Git에서 제외된다.
- 시드와 서버는 "오늘"을 한국 날짜(`app.clock.business_today()`)로 정하므로, E2E 브라우저도 `playwright.config.ts`의 `timezoneId: 'Asia/Seoul'`로 실행한다. UTC 러너에서 한국 시간 00~09시에 분석 화면 기간이 하루 모자라는 문제를 막기 위해서다.
- 첫 실행에서 겪은 문제와 해결은 [v2.1 E2E 첫 실행 기록](troubleshooting/v2.1-e2e-first-run.md)에 있다.

**관측성 측정(로컬 전용, 선택)**
- `ACADEMY_METRICS_ENABLED=1`일 때만 API가 `GET /metrics`(Prometheus 텍스트 형식)를 연다. 이 경로는 OpenAPI에 나타나지 않는다.
- 기본값은 꺼짐이다. 운영 설정(`ACADEMY_DB_MODE=production`)에서 켜면 시작을 거부하고, Render에는 설정하지 않는다.
- 인증이 없으므로 로컬 실험에만 쓴다. 지표는 프로세스 단위라 워커 1개 기준이다.
- 측정은 격리 테스트 DB에서만 한다. 시드가 모든 테이블을 `TRUNCATE`한다.

```powershell
. .\scripts\use-d-drive-dev-env.ps1
$env:ACADEMY_E2E_PASSWORD = '<12자 이상 합성 비밀번호>'        # 현재 세션에만
.\observability\with-test-db.ps1 -Task seed-e2e                 # 테스트 DB 비밀번호: ACADEMY_TEST_DB_PASSWORD가 없으면 컨테이너 값을 쓴다
.\observability\with-test-db.ps1 -Task api                      # 창 A: uvicorn 워커 1, ACADEMY_METRICS_ENABLED=1
docker compose -f compose.observability.yml up -d --build       # 창 B: Prometheus 127.0.0.1:9090, Grafana 127.0.0.1:3000
# 정리: 창 A 종료, 컨테이너는 stop만(down -v 금지)
```

- k6 시나리오(S1~S3), 측정 전 점검(전원·SD 리더·Docker 드라이브), 결과 내보내기는 [observability/README.md](../observability/README.md)를 따른다.
- 이 PC의 Docker Desktop은 D: 경로 바인드 마운트를 빈 폴더로 보여 준다. 그래서 설정은 이미지에 넣고, 데이터는 named volume에 둔다.
- 2026-12-21 측정 결과와 판정은 [observability-results.md](experiments/observability-results.md)에 있다.

**CI(GitHub Actions, `.github/workflows/ci.yml`)** 는 `main` push와 모든 PR에서 job 3개를 실행한다. 운영 DB·운영 비밀값은 쓰지 않는다.

| Job | 내용 |
|---|---|
| Backend | Ruff → OpenAPI·ERD 최신 여부(`--check`) → DB 없는 pytest → 빈 DB에 Alembic 마이그레이션 → PostgreSQL 통합 테스트(일회용 PostgreSQL 17.6 서비스) |
| Frontend | oxlint → Vitest → 프로덕션 빌드 |
| E2E | 일회용 PostgreSQL 17.6 → 시드 → FastAPI·Vite 기동(30초 내 미준비 시 실패) → Playwright 5건 |

- 전체 Vitest는 수 분(약 5~10분, 2026-12-17 로컬 실측 약 5~8분, CI는 약 1분) 걸린다. 수정 중에는 영향받는 폴더만 실행하고, 마지막에 전체를 한 번 실행한다.
- 커버리지는 측정하지 않는다(도구 미설치). 테스트 수치의 의미는 `docs/DEVELOPMENT_HISTORY.md` 9.8절을 본다.
- GitHub 저장소 설정 "병합 후 브랜치 자동 삭제"(`delete_branch_on_merge`)를 켰다(2026-12-18). PR을 병합하면 원격 브랜치는 지워지지만 로컬 브랜치는 남으므로, 병합 뒤에 `git fetch --prune`과 `git branch -d <브랜치>`로 정리한다.

## 5. 스키마 변경

- 스키마는 Alembic Migration(`backend/alembic/versions/`)으로만 바꾼다.
- Migration을 추가한 뒤에는 ERD를 다시 만든다.

  ```powershell
  cd backend
  .\.venv\Scripts\python.exe scripts\generate_erd.py           # docs/database/ERD.md 갱신
  .\.venv\Scripts\python.exe scripts\generate_erd.py --check   # 최신이 아니면 exit 1
  ```
- API(라우트·요청·응답 모델)를 바꾼 뒤에는 API 명세를 다시 만든다.

  ```powershell
  cd backend
  .\.venv\Scripts\python.exe scripts\generate_openapi.py           # docs/api/openapi.json·README.md 갱신
  .\.venv\Scripts\python.exe scripts\generate_openapi.py --check   # 최신이 아니면 exit 1
  ```
- CI `Backend` job도 두 `--check`를 실행한다. 의존성 갱신(예: FastAPI 버전 변경)만으로 생성 결과가 바뀔 수 있으므로, 로컬 `.venv`를 `pyproject.toml` 고정 버전과 맞춘 상태에서 다시 생성한다.
- 첫 Migration `001`은 저장소 루트의 `sql/schema_postgresql.sql`을 읽는다. `007`은 `btree_gist` 확장을 만든다. 운영 DB 적용 시 주의점은 [배포 가이드](deployment/phase11_5_security_deployment_guide.md) 4절에 있다.

## 6. 개발 비용·외부 연동 정책

- 개인 학습·포트폴리오 목적이라 로컬 환경과 무료 오픈소스를 기본으로 쓴다. 배포는 무료 플랜(Neon·Render·Vercel)을 전제로 한다.
- 실제 이메일·SMS는 보내지 않는다. 발송은 `MockSender`만 쓴다(`backend/app/modules/notifications/sender.py`).
- 실제 발송(SMS/LMS)으로 바꾸기 전에는 외부 발송 I/O와 DB 트랜잭션을 분리해야 한다(INT-I1). 자세한 내용은 [Development History 8절](DEVELOPMENT_HISTORY.md#8-future-roadmap)에 있다.
- AI 코딩 도구 사용량과 계정 과금은 저장소로 통제할 수 없으므로 개발자가 직접 확인한다.

## 7. 데이터·비밀정보 원칙

- 샘플 데이터(`data/sample_students.*`, `tests/fixtures/`, `sql/seed_postgresql.sql`)는 모두 가상 데이터다. `example.invalid` 같은 예약 도메인을 쓴다.
- 실제 학생·보호자 정보와 DB 덤프는 저장소에 넣지 않는다. `.gitignore`가 덤프·`.env`·로컬 DB·`.dev-data/`를 제외한다.
- 비밀번호·토큰은 현재 셸의 환경변수로만 넘기고, 파일·로그·명령 기록에 남기지 않는다.
- 실제 운영 시에는 메시지 본문과 보호자 연락처에 대한 보존 기간, 접근 권한, 삭제 절차를 따로 정해야 한다.
