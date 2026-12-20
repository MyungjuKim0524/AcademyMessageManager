# 관측성 용량 실험 계획 — Prometheus + Grafana (로컬)

상태: **승인 · 실행 완료(2026-12-21, 판정 Gap 없음)** · 작성 2026-12-18 · 예상 3 작업일
관련: [ADR A16](../plans/v2.1-v3.0/03_ARCHITECTURE_ADR.md) · [조건부 v3.0](../plans/v2.1-v3.0/06_V30_CONDITIONAL.md) · [A16 메모 초안](observability-a16-memo-draft.md) · [측정 기록과 판정](observability-results.md)

## 1. 이 실험의 위치

- **v3.0 릴리스가 아니다.** v3.0 착수 게이트(재현된 운영 Gap + 별도 승인)를 충족하지 않았으므로, 이 실험은 기능을 추가하지 않고 측정만 한다.
- A16은 "기존 구조화 로그로 충분하다"고 판단했지만, 그 판단을 측정으로 확인한 기록은 없다. 이 실험은 그 판단을 검증한다.
- 결과는 둘 중 하나다. 어느 쪽이든 [A16 메모](observability-a16-memo-draft.md)에 기록한다.
  - **Gap 없음:** A16을 유지하고, 측정 근거를 추가한다.
  - **Gap 있음:** 재현된 증거를 남기고, v3.0 후보로 착수할지 별도로 판단을 요청한다. 이 실험 안에서 고치지는 않는다.
- 운영(Render·Neon)에는 아무것도 배포하지 않는다.

## 2. 질문

> 수업 시간대에 여러 직원이 동시에 출결을 저장하고 엑셀을 업로드할 때, 현재 구성(uvicorn 워커 1, DB 풀 5+5, `pool_timeout=10`)이 응답 지연 없이 버티는가? 버티지 못한다면 병목은 어디이고, 지금 로그만으로 그 병목을 알아낼 수 있는가?

실제 학원의 직원 수나 동시 사용 패턴은 측정한 적이 없다. 따라서 동시 사용자 수는 단계적으로 올리며 측정하고, 실제 규모라고 주장하지 않는다.

## 3. 가설

코드에서 확인한 사실을 바탕으로 세웠다(2026-12-18 기준).

| # | 가설 | 근거 코드 | 로그만으로 보이는가 |
|---|---|---|---|
| H1 | 동시 5명 이하의 조회·출결 저장에서는 p95가 300ms 미만이다 | — | `duration_ms`를 사람이 모아서 계산해야 함 |
| H2 | DB를 쓰는 동시 요청이 10을 넘으면 풀에서 대기가 생기고, 10초 뒤 `503 DATABASE_UNAVAILABLE`로 바뀐다 | `app/db/session.py` 풀 5+5, `pool_timeout=10`; sync 핸들러는 anyio threadpool(기본 40)에서 실행 | 503은 보이지만, 원인이 **DB 장애인지 풀 포화인지** 구분되지 않음 (`classify_database_error`가 둘 다 같은 코드로 분류) |
| H3 | 업로드 확정(`/confirm`)이 동시에 실행되면, 같은 시간대의 다른 라우트 p95가 오른다 | 파싱·저장은 `run_in_threadpool`로 분리(SEC-06)됐지만 GIL·커넥션 점유는 공유 | 라우트 사이의 상관관계를 로그로 보기 어려움 |
| H4 | 부하 중 DB를 멈추면 5초 안에 503으로 바뀌고, 재시작하면 별도 조치 없이 회복된다 | `connect_timeout=5`, `pool_pre_ping=True` | 503은 보이지만, 회복 시점은 직접 찾아야 함 |

H2의 "원인 구분 불가"가 이 실험의 핵심 관찰 대상이다. 지표로는 풀 사용량 게이지로 바로 구분된다.

## 4. 환경

```
k6 (Docker) ──HTTP──▶ uvicorn on Windows (FastAPI, 워커 1, :8000)
                         │  /metrics (ACADEMY_METRICS_ENABLED=1일 때만)
                         ▼
                 격리 테스트 DB academy-learningops-postgres-test (127.0.0.1:55432)

Prometheus (Docker, 5초 간격 수집) ──▶ Grafana (Docker, 프로비저닝 대시보드)
```

- **DB:** 기존 격리 테스트 DB(55432)를 쓴다. 안전 가드(`app/db/safety.py`)가 55431과 55432만 허용하므로 새 DB를 만들지 않는다. 실험하는 동안에는 다른 에이전트가 테스트 DB를 쓰지 않도록 한다(AGENTS.md 2절).
- **API:** Windows에서 uvicorn 워커 1개로 띄운다. Render와 프로세스 구성은 같지만, CPU·네트워크·DB(Neon) 지연은 다르다.
- **Docker → 호스트:** Prometheus와 k6는 `host.docker.internal:8000`으로 API에 접근한다.
  - ✅ 확인함(2026-12-18): `127.0.0.1`에만 바인딩한 서버에 컨테이너가 접근된다. `0.0.0.0` 바인딩도, Windows 바이너리 대체도 필요 없다.
- **새 파일:** `compose.observability.yml`, `observability/prometheus.yml`, `observability/grafana/provisioning/**`, `observability/k6/*.js`. 실행 보조로 `observability/Dockerfile.*`, `with-test-db.ps1`, `run-s3.ps1`, `README.md`를 더했다.
- **D 드라이브:** 이 PC의 Docker Desktop은 D:를 가상머신에 공유하지 않아 D: 경로 바인드 마운트가 빈 폴더로 보인다(2026-12-18 확인). 그래서 설정은 이미지에 복사하고 데이터는 새 named volume에 둔다. Docker 디스크가 D:(`D:\DockerData`)에 있어 C:는 쓰지 않는다. 기존 컨테이너·볼륨은 건드리지 않고, 끝나면 `stop`만 쓴다. 자세한 내용은 [observability/README.md](../../observability/README.md).

## 5. 백엔드 변경 (최소)

### 5.1 의존성

`prometheus-client` 하나만 추가한다(**승인 필요**). `pyproject.toml`과 `backend/requirements/ci-constraints.txt`를 함께 갱신한다.

### 5.2 지표

구현: `backend/app/metrics.py`. 이름은 Counter 규칙에 따라 노출 시 `_total`이 붙는다.

| 지표 | 타입 | 라벨 | 기록 위치 |
|---|---|---|---|
| `academy_http_requests_total` | Counter | `method`, `route`, `status` | `CompatibilityMiddleware`의 `request_complete` 로그 지점 |
| `academy_http_request_duration_seconds` | Histogram | `method`, `route` | 같은 지점 |
| `academy_http_errors_total` | Counter | `error_code` | 같은 지점. **미들웨어가 직접 분류한 오류만** 센다(아래 참고) |
| `academy_db_pool_checked_out` | Gauge | 없음 | 수집(scrape) 시점에 `engine.pool.checkedout()`. 엔진이 아직 없으면 0 |
| `academy_db_pool_capacity` | Gauge | 없음 | `POOL_SIZE + POOL_MAX_OVERFLOW`(=10). 대시보드가 10을 하드코딩하지 않게 한다 |
| `academy_db_pool_timeouts_total` | Counter | 없음 | 미들웨어의 예외 처리 지점에서 `SQLAlchemyTimeoutError`일 때 |

계획 초안에서 바뀐 점(2026-12-18 구현 중):
- `academy_db_pool_overflow`는 뺐다. SQLAlchemy의 `overflow()`는 풀이 차기 전에는 음수라 해석이 헷갈린다. `checked_out`과 `capacity`로 포화도를 충분히 볼 수 있다.
- 풀 타임아웃은 `classify_database_error`가 아니라 미들웨어 예외 처리 지점에서 센다. 분류 함수에 부작용을 넣지 않고, 같은 예외가 핸들러 경로로 한 번 더 들어와도 중복 집계되지 않게 하려는 것이다. 응답 코드와 메시지는 그대로다.
- `academy_http_errors_total`은 미들웨어가 직접 분류한 코드(`DATABASE_UNAVAILABLE`, `TRANSACTION_CONFLICT`, `INTERNAL_ERROR`, `CORS_FORBIDDEN` 등)만 센다. 라우트 핸들러가 던진 `CompatibilityError`(예: `LOGIN_RATE_LIMITED`)는 기존 `request_complete` 로그에서도 `error_code=-`이므로 여기서도 빠진다. 이런 오류는 `academy_http_requests_total`의 `status`로 본다.
- Histogram 버킷: `0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10, 15`. `pool_timeout=10`과 `connect_timeout=5`가 경계에 걸리도록 정했다.
- 로그인 실패, 업로드 전용 지표는 이번 실험에서 뺀다. 업로드는 `route` 라벨로 충분하다.

### 5.3 라벨 규칙 (개인정보·카디널리티)

- `route`는 경로 템플릿이다. FastAPI가 매칭 후 `scope["route"]`에 넣는 값의 `.path`(예: `/api/lessons/{lesson_id}/attendance`)를 쓴다. 매칭되지 않으면 `unmatched`. 미들웨어가 라우팅 전에 거절한 요청(CORS 403, 405, 413, 415)도 `unmatched`로 묶인다.
- `method`는 표준 동사 7개만 쓰고 나머지는 `OTHER`로 묶는다.
- 실제 경로, 쿼리 문자열, 사용자·학생·반 이름과 ID는 라벨에 넣지 않는다.
- `/metrics`, `/api/health`는 집계하지 않는다.

### 5.4 `/metrics` 노출

- `ACADEMY_METRICS_ENABLED=1`일 때만 `GET /metrics`를 추가한다. 기본값은 OFF이고 Render에는 설정하지 않는다. 운영(`ACADEMY_DB_MODE=production`)에서 켜져 있으면 `production_problems`가 시작을 거부한다.
- Starlette 일반 라우트(`include_in_schema=False`)라 OpenAPI에 나타나지 않는다. `generate_openapi.py --check`가 그대로 통과한다. (`mount`로 붙이면 `/metrics` → `/metrics/` 307 리다이렉트가 생겨 일반 라우트로 바꿨다.)
- 이 응답은 Prometheus 텍스트 형식이라, 미들웨어가 모든 응답의 `Content-Type`을 JSON으로 덮어쓰는 처리를 건너뛴다(`/metrics` GET만 우회). 인증이 없으므로 로컬 실험 전용이다.
- 워커 1개 기준이다. 워커를 늘리면 `PROMETHEUS_MULTIPROC_DIR` 모드가 필요하다는 점을 결과 문서에 적는다.

### 5.5 테스트 (DB 없는 pytest)

`backend/tests/test_metrics.py`(13건). 실제 `CompatibilityMiddleware`를 작은 앱에 붙여, `app.main`을 다시 불러오지 않고 스위치를 켠다.

1. OFF일 때 실제 앱의 `/metrics`가 404이고, 꺼진 미들웨어는 아무것도 기록하지 않는다.
2. ON일 때 `/api/lessons/123456/attendance` 요청 뒤 라벨에 `{lesson_id}`가 있고 `123456`은 없다.
3. 가상 학생 이름과 쿼리 문자열이 `/metrics` 본문에 없다.
4. 존재하지 않는 경로 100개가 `route="unmatched"` 한 시리즈로 합쳐진다. 표준이 아닌 HTTP 메서드는 `OTHER`로 묶인다.
5. `/api/health`와 `/metrics`는 집계되지 않는다. 스크랩 응답은 JSON이 아니라 Prometheus 텍스트다.
6. 풀 타임아웃은 기존과 같은 `503 DATABASE_UNAVAILABLE`로 답하면서 `academy_db_pool_timeouts_total`을 1 올린다.
7. 풀 게이지는 수집 시점의 값을 따르고, 엔진이 없으면 0이다.
8. 운영 설정에서 켜면 `production_problems`가 거부한다. 환경변수는 `1`일 때만 켜진다.

## 6. Grafana 대시보드 (1장, JSON 프로비저닝)

| 패널 | PromQL 요지 |
|---|---|
| RPS | `sum(rate(academy_http_requests_total[1m]))` |
| 5xx 비율 | 5xx `rate` ÷ 전체 `rate` |
| p50 / p95 / p99 | `histogram_quantile(0.95, sum by (le) (rate(..._bucket[1m])))` |
| 라우트별 p95 Top 5 | `topk(5, histogram_quantile(0.95, sum by (le, route) (...)))` |
| DB 풀 사용량 | `academy_db_pool_checked_out`, 기준선 10 |
| 오류 코드별 추이 | `sum by (error_code) (rate(academy_http_errors_total[1m]))` + 풀 타임아웃 |

알림 규칙은 만들지 않는다. S3에서 패널 변화로 대신 확인한다.

## 7. 시나리오 (k6)

공통:
- 시드는 `seed_e2e.py`와 `seed_benchmark.py`(가상학생 60명·5개 반)를 쓴다.
- 각 VU는 `setup`에서 한 번 로그인하고 세션·CSRF 쿠키를 재사용한다. 로그인 제한(IP 20회)에 걸리지 않도록 반복 로그인은 하지 않는다.
- 쓰기 요청에는 CSRF 헤더를 붙인다.
- 업로드 파일은 `data/가상학생-60명-5개반-토6.xlsx`만 쓴다.

| # | 이름 | 부하 | 확인할 가설 |
|---|---|---|---|
| S1 | 기준선 | VU 1→5→10→20→40, 단계마다 2분. 조회 70% · 출결 저장 30% | H1, H2 |
| S2 | 업로드 혼합 | S1의 VU 10 구간 + 업로드 미리보기·확정 VU 2~4 | H3 |
| S3 | DB 중단 | VU 5 유지, 2분 시점에 `docker stop academy-learningops-postgres-test`, 1분 뒤 `docker start` | H4 |

시나리오마다 **두 번 기록한다.**
1. 로그만 보고 원인과 시점을 판단한 결과(`request_complete`, `unhandled_request_error` 로그)
2. 대시보드를 보고 판단한 결과

두 결과의 차이가 A16 메모의 근거다.

## 8. 기록 양식

시나리오와 VU 단계마다 한 행씩 적는다.

| 시나리오 | VU | RPS | p50 | p95 | p99 | 5xx % | 풀 최대 | 풀 타임아웃 | 로그로 원인 판단 | 지표로 원인 판단 |
|---|---|---|---|---|---|---|---|---|---|---|

- 각 시나리오는 최소 2회 실행하고, 두 번 모두 적는다. 평균을 내서 한 줄로 합치지 않는다.
- 측정 환경(CPU, 메모리, Docker Desktop 버전, 커밋 해시)을 함께 적는다.
- 대시보드 캡처는 `docs/images/`에 둔다. 캡처에 이름 등 개인정보가 없는지 확인한다(모두 가상 데이터).

## 9. 판정 기준 (실행 전에 고정)

| 결과 | 판정 | A16 메모 |
|---|---|---|
| H1 성립, H2 포화 지점에서 로그로도 원인 구분 가능 | Gap 없음 | 유지 + 측정 근거 추가 |
| H2 포화 시 로그로는 "DB 장애"와 "풀 포화"를 구분할 수 없음 | 관측성 Gap | 유지하되, 풀 타임아웃 로그 필드 추가를 소규모 수정 후보로 기록 |
| VU 10 이하에서 p95 > 1초 또는 5xx 발생 | 용량 Gap | v3.0 후보(4번 비동기화 등) 착수 검토 요청 |

기준을 결과를 본 뒤에 바꾸지 않는다. 바꿔야 한다면 바꾼 이유와 원래 기준을 함께 적는다.

## 10. 일정

| 일차 | 작업 | 담당 |
|---|---|---|
| 0 | 이 문서 승인, `prometheus-client` 추가 승인 | 사용자 |
| 1 | 5절 계측 + 테스트, `verify-all.ps1` | Antigravity 구현 → Claude/Codex 검증 |
| 2 | compose·Prometheus·Grafana 프로비저닝, k6 스크립트, `host.docker.internal` 확인 | Antigravity |
| 3 | S1~S3 실행·기록, 결과 문서, A16 메모 확정, PR | 지정 에이전트 실행 → Claude(git) |

3일을 넘기면 S2를 빼고 S1·S3만 진행한다.

## 11. 완료 기준

- `verify-all.ps1` 통과. CI `Backend`·`Frontend`·`E2E` 통과. OpenAPI·ERD 변경 없음.
- `ACADEMY_METRICS_ENABLED`가 꺼져 있을 때 기존 동작이 같음(5.5절 테스트 1). 기존 pytest 전부 통과.
- 8절 표가 S1·S3 이상 채워지고, 9절 판정이 기록됨.
- 결과 문서에 "로컬 합성 부하 측정이며 운영 성능이 아니다"를 명시함.

## 12. 하지 않는 것

- 운영(Render·Neon)에 `/metrics` 노출이나 수집기 배포
- Grafana Cloud 등 외부 SaaS로 지표 전송
- 알림 채널(메신저·메일) 연동
- postgres_exporter, 분산 추적(OpenTelemetry)
- 실험 중에 발견한 병목 수정. 수정은 별도 승인 대상이다.
- 개발 DB(55431)를 사용하거나, 기존 컨테이너·볼륨을 삭제하거나 초기화하는 일

## 13. 승인 필요 항목

1. 이 실험 계획(범위·일정)
2. `prometheus-client` 의존성 추가
3. 새 파일 위치(`compose.observability.yml`, `observability/`)
4. 실험 기간 동안 격리 테스트 DB(55432) 전용 사용
