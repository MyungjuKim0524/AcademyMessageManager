# 개발 DB 백업·복원 런북

상태: 2026-12-22 리허설 완료(공식 3회 모두 통과, 부정 대조 2건 모두 의도대로 실패) · 대상: **로컬 개발 DB만**
관련: [계획서](../plans/restore-drill-plan.md) · [Docker 데이터 디스크 손상 기록](../troubleshooting/docker-data-disk-corruption-2026-12.md) · [ADR A17](../plans/v2.1-v3.0/03_ARCHITECTURE_ADR.md) · [개발 가이드 3절](../DEVELOPMENT_GUIDE.md#3-로컬-db와-실행)

2026-12-19 디스크 손상 때 개발 DB를 덤프로 되살렸지만, 그전까지 덤프가 **실제로 복원되는지**는 확인한 적이 없었다. 덤프와 Docker 데이터도 같은 USB SSD에 있었다. 이 런북은 그 두 빈틈을 닫은 절차와 결과를 적는다.

## 1. 백업 위치

| 위치 | 디스크 | 만드는 방법 | 내용 |
|---|---|---|---|
| `data/backups/` (Git 제외) | D: (USB SSD, Docker 데이터와 같은 디스크) | `backup-dev-db.ps1`이 자동 | 덤프 + manifest |
| `%LOCALAPPDATA%\AcademyLearningOps\backups` | C: (내장 디스크) | `backup-dev-db.ps1`이 자동 복사하고 SHA-256 비교 | 덤프 + manifest |
| 구글 드라이브 | 클라우드 | **사람이 수동 업로드** | 덤프 + manifest(+ 선택: `SHA256SUMS.txt`) |

- 개발 DB에는 가상 데이터만 있다(2026-12-21 사용자 확인). 그래서 덤프를 클라우드에 올려도 된다. `.dev-data/`와 `.env*`는 **올리지 않는다**.
- C: 사본은 KB 단위라 C: 공간 규칙의 예외로 허용했다(2026-12-21 사용자 승인, [AGENTS.md](../../AGENTS.md) 5절).
- 사본 복사가 실패해도 백업 자체는 실패로 처리하지 않고 경고만 낸다. Migration 전 자동 백업이 막히지 않게 하려는 것이다. 사본 누락은 `check-dev-environment.ps1`이 `WARN`으로 알려 준다.
- `auto` 덤프는 두 위치 모두 최근 8개만 남기고, 지울 때 짝인 manifest도 함께 지운다. 다른 라벨(`before_migration`, `drill` 등)은 지우지 않는다.

**manifest**(`<덤프>.manifest.json`)는 백업 직후 개발 DB에서 측정한 내용 지문이다. 담는 값은 Alembic 버전, 테이블별 행 수, 제약 종류별 개수, 확장 목록, 덤프의 SHA-256과 크기다. 이름과 개수만 있고 행 내용은 없다. 측정 SQL(`scripts/db-fingerprint.sql`)과 파서(`scripts/db-fingerprint-lib.ps1`)는 백업과 복원 검사가 함께 쓴다. 그래서 두 쪽의 측정 방식이 갈라지지 않는다. manifest를 만들지 못하면 백업 전체를 실패로 처리하고 덤프를 지운다.

## 2. 명령

```powershell
. .\scripts\use-d-drive-dev-env.ps1
.\scripts\check-dev-environment.ps1 -WarnOnly   # 디스크 여유, 최신 덤프 나이(7일), C: 사본 유무
.\scripts\backup-dev-db.ps1                     # auto 덤프 + manifest + C: 사본(개발 DB 컨테이너가 실행 중이어야 함)
.\scripts\backup-dev-db.ps1 -Label drill        # 회전되지 않는 라벨로 백업
.\scripts\restore-drill.ps1                     # C: 사본의 가장 최신 덤프를 일회용 컨테이너에 복원하고 검사
.\scripts\restore-drill.ps1 -DumpPath <덤프> [-ManifestPath <manifest>] [-ReportPath <json>]
```

`restore-drill.ps1`이 하는 일은 아래와 같다.

1. 덤프 파일을 확인한다(있는지, `.dump` 확장자인지, 0바이트가 아닌지). 이어서 `.venv`와 로컬 `postgres:17.6-alpine` 이미지를 확인한다. 하나라도 없으면 **Docker를 건드리기 전에** 종료 코드 2로 멈춘다. 이미지를 받아오지(pull) 않는다.
2. 일회용 컨테이너 `academy-restore-drill-<시각>`을 띄운다. 이 컨테이너는 포트를 열지 않고(`--rm`, 데이터는 `--tmpfs`), 비밀번호를 실행마다 무작위로 만들어 컨테이너 환경변수로만 넘긴다. 그다음 덤프를 넣어 `pg_restore --exit-on-error`로 복원한다.
3. 아래 P1~P6을 검사하고, 끝나면 `docker stop`만 한다(`--rm`이 컨테이너를 지운다). 개발·테스트 컨테이너와 볼륨에는 읽기 전용 조회만 한다.
4. 결과 표와 측정값을 출력하고 JSON 리포트를 쓴다. 기본 위치는 `data/backups/restore-drill/`(Git 제외)다. 리포트에는 파일명만 적고, 절대 경로나 비밀번호는 적지 않는다.

## 3. 확인 항목과 종료 코드

| ID | 통과 기준 |
|---|---|
| P1 | 복원한 DB의 `alembic_version`이 manifest와 같다. 저장소 head와의 관계는 `AT_HEAD`/`BEHIND`로 기록만 한다 |
| P2 | `public` 테이블(`alembic_version` 제외) 이름 집합이 `backend/app/db/schema.py`의 `EXPECTED_TABLES`와 같다(20개) |
| P3 | 테이블별 행 수가 manifest와 **모두** 같다 |
| P4 | 제약 종류별 개수와 확장 목록이 manifest와 같고, `btree_gist`가 있다 |
| P5 | 복원한 파일의 SHA-256이 컨테이너 안 사본, manifest와 같다 |
| P6 | 리허설 전후에 개발·테스트 컨테이너(ID·상태·시작 시각), 볼륨 목록, 다른 컨테이너 목록이 같고, 일회용 컨테이너가 남지 않는다 |

| 종료 코드 | 결과 | 뜻 |
|---|---|---|
| 0 | `PASS` | P1~P6 모두 통과 |
| 1 | `FAIL` | 복원 오류 또는 검사 하나 이상 실패 |
| 2 | 전제 조건 오류 | 복원을 시도하지 않음 |
| 3 | `INCOMPLETE` | 복원은 됐고 실패한 검사도 없지만, manifest가 없거나 읽을 수 없어 P1·P3·P4를 비교하지 못함. **통과가 아니다** |

## 4. 2026-12-22 리허설 결과

개발 DB 컨테이너를 켜고 `backup-dev-db.ps1 -Label drill`로 새 덤프(107,498 B)와 manifest를 만들었다. D:와 C: 사본의 해시가 같음을 확인했고, 표본 테이블 4개의 `count(*)`가 manifest 행 수와 같음을 따로 확인했다. 복원에는 **C: 사본**을 썼다. AC 전원에 연결했고 다른 테스트는 돌리지 않았다.

| 회차 | 결과 | `pg_restore` | 전체 |
|---|---|---|---|
| 1 | PASS (P1~P6) | 0.401초 | 8.072초 |
| 2 | PASS | 0.452초 | 7.471초 |
| 3 | PASS | 0.551초 | 7.438초 |
| **중앙값 (범위)** | 3/3 | **0.452초 (0.401~0.551)** | **7.471초 (7.438~8.072)** |

복원된 DB는 테이블 21개(앱 테이블 20개와 `alembic_version`)였다. 제약은 PK 21·FK 29·UNIQUE 13·CHECK 36·EXCLUDE 1개, 확장은 `btree_gist`와 `plpgsql`이었고, Alembic 버전은 `011_staff_deleted_status`(저장소 head)였다. 전체 시간의 대부분은 컨테이너 초기화이고 복원 자체는 1초 미만이다.

**부정 대조.** 스크립트가 검사를 건너뛰고 통과를 내는 결함(fail-open)이 없는지 확인했다([phase11_0 사례](../reviews/phase11_0_test_guard_fix.md)). 원본은 바꾸지 않고 복사본만 변조했다.

| 확인 | 입력 | 결과 |
|---|---|---|
| N1 | 덤프 끝 4,096 B를 잘라 낸 복사본 + 원래 manifest | `FAIL`, 종료 1. P1~P4는 `pg_restore: could not read from input file: end of file`, P5는 해시 불일치 |
| N2 | 원래 덤프 + `audit_log` 행 수를 49→48로 바꾼 manifest 복사본 | `FAIL`, 종료 1. P3만 `table audit_log: expected 48, actual 49` |
| N3 | manifest가 없는 12-19 덤프 | `INCOMPLETE`, 종료 3. P1·P3·P4 `NOT_COMPARED`, P2·P5·P6 통과 |
| 전제 조건 | 없는 파일, 0바이트, 확장자 틀림, 사본 폴더 없음 | 4건 모두 종료 2. Docker 호출 전 |

**회전 시험.** 임시 사본 폴더에 가짜 `auto` 덤프 9쌍과 다른 라벨 1개를 넣고 백업했다. 그 결과 `auto` 10개 중 오래된 2개만 manifest와 함께 지워졌고, 다른 라벨과 원본 폴더 파일은 그대로였다.

**최대 손실 범위(RPO)는 측정값이 아니라 정책이다.** 백업을 7일 넘게 하지 않으면 `check-dev-environment.ps1`이 경고한다. 그래서 주 1회 백업을 지키면 최대 7일이다.

## 5. 실패 시 대응

| 증상 | 할 일 |
|---|---|
| 종료 2 | 출력된 전제 조건(파일, `.venv`, Docker 실행, 이미지)을 고친다. 이미지가 없으면 사용자 승인 후에만 받는다 |
| P5 실패 | 사본이나 원본이 손상된 것이다. 다른 위치(D:, C:, 구글 드라이브)의 같은 이름 파일을 SHA-256으로 비교하고, 맞는 사본으로 다시 실행한다 |
| P1~P4가 `pg_restore` 오류로 실패 | 덤프가 손상됐거나 PostgreSQL 버전이 바뀐 것이다. 다른 위치의 사본을 시도하고, 그래도 실패하면 가장 최근의 통과한 덤프를 기준으로 삼는다 |
| P3만 실패 | 백업과 manifest 측정 사이에 앱이 쓴 경우일 수 있다(6절 한계). 앱을 끄고 새로 백업한 뒤 다시 실행한다. 재현되면 덤프 내용이 다른 것이므로 원인을 찾는다 |
| P2 실패 | 덤프가 저장소 head와 다른 스키마다. P1의 `BEHIND` 여부를 보고, 오래된 덤프면 복원 후 `migrate-dev-db.ps1`로 올려야 한다 |
| P6 실패 | 개발·테스트 컨테이너나 볼륨이 바뀌었다. 바로 멈추고 사용자에게 알린다. 다른 세션이 Docker를 쓰고 있었는지 먼저 확인한다 |
| `INCOMPLETE` | manifest가 있는 덤프로 다시 실행한다. 통과로 기록하지 않는다 |
| 일회용 컨테이너가 남음 | 스크립트가 이름과 `docker stop` 명령을 출력한다. 그 컨테이너만 멈춘다 |

**실제로 개발 DB를 되살려야 할 때.** 이 리허설은 덤프가 빈 DB에 복원되고 내용이 같다는 것을 확인한다. 개발 DB 컨테이너를 실제로 바꾸는 복구는 다시 리허설하지 않았다. 2026-12-19에 한 번 한 절차(컨테이너 재생성 → `pg_restore` → 복원 직후 백업 → `migrate-dev-db.ps1`)는 [장애 기록 5.4절](../troubleshooting/docker-data-disk-corruption-2026-12.md#54-재구축)에 있다. 기존 컨테이너·볼륨을 지우거나 초기화하는 일은 사용자 승인 없이 하지 않는다([AGENTS.md](../../AGENTS.md) 4절).

## 6. 다시 실행할 시점

매번 하는 백업은 이미 `pg_restore --list` 읽힘 검사와 manifest 생성을 자동으로 한다. 복원 리허설은 복원 가능성이 깨질 수 있는 변경이 있을 때만 `restore-drill.ps1`로 다시 돌린다.

- Alembic Migration을 추가했을 때
- PostgreSQL 이미지(`postgres:17.6-alpine`)나 Docker Desktop을 바꿨을 때
- `backup-dev-db.ps1`, `restore-drill.ps1`, `db-fingerprint.*`를 고쳤을 때
- 포트폴리오를 제출하기 직전

정기 일정은 두지 않는다(Windows 작업 스케줄러 등 자동 실행은 범위 밖).

## 7. 한계

- **운영 DB(Neon)는 검증하지 않았다.** Neon의 백업·복원 기능은 이 리허설의 범위가 아니다.
- 대상은 개발 DB 한 개와 가상 데이터(약 100 KB), 로컬 PC 한 대다. 큰 데이터의 복원 시간을 말해 주지 않는다.
- manifest는 `pg_dump`와 다른 트랜잭션에서 측정한다. 그 사이 앱이 쓰면 덤프는 정상이어도 P3이 실패할 수 있다. 통과로 잘못 나오는 방향이 아니라, 거짓 실패 쪽으로 어긋난다. 개발 DB는 단일 사용자라서 백업 중에는 앱을 쓰지 않는다고 가정한다.
- 원본 폴더(`data/backups/`)의 회전은 실제 덤프를 지우므로 실측하지 않았다. 사본 폴더와 같은 코드다.
- 구글 드라이브 사본은 사람이 올리므로 최신이라는 보장이 없다.
- 행 수와 제약 개수가 같다고 모든 값이 같다는 뜻은 아니다. 다만 덤프 해시(P5)가 같으므로, 같은 덤프에서 복원했다는 것은 확인된다.
