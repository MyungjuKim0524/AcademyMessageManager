# Phase 12-01 — 기준선 감사 및 Phase 12 결과 기록

> **사후 작성 안내**: 본 문서는 Phase 12-01(읽기 전용 감사) 및 Phase 12-02(GitHub Actions CI) 완료 후, G12 승인 근거와 함께 사후 정리된 증빙 문서입니다.

- **기준선 commit**: `804ea47` (v2.0 + 문서 정리)
- **현재 브랜치 / 병합 상태**: `v2.1/phase-13` (`main` `d024050`에 Phase 12 CI, Task 13-02 용어 정리, `docs/plans` 병합 완료)

---

## 1. 기준선 저장소 구조 및 계약 (`804ea47` 기준)

| 영역 | 확인 내용 | 근거 경로 |
|---|---|---|
| 백엔드 모듈 | 7개 모듈 (`auth`, `learningops`, `academics`, `lesson_upload`, `notifications`, `message_operations`, `analytics`) + Router→Service→Repository 구조 | `backend/app/main.py`, `backend/app/modules/` |
| 데이터베이스 · 마이그레이션 | PostgreSQL 17.6, 테이블 20개, Alembic `001`~`011` (`011_staff_deleted_status` head) | `docs/database/ERD.md`, `backend/alembic/versions/` |
| API 계약 | 엔드포인트 82개 (OpenAPI 3.1.0, API 버전 2.0.0), 세션 쿠키 + `X-CSRF-Token`, `/docs` 기본 비공개 | `docs/api/README.md`, `docs/api/openapi.json` |
| 테스트 체계 · DB 안전장치 | 비DB 단위 테스트(`pytest -m "not postgres"`), 격리 PostgreSQL 통합 테스트(`pytest -m postgres`), 프론트엔드 Vitest/Testing Library (`npm test`), DB 안전 가드(`ACADEMY_DB_MODE=test`, `ACADEMY_DB_TEST_MODE=1`, 포트 `55432`) | `backend/app/db/safety.py`, `scripts/verify-all.ps1`, `scripts/run-postgres-integration.ps1`, `compose.postgres-test.yml` |
| 기존 보안·정합성 자산 | 서버 세션·Argon2id·유휴 만료·담당 반 경계·원본 변경 TOCTOU 잠금·Mock 발송 전용 | `docs/reviews/phase11_2_security_audit.md`, `docs/reviews/phase11_3_integrity_remediation.md` |

---

## 2. 기준선 감사 확인 Gap 및 범위 결정

| 요구사항 | 기준선 판정 | 근거 및 조치 |
|---|---|---|
| R11 (CI) | **GAP** | 기준선 시점 `.github/workflows/` 부재 → **Task 12-02**에서 `.github/workflows/ci.yml` 신설 |
| R12~R14 (학습 분석) | **기존 구현 재사용 대상** | `analytics/router.py` 7종 API, `phase10-metric-definitions.md`, `test_phase10_analytics_integration.py` 존재 → Phase 13에서 추적표로 재사용 증빙 |
| R19 (핵심 권한 E2E) | **GAP** | Playwright 미설치·브라우저 권한 E2E 부재 → **Task 14-A1**로 이관 |
| R20 (핵심 교육 업무 E2E) | **GAP** | 브라우저 교육 업무 E2E 부재 → **Task 14-A2**로 이관 |

---

## 3. Phase 12-02 (GitHub Actions CI) 및 G12 승인 결과

- **구현 내용**: `.github/workflows/ci.yml` 신설 (`ubuntu-latest` 무료 러너, `permissions: contents: read`, `concurrency` 중복 취소, `timeout-minutes` backend 15 · frontend 25 · e2e 15, PostgreSQL `17.6-alpine` 서비스 포트 `55432:5432`로 `safety.py` 준수).
- **G12 검증 근거**:
  - **PR #4 CI 성공**: 백엔드 단위 **165 통과 + 1 skip**(로컬 전용 샘플 엑셀(`.dev-data`, Git 미포함)이 없어 `test_every_sample_workbook_row_has_a_planned_student` skip), PostgreSQL 통합 **141 통과**, 프론트엔드 Vitest **16개 파일 121 통과**, 프로덕션 빌드 성공. `main` 병합 후 CI도 성공.
  - **probe PR #5 실패 감지**: 의도한 실패 테스트로 Backend job이 `exit 1` 실패함을 확인한 뒤 PR은 닫고 임시 브랜치는 삭제함.
  - **로컬 PostgreSQL 통합 테스트**: 격리 테스트 DB(`academy-learningops-postgres-test`) 대상 `scripts/run-postgres-integration.ps1` 통과 확인 후 `docker stop`으로 중지(볼륨 유지).

---

## 4. Task 12-03 (P1 백업·복구 훈련) 제외 사유

- `04_ROADMAP.md` 및 `05_V21_DEVELOPMENT.md`의 우선순위 기준에 따라 Task 12-03은 **P1(일정 여유 시 수행, 지연 시 제외)** 항목입니다.
- v2.1 P0 핵심 과제(CI 자동화, Analytics 재사용 증빙, Playwright E2E)에 일정을 집중하기 위해 **일정 우선순위에 따라 이번 v2.1 범위에서 제외**했습니다. (필요 시 조건부 v3.0 후보로 재검토 가능)
