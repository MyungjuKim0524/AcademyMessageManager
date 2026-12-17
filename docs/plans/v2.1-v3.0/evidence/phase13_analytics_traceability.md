# Phase 13-01 — Analytics R12~R14 요구사항 추적표

- **작성일**: 2026-11-30 · **브랜치**: `v2.1/phase-13` (`d024050` 기준)
- **대조 대상**:
  - 지표 정의: `docs/analytics/phase10-metric-definitions.md`
  - 백엔드 구현: `backend/app/modules/analytics/router.py`, `service.py`, `repository.py`, `backend/app/modules/auth/dependencies.py`
  - 백엔드 통합 테스트: `backend/tests/test_phase10_analytics_integration.py`
  - 프론트엔드 구현·테스트: `frontend/src/features/analytics/AnalyticsPage.tsx`, `AttendancePanel.tsx`, `GradesPanel.tsx`, `AnalyticsPage.test.tsx`, `frontend/src/features/message-operations/MessageOperationsPage.tsx`, `MessageOperationsPage.test.tsx`
- **판정 기준**: `REUSED(PASS)` (기존 구현 + 테스트 확인) / `PARTIAL` (구현은 있으나 일부 테스트 또는 브라우저 E2E 미검증) / `GAP` (미구현)

---

## 1. R12 — 지표 의미 유지

| 요구사항 | 기존 구현(파일:줄) | 기존 테스트(파일::테스트명) | 판정 |
|---|---|---|---|
| 미입력 ≠ 결석 | `backend/app/modules/analytics/service.py:155-156` (`status is None` → `unrecorded`), `46`, `frontend/src/features/analytics/AttendancePanel.tsx:61-63` | `backend/tests/test_phase10_analytics_integration.py::test_class_attendance_counts_match_hand_calculation`, `test_student_attendance_history_and_period_filter`, `frontend/src/features/analytics/AnalyticsPage.test.tsx::opens a student's lesson-by-lesson attendance and keeps the student in the address` | REUSED(PASS) |
| 미입력 ≠ 0점 (0점 ≠ 미응시 ≠ 미입력) | `backend/app/modules/analytics/service.py:188-214`, `repository.py:214` (`SCORED`만 평균), `frontend/src/features/analytics/GradesPanel.tsx:9-14, 182, 195` | `backend/tests/test_phase10_analytics_integration.py::test_assessment_stats_match_hand_calculation`, `test_assessment_detail_separates_zero_not_taken_and_missing`, `test_student_grade_trend_is_ordered_and_uses_percentages`, `frontend/src/features/analytics/AnalyticsPage.test.tsx::summarises each session for the class, separates missing from zero and opens a session` | REUSED(PASS) |
| 인정결석 제외 | `backend/app/modules/analytics/service.py:67-69` (`recorded - excused`), `364-366` (관심 필요 학생 미집계) | `backend/tests/test_phase10_analytics_integration.py::test_class_attendance_counts_match_hand_calculation`, `test_student_attendance_rows_cover_period_rules`, `test_watchlist_flags_students_by_rule_with_reasons_and_report_compares_with_the_class` | REUSED(PASS) |
| 지각 인정 | `backend/app/modules/analytics/service.py:5-6, 67-69` (`present + late`) | `backend/tests/test_phase10_analytics_integration.py::test_class_attendance_counts_match_hand_calculation`, `test_student_attendance_rows_cover_period_rules` | REUSED(PASS) |
| 휴원·수강 기간 반영 (`eligible_on`) 및 대상 외 기록 분리 | `backend/app/modules/analytics/repository.py:26, 40, 163`, `service.py:153-161` (`outside_records`) | `backend/tests/test_phase10_analytics_integration.py::test_student_attendance_rows_cover_period_rules`, `test_student_attendance_history_and_period_filter`, `test_assessment_stats_match_hand_calculation` | REUSED(PASS) |
| 분모 0이면 `null` (0% 미표시) | `backend/app/modules/analytics/service.py:56-61, 204`, `AttendancePanel.tsx:59, 106`, `GradesPanel.tsx:177` | `backend/tests/test_phase10_analytics_integration.py::test_empty_period_returns_zero_counts_and_no_rates`, `test_student_attendance_rows_cover_period_rules`, `test_assessment_stats_match_hand_calculation`, `frontend/src/features/analytics/AnalyticsPage.test.tsx::shows the attendance figures from the server, the distribution in words and the excluded lessons` | REUSED(PASS) |

---

## 2. R13 — 학습 인사이트 API

| 요구사항 | 기존 구현(파일:줄) | 기존 테스트(파일::테스트명) | 판정 |
|---|---|---|---|
| `GET /api/analytics/attendance` (출결 분석·기간/반 필터·계산식 정책 노출) | `backend/app/modules/analytics/router.py:37-41`, `service.py:109-140` | `backend/tests/test_phase10_analytics_integration.py::test_class_attendance_counts_match_hand_calculation`, `test_lesson_level_unrecorded_counts_for_entry_links` | REUSED(PASS) |
| `GET /api/analytics/attendance/students/{student_id}` (학생별 출결 이력·원본 `lesson_id` 참조) | `backend/app/modules/analytics/router.py:44-59`, `service.py:142-184` | `backend/tests/test_phase10_analytics_integration.py::test_student_attendance_history_and_period_filter` | REUSED(PASS) |
| `GET /api/analytics/grades` (성적 분석·기간/반 필터) | `backend/app/modules/analytics/router.py:62-64`, `service.py:216-228` | `backend/tests/test_phase10_analytics_integration.py::test_assessment_stats_match_hand_calculation` | REUSED(PASS) |
| `GET /api/analytics/grades/assessments/{assessment_id}` (평가별 성적 상세) | `backend/app/modules/analytics/router.py:67-73`, `service.py:230-254` | `backend/tests/test_phase10_analytics_integration.py::test_assessment_detail_separates_zero_not_taken_and_missing` | REUSED(PASS) |
| `GET /api/analytics/grades/students/{student_id}` (학생별 성적 추이) | `backend/app/modules/analytics/router.py:76-89`, `service.py:256-287` | `backend/tests/test_phase10_analytics_integration.py::test_student_grade_trend_is_ordered_and_uses_percentages` | REUSED(PASS) |
| `GET /api/analytics/watchlist` (관심 필요 학생·판단 기준 `rules` 및 기간 노출) | `backend/app/modules/analytics/router.py:92-95`, `service.py:35-44, 299-406` | `backend/tests/test_phase10_analytics_integration.py::test_watchlist_flags_students_by_rule_with_reasons_and_report_compares_with_the_class` | REUSED(PASS) |
| `GET /api/analytics/students/{student_id}/report` (학생 학습 현황·원본 `lesson_id`/`assessment_id` 참조) | `backend/app/modules/analytics/router.py:98-111`, `service.py:408-458` | `backend/tests/test_phase10_analytics_integration.py::test_watchlist_flags_students_by_rule_with_reasons_and_report_compares_with_the_class` | REUSED(PASS) |
| 기간 검증(역전·366일 초과 차단) 및 읽기 전용 보장 | `backend/app/modules/analytics/service.py:102-106`, `router.py:28-111` (GET 전용) | `backend/tests/test_phase10_analytics_integration.py::test_requests_need_a_session_and_a_valid_period`, `test_analytics_reads_never_write` | REUSED(PASS) |
| 담당 반 제한 · IDOR · 비활성 계정 차단 (브라우저 검증: 14-A1 E2E, 5절 갱신 참고) | `backend/app/modules/analytics/service.py:85-99`, `backend/app/modules/auth/dependencies.py:54-62` | `backend/tests/test_phase10_analytics_integration.py::test_access_is_limited_to_assigned_classes_and_ids_cannot_cross_classes` (API 통합 통과; 브라우저 검증: 14-A1 E2E, 5절 갱신 참고) | REUSED(PASS) |

---

## 3. R14 — 분석 UI 및 표기 구분

| 요구사항 | 기존 구현(파일:줄) | 기존 테스트(파일::테스트명) | 판정 |
|---|---|---|---|
| 빈 데이터(empty) 상태 표시 | `frontend/src/features/analytics/AnalyticsPage.tsx:70-71`, `AttendancePanel.tsx:44-49, 95, 121`, `GradesPanel.tsx:52, 104, 142, 168-171` | `frontend/src/features/analytics/AnalyticsPage.test.tsx::explains an empty period with a way to the entry screen, and shows server errors as they are` | REUSED(PASS) |
| 오류(error) 상태 및 잘못된 기간 차단 표시 | `frontend/src/features/analytics/AnalyticsPage.tsx:58-60, 69, 94`, `AttendancePanel.tsx:30, 115`, `GradesPanel.tsx:47, 76, 79, 159, 192` | `frontend/src/features/analytics/AnalyticsPage.test.tsx::does not query an impossible period` | REUSED(PASS) |
| 권한 상태 표시 및 타 반 차단 (브라우저 검증: 14-A1 E2E, 5절 갱신 참고) | `frontend/src/features/analytics/AnalyticsPage.tsx:34, 71` (`pickClassroom`), `AttendancePanel.tsx:30`, `GradesPanel.tsx:159` | `frontend/src/features/analytics/AnalyticsPage.test.tsx::shows the server message when access is denied` (mock API 오류만 검증; 브라우저 검증: 14-A1 E2E, 5절 갱신 참고) | PARTIAL |
| 교사 확인 항목과 원본 기록 이동 (브라우저 검증: 14-A2 E2E, 5절 갱신 참고) | `AttendancePanel.tsx:42` (`수업 목록 확인`), `:47` (`출결 관리로 이동`), `:86,127` (`출결 입력`/`출결 화면`), `GradesPanel.tsx:41,134` (`학습 현황`), `:170` (`평가 관리로 이동`), `:189` (`성적 입력 (학습 현황)`) | `AnalyticsPage.test.tsx::shows the attendance figures...`, `opens a student's lesson-by-lesson attendance...`, `explains an empty period...`, `summarises each session...` (`AttendancePanel.tsx:42`, `GradesPanel.tsx:134,170` 개별 클릭 Vitest 부재; 브라우저 검증: 14-A2 E2E, 5절 갱신 참고) | PARTIAL |
| 과제 완료율(데이터로 입증 가능한 등급만 표시, 미입증 % 미표시) | `frontend/src/features/analytics/GradesPanel.tsx:140-148` (`prework`, `weekly` 등급만 표시) | `frontend/src/features/analytics/AnalyticsPage.test.tsx::reports a student per 평가 항목 against the class average of each session, with homework and attendance` | REUSED(PASS) |
| 추가 확인: 출결 입력 완료율(`record_rate`)과 출석률(`attendance_rate`) 표기 구분 | `frontend/src/features/analytics/AttendancePanel.tsx:55-60, 105-106` | `frontend/src/features/analytics/AnalyticsPage.test.tsx::shows the attendance figures from the server, the distribution in words and the excluded lessons` | REUSED(PASS) |
| 추가 확인: 메시지 Mock 처리 완료율과 실발송률 표기 구분 | `frontend/src/features/message-operations/MessageOperationsPage.tsx:24-26, 180, 200` (`모의 발송 기준 현황입니다`, `모의 발송 완료`) | `frontend/src/features/message-operations/MessageOperationsPage.test.tsx::shows totals, per-class rows and the processing list with statuses in words, labelled as mock` | REUSED(PASS) |

---

## 4. 판정 집계 · PARTIAL/GAP 상세 · G13 판정 의견

- **판정 집계 (총 22개 항목)**:
  - **REUSED(PASS)**: **20건** (R12 6건, R13 9건, R14 3건, 추가 확인 2건)
  - **PARTIAL**: **2건** (R14 권한 상태 브라우저 검증, R14 원본 기록 이동 일부 버튼 및 브라우저 검증)
  - **GAP**: **0건**
- **PARTIAL 항목 상세**:
  1. **R14 — 권한 상태**: Vitest(`AnalyticsPage.test.tsx`)에서는 mock API의 `403 CLASSROOM_ACCESS_DENIED` 메시지 렌더링만 검증하며, 실제 브라우저 세션·타 반 URL 차단·비활성 계정 차단 검증은 **14-A1 E2E(미검증)** 범위로 이관됨.
  2. **R14 — 원본 기록 이동**: `출결 입력`, `출결 관리로 이동`, `성적 입력 (학습 현황)` 버튼은 Vitest로 검증되었으나, `AttendancePanel.tsx:42`(`수업 목록 확인`), `GradesPanel.tsx:134`(`학습 현황`), `GradesPanel.tsx:170`(`평가 관리로 이동`) 버튼의 개별 Vitest 클릭 테스트가 없고 실제 라우팅·데이터 연동은 **14-A2 E2E(미검증)** 범위로 이관됨. 단, 14-A2 E2E가 클릭하는 버튼은 `출결 입력`과 `학습 현황`(`GradesPanel.tsx:134`)뿐이므로, `수업 목록 확인`(`AttendancePanel.tsx:42`)과 `평가 관리로 이동`(`GradesPanel.tsx:170`)은 E2E 통과 후에도 자동 테스트가 없는 상태로 남는다.
- **G13 판정 의견**:
  - R12(지표 의미)와 R13(API 계약·권한·읽기 전용)은 기존 구현과 PostgreSQL 통합 테스트로 전 항목 **REUSED(PASS)** 확인됨.
  - R14의 신규 분석 UI·API·차트 신설은 불필요(`13-03 REUSED/DROP`)하며, `PARTIAL` 2건은 모두 **브라우저 E2E(`14-A1/A2`)** 단계에서 실제 격리 DB·브라우저로 검증하는 것이 계획(`05_V21_DEVELOPMENT.md` G13 기준)과 일치함. 따라서 **G13 통과(기존 Analytics 모듈 재사용 확정)**를 권고함.

---

## 5. E2E 실행 후 갱신 (2026-11-30)

위 1~4절은 Task 13-01 시점(E2E 실행 전)의 판정이다. 이후 E2E 5건을 일회용 격리 PostgreSQL + FastAPI + Vite 환경에서 시드부터 2회 반복 실행해 모두 통과했다. 이어서 PR #6 CI `e2e` job 5/5 통과.

| 13-01 PARTIAL 항목 | 브라우저 검증 내용 (`frontend/e2e/`) | 갱신 판정 |
|---|---|---|
| R14 권한 상태 표시 및 타 반 차단 | `auth-rbac.spec.ts` › 교사는 담당 반만…: 타 반 `/classes`·`/analytics` URL에서 타 반 학생 비노출, 같은 세션의 타 반 분석 API 403 `CLASSROOM_ACCESS_DENIED`, `/staff` 권한 없음 화면. 비활성 계정 세션 차단은 별도 테스트 | REUSED(PASS) |
| R14 교사 확인 항목과 원본 기록 이동 | `workflows.spec.ts` › 분석 화면에서…: 출결 분석 `출결 입력` → 해당 수업 출결 탭, 학생 학습 현황 평가 행 `학습 현황` → 진도·성적 화면 | PARTIAL 유지 — `수업 목록 확인`(`AttendancePanel.tsx:42`)·`평가 관리로 이동`(`GradesPanel.tsx:170`)은 Vitest·E2E 모두 없음 |

갱신 집계: REUSED(PASS) 21건, PARTIAL 1건, GAP 0건.

**G13 판정: 통과(2026-11-30 사용자 승인).** 남은 PARTIAL 1건은 신규 구현 없이 한계로 기록한다(README "알려진 제한").

## 6. 버튼 2개 테스트 추가 후 갱신 (2026-12-17)

남은 PARTIAL 1건의 버튼 2개에 Vitest 클릭 테스트를 추가했다. 화면 코드는 바꾸지 않았다.

| 버튼 | 테스트 (`frontend/src/features/analytics/AnalyticsPage.test.tsx`) | 확인 내용 |
|---|---|---|
| `수업 목록 확인`(`AttendancePanel.tsx:42`) | `opens the lesson list from the warning about past lessons left out of the count` | 집계에서 빠진 지난 수업 안내 → `/classes?classroom=1&tab=lessons` |
| `평가 관리로 이동`(`GradesPanel.tsx:170`) | `offers assessment management when the period has no assessments` | 평가 없는 기간 → `/classes?classroom=1&tab=grades` |

두 버튼의 이동 주소를 일부러 바꾸면 두 테스트가 실패하고, 되돌리면 통과하는 것을 확인했다.
`학습 현황`(`GradesPanel.tsx:134`)은 14-A2 E2E가 클릭한다. 따라서 R14 원본 기록 이동은 **REUSED(PASS)**로 갱신한다.

갱신 집계: REUSED(PASS) 22건, PARTIAL 0건, GAP 0건.
