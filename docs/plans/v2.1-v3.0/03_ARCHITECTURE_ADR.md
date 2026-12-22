# 03. 아키텍처 및 기술 의사결정서 (ADR)

> **2026-11-28 결정:** A10~A15의 LLM·프롬프트·평가·Retrieval 선택은 현재 실행 범위에서 철회한다. 기술 조사 기록으로만 보존하며 구현 근거로 사용하지 않는다. A06 작업 큐도 실제 장시간 작업의 필요성이 측정되기 전에는 P2다.

모든 결정은 제안 상태로 작성했다. 기존 구현 및 무료 정책 확인 후 확정한다. **v2.1.0(2026-11-30) 기준 확정·보류 결과는 5절에 있다.** 아래 대안은 같은 문제를 해결하는 기술 또는 접근 방식이며, 최신 버전·무료 한도는 구현 직전에 공식 문서에서 확인한다.

## 1. 목표 구조

```mermaid
flowchart TD
  UI[React / TypeScript] --> API[FastAPI / 기존 인증 및 RBAC]
  API --> OLD[기존 학사 / 엑셀 / 메시지 모듈]
  API --> AN[기존 Analytics 확장]
  API --> INS[결정적 교사용 인사이트]
  API --> TEST[권한 및 핵심 업무 E2E]
  AN --> DB[(PostgreSQL)]
  OLD --> DB
  INS --> DB
  TEST --> API
```

기존 Router→Service→Repository 구조, DB 제약, 세션 인증, 기존 배포는 보존한다. 교사용 인사이트는 기존 Analytics 책임을 재사용하고 독립 fixture로 의미를 고정한다. 브라우저 E2E는 합성 데이터와 격리 PostgreSQL에서 권한 및 대표 업무 경계를 검증한다.

## 2. 기술 비교 및 선정

| ADR | 문제 | 선택 | 대안 및 비교 | 선택 이유 / 전환 조건 |
|---|---|---|---|---|
| A01 | 웹 백엔드 | 기존 FastAPI | Spring Boot: Java 채용 연계 유리하나 재작성; Django: 내장 기능 강하나 구조 변경; Flask: 가벼우나 계약/검증 추가 필요 | 기존 API·테스트·Python AI 자산 보존. Spring은 별도 학습 |
| A02 | 웹 UI | 기존 React/TS/Ant Design | Vue/Svelte: 단순 UI 가능하나 이관; Next.js: SSR 등 장점 있으나 현재 SPA에 불필요 | 기존 컴포넌트/상태 관리 재사용 |
| A03 | 정형 교육 DB | PostgreSQL | MySQL: RDBMS 대안이나 이관 비용; MongoDB: 문서 중심으로 관계/제약 모델 재설계 | 기존 FK·CHECK·EXCLUDE·SQL·잠금 활용 |
| A04 | DB 접근·마이그레이션 | SQLAlchemy/Alembic | raw psycopg: 세밀한 SQL 제어 가능하나 반복 코드; Django ORM: 프레임워크 교체; Flyway: SQL 기반 이력에 적합하나 기존 이력 이관 | 현재 repository와 migration 재사용. 분석 쿼리는 필요 시 parameterized SQL |
| A05 | 통계 처리 | SQL + Python 결정적 계산 | Pandas: 오프라인 분석에 유용하나 요청 시 데이터 전송/메모리 증가; Spark: 분산 처리 과도; LLM: 계산 정확성 부족 | DB에서 필터·집계, 기존 지표 정의 보존. CTE/Window Function은 실제 필요 시 사용 |
| A06 | 작업 큐 | P2 보류 | FastAPI BackgroundTasks, PostgreSQL Worker, Celery+Redis 모두 실제 장시간 작업이 있을 때 비교 | 현재 LLM 제외 후 즉시 필요성이 없다. 요청 시간·손실 문제가 측정되고 단일 작업 유형으로 범위가 정해질 때만 재결정 |
| A07 | CI | GitHub Actions | Jenkins: 서버 운영 필요; GitLab CI: 저장소 이전 또는 연동 필요; 로컬 스크립트만: 중앙 실행 기록 부족 | GitHub 저장소와 PR 연계, 기존 명령 재사용. 무료 할당량 확인, 자동배포 미도입 |
| A08 | API/DB 테스트 | pytest + 실제 격리 PostgreSQL | unittest: 표준 내장이나 fixture 재작성; SQLite: 빠르나 PG 잠금·제약 재현 불가; 전부 Mock: 실제 동시성 검증 불가 | 기존 테스트 재사용, 실패 재현과 회귀 증빙 |
| A09 | UI 테스트 | Vitest 유지, Playwright E2E 제한 도입 | Cypress: 브라우저 E2E 대안; Selenium: WebDriver 기반, 추가 관리; 수동만: 재현성 낮음 | Playwright로 로그인·권한·핵심 흐름을 격리 환경에서 자동화, 기존 Vitest 보완 |
| A10 | LLM 연동 | 얇은 Provider Interface + 공식 SDK/HTTP client | LangChain: 통합 기능 많으나 단순 호출에는 추상화 비용; 직접 SDK 전역 사용: 벤더 결합; LangGraph: 상태 그래프 유용하나 현재 고정 순서에는 과도 | 모델 교체·Mock·timeout 주입 용이. 모델이 실제로 허용된 무료 조건인지 Gate에서 확인 |
| A11 | 모델 실행 | 로컬 또는 검증된 무료 API 중 1개 | Ollama/llama.cpp: 로컬 데이터 제어, 장치 자원 필요; 무료 원격 API: 장치 부담 적으나 quota/개인정보/정책 제한; 유료 API: 예산 위반 | Phase 12에서 feasibility smoke test. 모델 품질·한국어·구조화 출력·메모리·지연·라이선스 확인 후 한 개 선택. 구독과 API 비용 별개 |
| A12 | 구조화 응답 | Pydantic + 허용 fact ID/코드 + 서버 renderer | 자유 텍스트 + regex: 의미 검증 불완전; JSON Schema 단독: 형식 검증은 가능하나 업무 정책 별도; 모델 function calling: 벤더별 차이 | 기존 Pydantic 활용, 숫자/상태를 서버에서 삽입해 생성 오류 표면 축소 |
| A13 | 프롬프트 관리 | Git 관리 텍스트/설정 + hash | DB 편집기: 운영 변경에 유용하나 버전 승인 복잡; Prompt registry SaaS: 비용 및 서비스 의존 | 변경 이력·재현성·무료. 비밀 및 실제 학생 자료 포함 금지 |
| A14 | LLM 평가 | pytest 기반 harness + JSONL fixture + 수동 rubric | Ragas/DeepEval: 지표·자동화 제공하나 현재 정형 사실 검증에 불필요한 judge 비용 가능; 수동만: 반복 어려움 | 결정적 지표 및 모델 원시 결과 비교. 의미 판단은 사람의 별도 검토 |
| A15 | Retrieval | SQL 우선, RAG 보류 | pgvector: 비정형 문서 검색 필요 시 유용; 별도 Vector DB: 운영 인프라 추가; 키워드 검색: 단순 지침 조회에 충분할 수 있음 | 현재 정형 학생 기록은 관계형 조회가 더 명확. 별도 검색 문제와 평가셋 확보 후 결정 |
| A16 | 운영 로그 | 기존 구조화 로그 + request/job ID | Prometheus/Grafana: 장기 시계열 운영에 유용하나 인프라 추가; SaaS APM: 무료 제한/개인정보; print: 구조·추적 부족 | 기존 로그 활용, 민감 정보 없이 오류/지연 집계. 상시 운영 지표 과장 금지 |
| A17 | 복구 훈련 | pg_dump/pg_restore | 파일/볼륨 복사: 환경 의존 및 정합성 주의; PITR: 운영 복구에 유용하나 관리·플랜 제약 | 합성 DB 별도 복구로 검증 가능. HA/PITR 성능을 증명하지 않음 |
| A18 | 배포 | 기존 Vercel/Render/Neon | AWS: 실무 학습 가치 있으나 과금·운영 부담; 신규 무료 호스팅: 이전 비용 | 기존 서비스 유지. 로컬 Worker 실험 및 명시적 프리뷰. 상시 Worker 무료 보장하지 않음 |
| A19 | 인증 고도화 | 기존 서버 세션 유지 + 필요 시 PostgreSQL 기반 제한·재설정 상태 | OAuth/OIDC·소셜 로그인: 현재 직원용 포트폴리오에 과도; JWT 전면 전환: 즉시 폐기·비활성화 반영 이점 감소; Redis/별도 인증 서버: 신규 인프라 부담 | 현재 인증·CSRF·RBAC 계약은 충분하다. 메모리 상태가 재시작·다중 Worker 요구를 실제로 막고 P0 완료 후 별도 승인될 때만 DB로 이전 |
| A20 | 교사용 인사이트 | 결정적 SQL/Python 계산 + 지표 정의 + 원본 기록 링크 | LLM 리포트: 학생 데이터의 외부 전송·보존·재학습·국외 이전·삭제를 통제하거나 입증하기 어렵고 정확성 평가 비용도 증가; 규칙 없는 위험 예측: 근거와 검증 곤란 | 개인정보 보호를 최우선으로 외부 모델 전송을 배제한다. 교사의 현재 문제는 생성보다 정확한 확인 항목과 근거 탐색이므로 기존 데이터로 재현 가능한 결과를 사용한다 |

## 3. 보류된 작업 큐 설계 후보 (A06, 실행 금지)

`background_job` 후보 필드: id, job_type, scope_id, requested_by, idempotency_key, payload_hash, status, attempts, max_attempts, available_at, lease_until, lease_token, result_ref, error_code, created_at, updated_at. 실제 타입/키는 기존 스키마 감사 후 확정한다. 요청자+업무 scope+key에 unique; 동등 payload 재요청은 기존 job, 다른 payload는 충돌. 민감 payload는 최소화하고 만료 정책을 둔다.

1. 요청 검증 및 job insert를 트랜잭션으로 완료하고 202 반환.
2. Worker는 짧은 트랜잭션에서 처리 가능한 행을 `FOR UPDATE SKIP LOCKED`로 선점하고 lease token 및 attempt를 갱신한 뒤 commit.
3. 트랜잭션 밖에서 제한된 handler 실행. timeout과 lease 관계를 명시하고 필요 시 heartbeat 사용.
4. 결과 저장 시 job ID + 현재 lease token + RUNNING 조건으로 compare-and-set. 오래된 Worker의 결과는 폐기. 결과/상태/감사 원자적 저장.
5. 만료 lease 복구, 제한적 backoff 및 jitter, 영구 오류 분류. polling 간격/최대 동시 처리량은 합성 부하 측정으로 정함.

보장: 적어도 한 번 실행될 수 있는 모델 호출, DB 결과의 중복 저장 방지. 외부 호출 exactly-once 보장 아님. 실제 메시지 발송은 별도 Outbox 및 외부 멱등성/불확실 결과 대조 정책이 필요하며 현재 범위 밖이다.

## 4. 취소된 AI 데이터 및 보안 구상 (기록 전용)

추가 후보: `ai_report`(리포트 revision 및 승인 상태), `ai_generation_run`(실행 메타데이터 및 평가), snapshot은 필요 시 run 내부 JSONB 또는 독립 테이블. 원본 DB 스키마 변경은 최소화한다. Alembic 신규 revision으로 관리하고 이전 ERD를 보존한다. 원본 버전/hash 비교는 경쟁 상황에서 검사와 승인 사이 변경이 끼어들지 않도록 기존 locking 또는 동등한 트랜잭션 경계 사용. worker 처리 중 권한/원본 변경은 결과를 stale 처리하고 승인 시 재검증한다.

LLM에는 최소 집계 facts만 제공하며 실제 학생 데이터, 이름, 연락처, 학교, 자유 입력 및 비밀정보는 전달하지 않는다. 외부 모델은 데이터베이스 접근 권한을 갖지 않는다. 전송 전 allowlist payload 검증, 길이 제한, 호출 timeout, feature flag, 일일/실행당 quota cap을 적용한다. 무료 여부가 불확실하면 호출하지 않는다. 실제 데이터 적용은 별도 법적·개인정보 검토 필요.

## 5. v2.1.0 확정 결과 (2026-11-30)

2절의 선택은 아래처럼 정리되었다. 확정 근거는 실제 구현과 CI 결과다.

| ADR | 결과 | 근거 |
|---|---|---|
| A01~A04 | **확정(기존 유지)** | FastAPI·React/TS/Ant Design·PostgreSQL 17.6·SQLAlchemy/Alembic(001~011) 그대로 사용. v2.1에서 스키마 변경 없음 |
| A05 | **확정(기존 유지)** | 분석 지표는 기존 SQL·Python 결정적 계산을 재사용(`evidence/phase13_analytics_traceability.md`) |
| A06 | P2 보류 | 장시간 작업 필요성이 측정되지 않음. Task 14-01~14-03 미실행 |
| A07 | **확정** | GitHub Actions(`.github/workflows/ci.yml`): `permissions: contents: read`, 브랜치별 `concurrency`, job timeout, 운영 비밀값 없음, 자동 배포 없음. PR #4에서 성공을, probe PR #5에서 실패 감지를 확인 |
| A08 | **확정** | pytest + 일회용 PostgreSQL 17.6 서비스. 빈 DB 마이그레이션 후 통합 141 통과. 기존 DB 안전 가드 허용 목록을 CI에서도 그대로 통과 |
| A09 | **확정** | Vitest 유지(16개 파일 121), Playwright 1.65 + Chromium으로 핵심 E2E 5건만 제한 도입. 로컬 2회·CI 5/5 통과. 상태를 바꾸는 테스트라 `retries: 0`, Vitest는 `e2e/**` 제외 |
| A10~A15 | 철회(기록 보존) | 2026-11-28 결정. LLM·프롬프트·평가·Retrieval은 구현하지 않음 |
| A16 | **확정(기존 유지, 측정 근거 추가 2026-12-21)** | 로컬 합성 부하(k6, VU 1~40)에서 Prometheus/Grafana와 기존 로그를 비교했다. VU 40까지 p95 972ms, 5xx 0%. 풀 포화와 DB 장애를 기존 로그로 구분할 수 있었다. 운영에는 수집기를 배포하지 않는다. 상세는 아래 A16 메모 |
| A17 | **개발 DB만 확인(2026-12-22)** | Task 12-03(P1 백업·복구 훈련)은 일정 우선순위로 제외했고, 2026-12-21 v3.0 보류로 릴리스로 만들지 않는다([06 1절](06_V30_CONDITIONAL.md#1-상태)). 릴리스와 별개로 개발 DB 복원 리허설을 했다. C: 사본을 일회용 컨테이너에 `pg_restore`하고 백업 때 만든 manifest와 대조해 3회 모두 통과했고, 손상 덤프·변조 manifest는 의도대로 실패했다. 운영 DB(Neon) 복원과 HA/PITR은 검증하지 않았다([런북](../../database/restore-runbook.md)) |
| A18 | **확정(기존 유지)** | Vercel/Render/Neon 유지. main 병합 후 Vercel 배포 성공, 운영 `/api/health` 응답 `UP` 확인(2026-11-30) |
| A19 | P2 보류 | 로그인·권한 E2E는 기존 서버 세션·CSRF·RBAC로 통과. 재시작·다중 Worker 문제가 재현되지 않아 이전하지 않음 |
| A20 | **확정** | 외부 모델 전송 없이 결정적 지표 + 원본 기록 링크. R12~R14 추적표 REUSED 21 · PARTIAL 1 · GAP 0(G13 승인). 2026-12-17 분석 화면 버튼 테스트 추가 후 REUSED 22 · PARTIAL 0 · GAP 0([추적표 6절](evidence/phase13_analytics_traceability.md#6-버튼-2개-테스트-추가-후-갱신-2026-12-17)) |

### A16 메모: 운영 로그 판단의 측정 근거 (2026-12-21)

근거 문서: [실험 계획](../../experiments/observability-capacity-plan.md) · [측정 기록과 판정](../../experiments/observability-results.md#판정-계획서-9절)

**왜 측정했나.** A16은 Prometheus/Grafana를 인프라 부담을 이유로 기각했지만, 기존 로그만으로 장애 원인을 찾을 수 있는지는 확인하지 않았다. 이 판단을 검증하려고 로컬에서 한 번 측정했다. v3.0 릴리스가 아니며 기능은 추가하지 않았다.

**어떻게 쟀나.** Windows의 uvicorn 워커 1개, 격리 테스트 DB(55432), 가상학생 60명·5개 반 데이터. k6로 조회·출결 저장(S1), 엑셀 업로드 혼합(S2), 부하 중 DB 중단(S3)을 실행했다. 풀 타임아웃 재현을 위해 보완 측정(H2-L: VU 20 부하 중 `student` 테이블 40초 잠금)을 더했다. 각 시나리오마다 로그만 보고 내린 판단과 대시보드를 보고 내린 판단을 따로 기록했다. 커밋 `c5b4d00`, 각 2회(재측정 D, 충전기 연결·전원 모드 고정).

**결과.** p95는 ms, "1회 / 2회" 순서. p95·풀 최대는 지표(Prometheus 히스토그램 근사) 값이다.

| 시나리오 | VU | p95 | 5xx | 풀 최대 | 로그로 판단 | 지표로 판단 |
|---|---|---|---|---|---|---|
| S1 | 5 | 91 / 87 | 0 | 4 / 1 | 지연 낮음, 오류 없음 | 같음 |
| S1 | 40 | 972 / 956 | 0 | 10 / 10 | 모든 라우트의 `duration_ms`가 함께 늘어남. 원인은 로그에 남지 않음 | 풀 점유 10/10(한도), 타임아웃 0 → 풀 대기 |
| S2 | 10 + 업로드 3 | 227 / 214 | 0 | 10 / 9 | 라우트별로 직접 모으면 `/confirm`이 가장 느리고 다른 라우트도 오름 | 상위 p95 `/confirm` 2,267 / 2,180. 업로드 외 p95 96→205 / 92→189 |
| S3 | 5, DB 61초 정지 | 2,425 / 2,425 | 66.7 / 65.4%(지표) | 5 / 5 | 503의 `error_type`이 `OperationalError`. 첫·마지막 503 시각으로 정지와 회복(재시작 1초 뒤) 확인 | 5xx 비율 급등과 회복이 그래프로 바로 보임 |
| H2-L(보완) | 20, `student` 40초 잠금 | 250 / 213(k6) | 503 30 / 30건 | 10 / 10 | 503의 `error_type`이 전부 `TimeoutError`, 응답 10.0~10.1초 → DB 정지(`OperationalError`, 2.1초 이하)와 구분됨 | `academy_db_pool_timeouts_total` +30 / +30, 로그 건수와 일치 |

재측정 D에서는 부하만으로는 풀이 한도에 닿아도 타임아웃이 나지 않았다. 그래서 통과 조건을 먼저 적어 두고, DB 잠금으로 커넥션을 붙잡는 보완 측정(H2-L)으로 풀 타임아웃을 재현했다. 환경이 느렸던 참고 실행 26건도 같은 결과(`TimeoutError`)였지만 판정 근거로는 쓰지 않았다.

**결론.** Gap 없음. 동시 5명 이하의 p95는 100ms 미만이었다. VU 10 이하에서 5xx와 1초 넘는 p95는 없었다. 풀 포화와 DB 장애는 기존 로그로 구분할 수 있었다. 정상 환경에서 재현한 풀 타임아웃 60건이 전부 `TimeoutError`였고, 그 수는 지표 증가분과 정확히 같았다. 계획 단계에서는 둘 다 같은 `503 DATABASE_UNAVAILABLE`이라 로그로 구분할 수 없다고 가정했다. 그런데 v2.0.0부터 있던 `unhandled_request_error` 로그가 예외 타입(`TimeoutError` / `OperationalError`)을 남기고 있었다. 가설을 세울 때 응답 코드만 보고 이 로그를 놓쳤고, 측정이 이를 바로잡았다. 지표가 더 잘 보여 준 것은 타임아웃 없는 포화에서 지연의 원인(풀 점유 10/10)이었다. 로그에는 지연만 남는다.

**운영에 넣지 않은 이유.**
- Render 무료 인스턴스는 쉬는 동안 잠드는데, 외부에서 주기적으로 수집하면 계속 깨어 있게 된다.
- 사설 네트워크가 없어 `/metrics`를 인터넷에 노출해야 한다.
- 외부 SaaS(Grafana Cloud 등)는 무료 한도와 데이터 반출 검토가 필요하다.
- 계측 코드는 `ACADEMY_METRICS_ENABLED`가 꺼져 있으면 동작하지 않으며, 운영에서는 끈다.

**다시 검토할 조건.**
- 워커를 2개 이상으로 늘리거나 유료 인스턴스로 옮길 때
- 실제 사용자 장애에서 로그로 원인을 찾지 못한 사례가 나올 때

**한계.** 로컬 합성 부하 측정이며 운영 성능이 아니다. Neon의 네트워크 지연, Render의 CPU 제한, 콜드 스타트는 반영하지 않았다. 실제 학원의 동시 사용자 수는 측정하지 않았다. 이 구성에서 풀 타임아웃은 부하만으로는 나지 않았고, DB 잠금으로 커넥션을 붙잡았을 때 났다. 운영(Neon)은 쿼리마다 네트워크 왕복이 더해져 커넥션을 더 오래 쥐므로 로컬보다 일찍 날 수 있다. 운영에서의 발생 시점은 측정하지 않았다.

