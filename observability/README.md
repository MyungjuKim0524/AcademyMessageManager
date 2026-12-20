# 관측성 용량 실험 — 실행 방법

계획·가설·판정 기준은 [observability-capacity-plan.md](../docs/experiments/observability-capacity-plan.md)에 있다. 이 문서는 **어떻게 돌리는지**만 적는다. 로컬 합성 부하 측정이며 운영 성능이 아니다. 운영(Render·Neon)에는 아무것도 배포하지 않는다.

## 구성

| 파일 | 역할 |
|---|---|
| `../compose.observability.yml` | Prometheus, Grafana, k6(요청할 때만 실행) |
| `Dockerfile.{prometheus,grafana,k6}` | 설정·스크립트를 이미지에 복사한다(아래 "바인드 마운트를 쓰지 않는 이유") |
| `prometheus.yml` | `host.docker.internal:8000/metrics`를 5초마다 수집 |
| `grafana/provisioning/**`, `grafana/dashboards/academy-capacity.json` | 데이터소스와 대시보드 1장(패널 7개) |
| `k6/lib.js` | 로그인 1회·세션 재사용, 출결 저장(읽고 → 버전 붙여 저장), 공통 요약 |
| `k6/s1-baseline.js` · `s2-upload-mix.js` · `s3-db-outage.js` | 시나리오 S1·S2·S3 |
| `k6/prepare-benchmark-classes.js` | S2 준비: 벤치마크 반 5개 등록(반복 실행 안전) |
| `with-test-db.ps1` | 격리 테스트 DB(55432) 대상으로 API·시드를 실행 |
| `run-s3.ps1` | S3: k6를 켜고 2분 뒤 테스트 DB를 멈췄다가 1분 뒤 다시 켠다 |

## 준비 (현재 셸에만 적용)

```powershell
. .\scripts\use-d-drive-dev-env.ps1
$env:ACADEMY_TEST_DB_PASSWORD = '<격리 테스트 DB 비밀번호>'   # run-postgres-integration.ps1과 같은 값
$env:ACADEMY_E2E_PASSWORD     = '<12자 이상, 가상 계정용>'
docker start academy-learningops-postgres-test               # 이미 떠 있으면 생략
```

비밀값은 셸 환경변수로만 다룬다. 파일에 쓰지 않는다.

`with-test-db.ps1`은 컨테이너가 **격리 테스트 DB**(라벨 `isolated-test`, `127.0.0.1:55432`)가 맞는지 확인하고, 아니면 멈춘다. 개발 DB(55431)는 쓰지 않는다. 실험 중에는 다른 에이전트가 55432를 쓰지 않아야 한다.

## 측정 전 점검 (2026-12-19 장애 이후)

1시간 가까이 사람이 지켜보지 않고 도는 실행이라, 시작 전에 아래를 확인한다([장애 기록](../docs/troubleshooting/docker-data-disk-corruption-2026-12.md) 4.3절).

- 예전 microSD 리더(`SMI USB DISK`, E:)를 분리했다.
- USB 선택적 절전을 껐다([개발 가이드 2절](../docs/DEVELOPMENT_GUIDE.md)).
- `.\scripts\check-dev-environment.ps1`이 OK이다(Docker 드라이브 여유 공간).
- 측정 중 PC가 절전에 들어가지 않는다(`powercfg /change standby-timeout-ac 0`, 끝나면 원래 값으로 되돌린다).
- **노트북은 충전기를 연결하고 충전량이 50% 이상이다.** 2026-12-20 재측정에서 충전기 없이 시작해 배터리 위험 수준으로 PC가 절전에 들어갔고, 그 구간이 무효가 됐다. 위 절전 시간 설정은 AC 기준이라 배터리 방전에는 소용없다. 6회 드라이버는 시작 전·실행마다 이를 확인하고, 아니면 멈춘다(실행 도중은 끊을 수 없다). 측정 중에도 `host-cpu.tsv`의 `batStatus`(1=방전, 2=AC)를 본다.

## 순서

```powershell
# 1) 시드 — 테스트 DB의 모든 테이블을 TRUNCATE하고 가상 데이터를 넣는다
.\observability\with-test-db.ps1 -Task seed-e2e

# 2) API (터미널 A, 계속 켜 둔다) — 워커 1개, ACADEMY_METRICS_ENABLED=1
.\observability\with-test-db.ps1 -Task api

# 3) 터미널 B: 관측 스택
$env:LOAD_EMAIL = 'e2e-admin@example.invalid'
$env:LOAD_PASSWORD = $env:ACADEMY_E2E_PASSWORD
docker compose -f compose.observability.yml up -d --build
#    Grafana    http://127.0.0.1:3000   (로그인 없음, 127.0.0.1만)
#    Prometheus http://127.0.0.1:9090   (Status → Targets에서 academy-api가 UP인지 확인)

# 4) 벤치마크 데이터 — 모든 시나리오 전에 한 번. 같은 조건에서 비교하려면 S1·S3 전에도 넣는다
docker compose -f compose.observability.yml --profile k6 run --rm --build k6 run /scripts/prepare-benchmark-classes.js
.\observability\with-test-db.ps1 -Task seed-benchmark
.\observability\with-test-db.ps1 -Task check-benchmark

# 5) 시나리오 (각각 최소 2회, 평균내지 않고 둘 다 기록)
docker compose -f compose.observability.yml --profile k6 run --rm --build k6 run /scripts/s1-baseline.js    # 약 10분
docker compose -f compose.observability.yml --profile k6 run --rm --build k6 run /scripts/s2-upload-mix.js  # 약 5분
.\observability\run-s3.ps1                                                                                   # 약 5분
```

스모크 실행(짧게 확인): `... run -e LEVELS=1,3 -e STEP_SECONDS=15 /scripts/s1-baseline.js`

스크립트나 대시보드를 고쳤으면 `--build`(위 명령에 이미 포함)로 이미지를 다시 만든다. `docker compose up -d --build`는 Grafana 대시보드를 반영한다.

## 시나리오가 하는 일

- **S1** VU 1→5→10→20→40, 단계마다 120초(`STEP_SECONDS`, `LEVELS`로 조절). 조회 70% · 출결 저장 30%. 반복 사이 0.3초 쉰다(`THINK_MS`). "VU n"은 사람 n명이 아니라 동시에 처리 중인 요청 약 n개다.
- **S2** 10 VU의 S1 작업이 5분 동안 계속되고, 1~4분 구간에 업로드 VU 3명이 미리보기 → 확정을 반복한다. 같은 실행 안에서 업로드 전·중·후를 비교한다. 벤치마크 데이터가 없으면 미리보기가 막혀 확정은 실행되지 않고 `upload_preview_blocked`만 오른다.
- **S3** 5 VU, 5분. `run-s3.ps1`이 시작 후 약 2분에 `docker stop academy-learningops-postgres-test`, 1분 뒤 `docker start`를 실행하고 UTC 시각을 출력한다. 이 시각을 대시보드·`request_complete` 로그와 맞춰 본다. 컨테이너와 볼륨은 지우지 않는다.

k6는 로그인을 한 번만 한다(IP당 20회 로그인 제한에 걸리지 않게). 출결 저장은 다른 VU와 겹치면 `409 VERSION_CONFLICT`가 날 수 있고, 이는 낙관적 잠금이 동작한 것이라 `attendance_version_conflicts`로 따로 세며 k6의 `http_req_failed`에서는 제외한다. 따라서 요약의 `failed`는 5xx·기타 4xx·네트워크 오류만 뜻한다. 대시보드의 5xx 비율에는 원래 409가 들어가지 않는다.

## 스모크 실행 결과 (2026-12-18, 판정 근거가 아니다)

스크립트가 끝까지 도는지만 본 짧은 실행이다. 계획서 8절 표에 쓰지 않는다.

- S1 (VU 1·5, 30초씩): 367건 전부 2xx, 출결 저장 154건 충돌 없음, 풀 최대 5.
- S2 (100초): 업로드 미리보기 14·확정 16건 모두 200, 풀 최대 10(한도). 출결 저장 409가 59건 났다(VU 10이 반 7개를 나눠 씀).
- S3 (정지 40초 후 30초간): 정지 약 10초 뒤 503이 나오기 시작했고, 503은 DB 재시작 후에도 PostgreSQL이 healthy가 될 때까지(약 25초) 이어졌다가 멈췄다. `DATABASE_UNAVAILABLE`만 오르고 `academy_db_pool_timeouts_total`은 0이어서 "DB 장애"와 "풀 포화"가 지표로 구분된다.

## 기록

- **실행이 끝날 때마다 바로** 기록한다. 12-18 3일차 측정 중 PC가 멈춘 뒤 Docker 데이터 디스크가 손상되어 Prometheus 지표를 잃었고, k6 로그는 임시 폴더에 우연히 남았다([장애 기록](../docs/troubleshooting/docker-data-disk-corruption-2026-12.md)).
  1. 실행마다 터미널에 한 줄 요약이 나오고, k6 전체 요약 JSON은 named volume `academy_observability_k6_results`에 쌓인다. 끝나자마자 호스트로 복사한다.
     ```powershell
     .\observability\export-k6-results.ps1     # → .dev-data\k6-results\<시각>\ (Git 제외)
     ```
  2. [docs/experiments/observability-results.md](../docs/experiments/observability-results.md)의 표에 그 실행의 행을 추가한다.
- 계획서 8절 표(RPS·p50·p95·p99·5xx·풀 최대·풀 타임아웃)는 **대시보드 값**으로 채우고, k6 요약은 교차 확인용이다.
- 시나리오마다 두 번 적는다: 로그만 보고 내린 판단, 대시보드를 보고 내린 판단.
- 히스토그램 버킷이 거칠어서(0.025~15초 10개) p95·p99는 근사값이다. 계획서 9절 기준(300ms, 1초)은 버킷 경계 근처이므로 해석할 때 이 점을 적는다.

## 끝낼 때

```powershell
docker compose -f compose.observability.yml stop      # 데이터는 남는다. `down -v`는 쓰지 않는다
# API 터미널은 Ctrl+C
docker stop academy-learningops-postgres-test         # 다른 작업이 없을 때만
```

## 바인드 마운트를 쓰지 않는 이유 (2026-12-18 확인)

이 PC의 Docker Desktop은 **D: 드라이브를 가상머신에 공유하지 않는다.** `docker run -v D:\경로:/x`는 오류 없이 **빈 폴더**를 보여 준다(파일을 만들어 확인함). Compose `configs:`도 같은 바인드 방식이라 `bind source path does not exist`로 실패한다.

그래서 설정·스크립트는 빌드 때 이미지에 복사하고(빌드 컨텍스트는 클라이언트가 보내므로 D:에서도 된다), 데이터는 새 named volume 3개(`academy_observability_{prometheus,grafana}_data`, `academy_observability_k6_results`)에 둔다. Docker 디스크(`D:\DockerData\DockerDesktopWSL\disk\docker_data.vhdx`)가 D:에 있으므로 C:는 쓰지 않는다. 기존 컨테이너·볼륨은 건드리지 않는다.

`Dockerfile.k6`는 `data/`에서 벤치마크 엑셀 **한 파일만 이름을 지정해** 복사한다. `data/backups/`는 이미지에 들어가지 않는다.

## 확인된 것 (2026-12-18)

- `127.0.0.1`에만 바인딩한 uvicorn에 컨테이너가 `host.docker.internal`로 접근된다. `0.0.0.0` 바인딩이나 Windows 바이너리 대체는 필요 없다.
- Prometheus가 API를 5초마다 수집하고(`academy-api` UP), Grafana가 데이터소스와 대시보드를 프로비저닝하며, 대시보드의 모든 PromQL이 오류 없이 실행된다.
- 요청이 k6 → API → `/metrics` → Prometheus까지 기록된다(예: 로그인 503 → `academy_http_requests_total{route="/api/auth/login",status="503"}`, `academy_http_errors_total{error_code="DATABASE_UNAVAILABLE"}`).
