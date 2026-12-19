# Docker 데이터 디스크 손상과 DB 데이터 소실 — 장애 기록

작성일: 2026-12-19
상태: **복구 완료(데이터 일부는 복구 불가)** · 근본 원인은 **추정**이며 확정하지 못했다(4.3절)
범위: 로컬 개발 환경의 Docker Desktop(WSL2) 데이터 디스크 `docker_data.vhdx`. 운영(Render·Neon)에는 영향이 없다.
환경: Windows 11, Docker Desktop 4.99.0(Engine 29.9.3), PostgreSQL `17.6-alpine`, WSL2. Docker 데이터 위치 `D:\DockerData\DockerDesktopWSL`(사용자 설정). 시각은 별도 표기가 없으면 KST이고, Docker 로그는 UTC를 KST로 환산했다.

## 1. 요약

2026-12-19 저녁 Docker Desktop이 시작되지 않았다. 오류 창에는 `service command exited with code 1`만 나왔다. 원인은 Docker Desktop의 Linux 가상머신 안에서 `/var/lib/docker`를 담은 **ext4 파일시스템이 손상**된 것이었다.

파일시스템은 `e2fsck`로 고쳤지만, **Docker volume 안의 데이터는 복구하지 못했다.** 손상은 가장 이른 시점의 사본(2026-12-18 저녁 상태)에도 이미 있었다. 모든 volume 디렉터리의 inode 테이블이 0으로 비어 있었고, 디스크 전체에서 PostgreSQL 파일(`PG_VERSION`, `pg_control`)이 하나도 발견되지 않았다.

| 항목 | 결과 |
|---|---|
| 파일시스템 | `e2fsck -fy`로 복구, 재검사 오류 0 |
| Docker Desktop | 새 데이터 디스크로 정상 기동 |
| 개발 DB | 2026-11-21 덤프로 복원 후 마이그레이션 `011`(head) 적용. **11-21 이후 변경분은 소실** |
| 테스트 DB | 빈 DB로 재생성(시드로 다시 만들 수 있음) |
| 관측성 실험(PR #31·#32의 스택) | 이미지·volume·**12-18에 끝났다고 알려진 3일차 측정 결과**가 소실. 처음부터 다시 측정해야 한다 |
| 운영, 코드, git | 영향 없음 |

## 2. 영향

| 대상 | 영향 | 복구 가능성 |
|---|---|---|
| 개발 DB `academy_learningops_dev` | 2026-11-21 이후 변경분 소실(약 4주) | 불가. 최신 덤프가 11-21이었다 |
| 테스트 DB `academy_learningops_test` | 데이터 소실 | 시드 스크립트로 재생성 가능 |
| 관측성 스택 volume(Prometheus, Grafana, k6 결과) | 소실 | 스택은 재빌드 가능. **측정 결과는 불가** |
| Docker 이미지·빌드 캐시 | 소실 | 다시 받거나 빌드하면 됨 |
| 다른 프로젝트(PaperMentor) volume 3개 | 소실 | 해당 프로젝트는 폐기되어 복구하지 않기로 함 |
| 저장소 코드·문서·git, 운영 환경 | 없음 | — |

3일차 측정 결과는 계획대로 `docs/experiments/`에 바로 기록하지 않았고 k6 결과가 named volume에만 있었다. 측정을 마쳤다는 사실은 **사용자의 진술**이며, 원본을 잃어 이 문서 작성 시점에는 확인할 수 없다.

## 3. 현상과 타임라인

| 시각 | 사건 |
|---|---|
| 12-18 | 관측성 실험 2일차 스택 병합(PR #32). 이후 3일차 측정을 마쳤다는 것이 사용자 진술. 이때 D: 드라이브(microSD)의 여유 공간은 약 10GB였다 |
| 12-18 21:19 | 이후 확인한 예전 디스크 사본의 마지막 마운트 시각 |
| 12-18 21:31 | 예전 드라이브의 `docker_data.vhdx` 마지막 수정 시각 |
| 12-18 21:48~21:50경 | Docker 로그에서 엔진 `/_ping` 응답 시간 초과, 이벤트 스트림 HTTP 500 반복 |
| 12-19 낮 | 사용자가 D: 드라이브를 USB 휴대용 SSD(약 931GB, NTFS)로 교체하고 데이터를 복사 |
| 12-19 21:13 | Docker Desktop 시작 실패 `service command exited with code 1` |
| 12-19 21:18 | 재시도에서 같은 실패. 같은 시각 Docker 자동 업데이트 설치 프로그램 실행 기록도 있음 |
| 12-19 21:30경 | Docker Desktop이 다시 실행되어 손상된 디스크를 마운트했고 약 660MB를 씀(원본과 백업의 크기 차이로 확인) |

오류 창의 선택지는 `Quit`과 `Reset to factory defaults`였다. **Reset은 모든 컨테이너·이미지·volume을 지우므로 선택하지 않았다.**

## 4. 원인 분석

### 4.1 직접 원인 (확인됨)

가상머신 로그(`log/vm/init.log`)에서 dockerd가 시작에 실패한 이유를 찾았다.

```text
EXT4-fs warning (device sde): ext4_dirblock_csum_verify: inode #284: comm dockerd:
    No space for directory leaf checksum. Please run e2fsck -D.
failed to start daemon: readdirnames /var/lib/docker/runtimes: readdirent runtimes: bad message
containerd: failed to load plugin ... error="invalid database"
```

`bad message`는 ext4 메타데이터 체크섬 불일치(`EBADMSG`)다. 읽기 전용 검사(`e2fsck -fn`)에서 손상 대상은 다음과 같았다.

- containerd·buildkit·Docker의 메타데이터 DB(`meta.db`, `cache.db`, `history_c8d.db`, `identity-cache.db`, `local-kv.db`)
- 이미지 레이어 디렉터리와 확장 속성 블록, HTREE 디렉터리 인덱스 다수

### 4.2 데이터 소실의 직접 원인 (확인됨)

수복 후에도 volume은 복구되지 않았다. 확인한 근거는 다음과 같다.

- `/data/docker/volumes`의 목록에는 volume 이름 9개가 남아 있었지만, 각 volume 디렉터리의 inode는 `Ext2 inode is not a directory`였다.
- 디스크 inode 테이블의 **원시 바이트를 직접 읽었더니 해당 inode 영역이 실제로 0**이었다(도구의 표시 문제가 아님).
- 예전 드라이브 사본의 헤더에는 사용 중인 inode가 약 254,000개로 기록돼 있었는데, 12-19 원본을 `e2fsck -fy`로 고친 뒤에는 6,072개만 남았다. 기록상 있던 파일 대부분이 실제로는 비어 있었다는 뜻이다.
- `lost+found`(5,765개 항목, 디렉터리 718개)를 포함해 디스크 전체에서 `PG_VERSION`, `pg_control`, `pg_filenode.map`을 찾지 못했다.
- **예전 드라이브에서 복사한 가장 이른 시점의 사본(12-18 21:19 상태)에서도 같은 상태**였다. 따라서 12-19의 드라이브 교체, 복사, 재시작, 복구 작업이 손상을 만든 것이 아니다.

### 4.3 근본 원인 (추정, 미확정)

**가설: 예전 D: 드라이브의 공간 부족.** `docker_data.vhdx`는 쓰는 만큼 늘어나는 동적 파일이다. 호스트 디스크가 가득 차면 가상 디스크 안에서 쓰기가 실패하거나 유실되고, 이때 ext4 메타데이터(inode 테이블, 체크섬)가 어긋날 수 있다. 정황은 다음과 같다.

- 12-18 당시 D:의 여유 공간이 약 10GB뿐이었다(사용자 진술).
- 손상된 첫 징후가 그날 밤 엔진 응답 없음(12-18 21:48경)이다.
- 손상이 메타데이터 쓰기 유실과 일치하는 형태다(inode 테이블이 0, 체크섬 불일치).

**확정하지 못한 이유.** 12-18 당시의 Windows 디스크 사용량과 쓰기 오류 로그를 남기지 않았다. 다음 대안은 배제하지 못했다.

- 예전 microSD 자체의 불량이나 USB 연결 불안정에 의한 쓰기 유실
- Docker Desktop 또는 WSL의 종료 중 비정상 종료
- 12-18 밤 자동 업데이트와 엔진 재시작이 겹친 경합

### 4.4 초기에 세웠다가 기각한 가설

| 가설 | 기각한 근거 |
|---|---|
| 새 USB SSD의 연결 끊김·절전이 원인 | 새 드라이브는 NTFS·Healthy·Online이고 대용량 복사가 오류 없이 끝났다. 손상은 새 드라이브로 옮기기 전의 사본에서도 같았다 |
| 12-19 21:30의 Docker 재시작이 손상을 만듦 | 재시작은 이미 손상된 디스크에 약 660MB를 썼을 뿐이다. 가장 이른 사본이 같은 상태였다 |
| 자동 업데이트 설치가 원인 | 업데이트 시각이 실패 직후이고, 손상은 그보다 하루 전 사본에도 있었다 |

### 4.5 피해를 키운 조건 (원인과 구분)

- 개발 DB 덤프가 11-21 이후 없었다. 정기 백업이 없었다.
- 개발·테스트 DB, 실험 결과가 모두 한 개의 `docker_data.vhdx` 안에만 있었다(단일 장애점).
- 실험 결과를 k6 결과 volume에만 남기고 저장소 문서에 즉시 옮기지 않았다.
- 데이터 드라이브의 여유 공간을 점검하는 절차가 없었다.

## 5. 해결 과정

원칙: 원본을 고치기 전에 백업을 만들고, 읽기 전용 검사로 손상 범위를 먼저 확인한 뒤 수정한다. Factory Reset과 `docker volume` 삭제는 하지 않았다.

### 5.1 진단과 보호

1. 오류 창에서 `Quit`만 선택했다(`Reset to factory defaults` 금지).
2. `wsl --shutdown`으로 WSL을 정지했다. 디스크 파일의 잠금이 없는 것을 확인했다.
3. 원본 `docker_data.vhdx`(17.6GB)와 `ext4.vhdx`를 같은 드라이브의 별도 폴더에 복사하고 SHA256 해시가 일치하는지 확인했다.
4. `wsl --mount --vhd <파일> --bare`로 디스크를 마운트하지 않은 장치로 Ubuntu에 붙였다(관리자 권한 필요).
5. 일련번호로 Docker 디스크(1T, ext4)를 식별했다. 같은 크기의 Ubuntu 자체 디스크(`/mnt/wslg/distro`)와 구별하기 위해서다.
6. `e2fsck -fn`(읽기 전용)으로 손상 범위를 확인하고, `debugfs -c`와 `ncheck`로 손상 inode를 경로에 대응시켰다.

### 5.2 수정과 중요한 발견

1. Docker Desktop이 12-19 21:30경 다시 실행되어 원본이 변했다는 것을 파일 크기 차이로 알아챘다. 그 시점의 상태를 **두 번째 백업**으로 만들었다(해시 일치 확인).
2. 장치 연결이 중간에 사라져 명령이 실패하는 문제가 있었다. 이유는 `wsl -d Ubuntu -- <명령>`이 끝날 때마다 WSL 가상머신이 유휴 종료되고, 이때 `--mount`로 붙인 디스크도 분리되기 때문이었다. Ubuntu 셸을 열어 둔 채 명령을 실행해 해결했다.
3. `e2fsck -fy`로 수정했다. 종료 코드 1(수정됨)이고, 재검사는 종료 코드 0(오류 없음)이었다.
4. 수정 후 volume을 확인했지만 inode가 비어 있었다. 위 4.2절의 근거를 순서대로 확인했다.

### 5.3 예전 드라이브 사본으로 확인

사용자가 교체한 예전 microSD가 아직 있다는 것을 알려 주었다.

1. 예전 드라이브의 `docker_data.vhdx`(16.4GB)를 새 드라이브의 별도 폴더로 복사했다. 원본은 읽기만 했고 복사본과 해시가 일치했으며 원본의 수정 시각도 그대로였다.
2. 저널을 재생(`e2fsck -y -E journal_only`)한 뒤 volume을 확인했다. 같은 상태였고, inode 테이블 원시 바이트도 0이었다.
3. 결론: **데이터는 12-18 21:19 이전에 이미 사라져 있었고, 어느 사본에서도 복구할 수 없다.**

### 5.4 재구축

사용자 승인을 받고 진행했다.

1. 손상된 `docker_data.vhdx`는 지우지 않고 이름을 `docker_data.corrupted-20261219.vhdx`로 바꿨다. Docker Desktop이 새 데이터 디스크를 만들며 정상 기동했다.
2. `compose.postgres-test.yml`로 개발(55431)·테스트(55432) 컨테이너를 새로 만들었다. 비밀번호는 임의로 생성해 컨테이너에만 넣고 출력하지 않았다. 두 컨테이너 모두 healthy.
3. `pg_restore --list`로 덤프(PostgreSQL 17.6 custom 형식, 11-21 12:12 UTC)를 확인하고 개발 DB에 복원했다.
4. 마이그레이션 적용 전에 복원 직후 상태를 `data/backups/`에 새 덤프로 남겼다(AGENTS.md 4절).
5. `scripts/migrate-dev-db.ps1`로 `010_drop_legacy_import_tables → 011_staff_deleted_status`를 적용했다.

### 5.5 정리

데이터가 없는 것으로 확인된 백업 3개와 손상 디스크 파일 1개, 합계 약 70.7GB를 정확한 경로를 지정해 삭제했다. 현재 Docker가 쓰는 두 파일은 건드리지 않았다. 삭제 후 D: 여유는 약 888GB, Docker와 두 DB는 정상이다. 예전 드라이브(E:)는 수정하지 않았다.

## 6. 검증

| 확인 항목 | 결과 |
|---|---|
| 수정 후 파일시스템 검사 | `e2fsck -fn` 종료 코드 0 |
| Docker Desktop 기동 | 엔진 정상(새 디스크) |
| 컨테이너 상태 | 개발·테스트 모두 healthy, 각각 `127.0.0.1:55431`, `:55432` |
| 개발 DB 복원 | 테이블 21개, 직원 3·반 2·학생 5·수업 5·알림 3(건수만 확인, 내용은 읽지 않음) |
| 마이그레이션 | `alembic current` = `011_staff_deleted_status (head)` |
| 앱 요구 조건 | 활성 관리자 1명 |
| 백업 파일 Git 제외 | `data/backups/`가 `.gitignore`에 있음을 확인 |

**확인하지 못한 것.** 복원한 개발 DB에 앱(`start-fastapi.ps1`)을 실제로 띄워 보지는 않았다. DB 연결과 head 버전 확인까지만 했다.

## 7. 재발 방지

같은 날(2026-12-19) 아래 표의 일부를 저장소에 바로 적용했다. 적용한 항목은 스크립트·문서 파일로 확인할 수 있고, 나머지는 사용자 PC 설정이나 습관에 달려 있어 코드로 강제할 수 없다.

| 대응 | 막는 문제 | 상태 |
|---|---|---|
| Docker 데이터 드라이브의 여유 공간을 점검한다(경고 100GB, 위험 30GB 미만) | 4.3절의 가장 유력한 가설 | **적용됨** — `scripts/check-dev-environment.ps1`, `start-fastapi.ps1`이 시작할 때 경고만 출력(`-WarnOnly`). 강제 차단은 아님 |
| 개발 DB를 `pg_dump`해 `data/backups/`에 남기고, 파일 해시와 `pg_restore --list`로 검증한다. 실패하면 파일을 지운다 | 4.5절 백업 공백 | **적용됨** — `scripts/backup-dev-db.ps1`(자동 덤프는 최근 8개만 보관). 주 1회 실행은 사람의 몫이며, 점검 스크립트가 덤프가 7일보다 오래되면 경고 |
| 마이그레이션 전 백업을 사람이 기억하는 대신 자동으로 만든다 | 백업 누락 | **적용됨** — `scripts/migrate-dev-db.ps1`이 `before_migration` 덤프를 먼저 만들고, 실패하면 마이그레이션을 하지 않음 |
| 실험 결과는 volume에만 두지 말고 측정 직후 호스트에 복사해 기록한다 | 측정 결과 소실 | **적용됨** — `observability/export-k6-results.ps1`, `docs/experiments/observability-results.md`, `observability/README.md` 기록 절. 실제 k6 결과로 돌려 본 적은 없음(측정 재실행 시 확인) |
| 위 규칙을 개발 가이드에 적는다 | 지식이 개인에게만 있음 | **적용됨** — `docs/DEVELOPMENT_GUIDE.md` |
| 드라이브를 교체하거나 분리하기 전에 Docker Desktop을 종료한다 | 사용 중 디스크 분리로 인한 손상 | 개발 가이드에 규칙만 추가. 강제 수단 없음 |
| 중요한 volume은 주기적으로 `docker run --rm -v ...`로 tar 백업한다 | 단일 vhdx 의존 | 미적용 — 개발 DB는 덤프로 대체. 관측 volume은 내보내기 스크립트로 대체 |
| 새 SSD가 USB 연결임을 감안해 USB 선택적 절전을 끈다 | 연결 불안정 가능성(4.4절에서 기각했지만 배제 못한 대안) | 미적용 — Windows 설정이라 저장소에서 다룰 수 없음 |

**적용 검증.** 점검 스크립트의 OK·WARN·CRITICAL 출력과 종료 코드, 백업 스크립트의 검증·라벨 거부·보관 개수 정리, 마이그레이션 직전 자동 백업, 내보내기 스크립트의 오류 처리와 기존 volume 복사를 실제로 실행해 확인했다. 점검 스크립트가 `start-fastapi.ps1`에서 호출되는 것도 확인했지만, 서버를 띄워 보지는 않았다.

## 8. 교훈

- 손상이 의심되면 **수리 전에 백업을 만들고 해시로 검증**한다. 이번에는 Docker가 재실행되어 원본이 바뀐 것을 크기 차이로 알아챘고, 그 시점의 상태를 따로 보존했다.
- 수리 도구는 **읽기 전용 검사로 손상 범위를 먼저 파악**한 뒤 쓰기 모드로 간다. 파일시스템이 복구돼도 안의 데이터가 살아 있다는 뜻은 아니다. 이번에는 구조는 고쳐졌지만 데이터는 이미 없었다.
- 도구가 보여 주는 값을 의심하면 **원시 바이트로 확인**한다. "비어 있다"는 결론은 inode 테이블의 실제 바이트를 읽고 나서 내렸다.
- 원인은 **가설과 확인된 사실을 구분해 적는다.** 처음 세운 "USB SSD 문제" 가설은 사용자의 정정과 근거 확인으로 기각됐다.
- 이중 안전장치(Docker volume + 덤프 + 문서)가 없으면 한 파일의 손상이 개발 DB와 실험 결과를 함께 잃게 한다.
- `Reset to factory defaults` 같은 파괴적 선택지는 오류 창에 기본으로 보인다. 데이터가 걸려 있으면 먼저 `Quit`하고 원인을 읽는다.

## 9. 한계

- 근본 원인은 추정이며, 12-18 당시의 호스트 디스크 사용량과 쓰기 오류 기록이 없어 확정할 수 없다.
- 3일차 측정이 완료됐다는 점은 사용자 진술이다. 결과 원본을 잃어 확인하지 못했다.
- 사용한 시각 중 일부(WSL 내부의 마운트 시각)는 시간대 표기가 호스트와 같다고 보고 읽었다.
- 복원한 개발 DB의 데이터 내용은 읽지 않고 테이블별 건수만 확인했다.

## 10. 관련 문서

- [Docker Desktop 장애 원인 분석](DOCKER_TROUBLESHOOTING.md) — 2026-11-10, Unix socket 자리의 손상된 Reparse Point
- [Docker Desktop 안전 복구 보고서](docker-desktop-safe-recovery.md) — 2026-11-15, 같은 유형의 시작 실패 재발
- [관측성 용량 실험 계획](../experiments/observability-capacity-plan.md) · [실행 방법](../../observability/README.md) — 3일차 측정은 이 사건 이후 처음부터 다시 한다
- [AGENTS.md](../../AGENTS.md) 4절 — 개발 DB 마이그레이션 전 백업, Docker 컨테이너·볼륨 보존 규칙
