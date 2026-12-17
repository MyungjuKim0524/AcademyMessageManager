# ADR 0002: 모듈형 모놀리스 유지, 마이크로서비스(MSA) 분리 안 함

- 상태: 채택
- 기록일: 2026-12-17 (방향은 Phase 6 이벤트 설계 보류와 v2.1 범위 동결 때 이미 정해졌고, 근거를 이번에 한곳에 정리했다)
- 범위: 백엔드 배포 구조(서비스 분리, 데이터베이스 분리, 메시지 브로커)

> **이 문서의 비교는 코드 구조와 운영 조건에서 추론한 것이다.** MSA로 분리를 시도하거나 비용을 측정하지 않았다. 사실로 확인한 것과 추론한 것을 구분해서 적었다.

## 배경

Java Swing 데스크톱 프로그램(v1.x, 단일 사용자)을 FastAPI + React + PostgreSQL 다중 사용자 웹서비스(v2.0.0)로 전환했다. 전환 과정에서 "서비스를 나눌 것인가"를 검토했고, 나누지 않았다. 이 결정은 `docs/archive/phases/phase6-event-architecture-design.md`(Kafka 이벤트 설계 보류)와 `docs/plans/v2.1-v3.0/01_PRODUCT_PLAN.md`(MSA·Kafka·K8s를 범위에서 제외)에 한 줄씩만 남아 있었다.

## 확인된 사실 (2026-12-17 기준)

| 항목 | 내용 | 근거 |
|---|---|---|
| 배포 단위 | FastAPI 앱 1개(라우터 7개), PostgreSQL 1개, 업무 테이블 20개 | `backend/app/main.py`, [ERD](../database/ERD.md) |
| 모듈 | `auth`, `learningops`, `academics`, `lesson_upload`, `notifications`, `message_operations`, `analytics`. 각 모듈은 Router → Service → Repository | `backend/app/modules/` |
| 모듈 간 참조 | 다른 모듈의 Repository를 직접 import하는 곳이 있다(예: `analytics/service.py`가 `AcademicsRepository`를, `notifications/repository.py`가 `LearningOpsRepository`를 사용). 이 호출은 모두 읽기 전용이다. 담당 반 접근 확인(`can_access_classroom` 4곳, `classrooms_for_principal`·`can_access` 각 1곳), 반 조회(`classroom` 1곳), 재적·진행 수업 판정용 SQL 조건(`eligible_on`, `held_lesson`) 공유다. 쓰기 호출은 확인되지 않았다. `auth`는 다른 모듈을 참조하지 않는다. `learningops`→`auth`, `academics`→`auth`·`learningops`, `analytics`→`academics`·`auth`, `notifications`→`academics`·`learningops`·`auth`, `lesson_upload`·`message_operations`→`academics`·`learningops`·`notifications`·`auth`. 순환은 없다 | `from app.modules.…` import 문 |
| 한 트랜잭션으로 묶은 규칙 | 메시지 발송은 원본(출결·성적) 행 5종을 고정 순서로 잠근 뒤 원본 변경 여부를 다시 검사한다(INT-01). 엑셀 확정은 반 단위 잠금 하나 안에서 출결·성적 저장과 메시지 초안 생성을 처리한다 | [정합성 수정 보고서](../reviews/phase11_3_integrity_remediation.md) |
| 측정된 병목 | 반 단위 출결 쿼리 하나(369.8 → 45.9 ms). 쿼리 개선으로 해결했다 | [Phase 10 보고서 14절](../archive/phases/phase10-learning-analytics.md#14-성능-테스트-db-합성-데이터에서-실측-끝나면-rollback) |
| 운영 조건 | 개발자 1명, 가상 데이터, 무료 플랜(Vercel·Render·Neon), 워커 1개(로그인 시도 제한이 서버 메모리에 있음) | [main Ruleset](../ci/main-ruleset.md), [README 알려진 제한](../../README.md#알려진-제한) |

## 결정

- 지금처럼 **FastAPI 앱 하나와 PostgreSQL 하나로 이루어진 모듈형 모놀리스**를 유지한다.
- 서비스 분리, 서비스별 데이터베이스, 메시지 브로커(Kafka 등)는 도입하지 않는다.
- 모듈 간 참조는 지금 방향(`auth` ← `learningops` ← `academics` ← 나머지)을 유지하고, 순환 참조를 만들지 않는다.
- 다른 모듈의 Repository 직접 참조(위 표)는 지금 고치지 않는다. 읽기 전용 권한 확인과 지표 SQL 조건 공유이며 의도된 방식이다. `eligible_on`·`held_lesson`은 메시지 처리 현황과 출결 분석이 같은 정의를 쓰도록 한곳에 둔 것이어서(`docs/analytics/phase10-metric-definitions.md`), 모듈마다 복사하면 지표가 어긋날 수 있다.

## 검토한 대안과 비용 (추론)

| 대안 | 얻는 것 | 이 서비스에서 드는 비용 | 판단 |
|---|---|---|---|
| 모듈형 모놀리스 유지(채택) | 트랜잭션·행 잠금·FK·제약으로 정합성을 보장하는 지금의 방식 그대로. 배포·테스트·장애 추적이 한 곳 | 모듈 간 import 방향이 도구로 강제되지 않음. 배포와 확장이 한 단위 | 채택 |
| MSA 분리(인증·학사·메시지·분석 등) | 독립 확장, 팀별 독립 배포, 장애 격리 | 위 INT-01과 엑셀 확정처럼 여러 모듈에 걸친 규칙을 분산 트랜잭션(Saga·Outbox)으로 다시 만들어야 한다. 이미 고친 동시성 결함이 다시 열릴 수 있다. 서비스 간 인증, 계약 테스트, 서비스별 배포·무료 플랜의 유휴 정지 누적도 새로 생긴다 | 이점이 이 서비스에 해당하지 않아 제외 |
| 이벤트 기반(Kafka) | 비동기 처리, 재처리 | 브로커 운영이 필요하다. 비동기 알림이 여러 곳에서 필요해질 때만 의미가 있고, 지금은 없다 | 보류(Phase 6 설계 문서) |

MSA의 이점이 이 서비스에 해당하지 않는 이유(추론):
- 독립 확장: 사용자가 학원 직원뿐이고, 측정된 병목은 쿼리 하나였다.
- 팀별 독립 배포: 개발자가 1명이다.
- 장애 격리: 모든 업무가 같은 학생·반 데이터에 의존해서, 한 부분이 멈추면 나머지도 쓸 수 없다.
- 학생·보호자 정보가 한 DB에 있어 접근 통제 지점이 한 곳이다. 나누면 노출 지점이 늘어난다.

## 결과와 제한

- 정합성 규칙(INT-01~04)과 통합 테스트 141건, E2E 5건이 DB 하나 위에서 그대로 유지된다.
- 모듈 간 import 방향을 검사하는 도구는 없다. 위 Repository 직접 참조는 결함이 아니라 현재의 설계지만, 프로세스를 나눌 때는 공용 모듈이나 Service 호출로 옮겨야 하는 지점이다. 호출 지점이 적어 큰 작업은 아니라고 추정하지만, 분리 비용이 "낮다"고 단정하지는 않는다.
- 워커 1개 전제와 인증 상태의 서버 메모리 보관은 별개의 제한이며 [ADR 0001](0001-local-session-authentication.md)과 README에 있다.
- 실제 발송(SMS/LMS)을 도입할 때는 외부 I/O를 DB 트랜잭션 밖으로 빼야 한다(INT-I1). 이 경우에도 해법은 서비스 분리가 아니라 **같은 앱 안의 발송 Outbox 테이블과 백그라운드 워커**다.

## 다시 검토할 조건

아래 중 하나가 **측정된 사실**로 확인될 때 다시 비교한다.

- 여러 학원(멀티 테넌트)으로 확장해 특정 기능의 부하가 측정되었다.
- 개발 인원이 늘어 모듈별 배포 충돌이 반복된다.
- 한 기능만 다른 확장·가용성 요구를 보인다(예: 대량 발송).

그때도 먼저 모듈 경계를 따라 프로세스 하나를 떼어 내는 방식을 비교하고(그 전에 위 Repository 직접 참조를 공용 모듈이나 Service 호출로 옮긴다), 데이터 공유 방식(공유 DB, API, 이벤트)을 별도 ADR로 정한다.
