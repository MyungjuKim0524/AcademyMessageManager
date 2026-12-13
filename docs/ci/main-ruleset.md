# main 브랜치 Ruleset (CI-01)

`docs/ci/main-ruleset.json`은 기본 브랜치(`main`)를 보호하는 GitHub Ruleset 정의다.
**이 저장소의 파일은 정의일 뿐이며, 적용하기 전에는 GitHub 설정이 바뀌지 않는다.** 적용은 저장소 관리자가 직접 한다.

> **적용 완료(2026-12-12)**: 이 정의를 `main protection` Ruleset(id `29362609`, `enforcement: active`)으로 적용했다. 아래 "작성 시점 상태"는 적용 전 기록이다.

- 대상 저장소: `MyungjuKim0524/AcademyMessageManager` (`git remote get-url origin`에서 읽은 값)
- 기본 브랜치: `main` (`gh api repos/MyungjuKim0524/AcademyMessageManager --jq .default_branch`로 확인)
- 작성 시점(2026-12-12) 상태: Ruleset 0개, 클래식 브랜치 보호 없음(`Branch not protected`)

## 규칙 내용

| 규칙 | 값 | 이유 |
|---|---|---|
| 대상 | `~DEFAULT_BRANCH`, `enforcement: active` | 기본 브랜치 이름이 바뀌어도 따라간다 |
| `pull_request` | `required_approving_review_count: 0`, 나머지 `false` | 1인 개발이라 자기 PR을 승인할 수 없다. PR 경유만 강제한다 |
| `required_status_checks` | `Backend`, `Frontend`, `E2E` (`integration_id` 15368) | CI 세 Job이 모두 통과해야 병합된다 |
| `strict_required_status_checks_policy` | `true` | 브랜치가 최신 `main` 위에서 검사를 통과해야 한다 |
| `non_fast_forward` | — | force push 차단 |
| `deletion` | — | 브랜치 삭제 차단 |
| `bypass_actors` | `[]` | 관리자도 PR을 거친다. 예외 경로가 없다 |

`integration_id: 15368`은 GitHub Actions 앱의 ID다. 두 곳에서 확인했다.

- `gh api apps/github-actions --jq '{id,slug}'` → `{"id":15368,"slug":"github-actions"}`
- 현재 `main` HEAD의 check-run: `gh api repos/MyungjuKim0524/AcademyMessageManager/commits/main/check-runs --jq '.check_runs[]|"\(.name) app_id=\(.app.id)"'`

필수 검사 이름은 `.github/workflows/ci.yml`의 Job `name`(`Backend`, `Frontend`, `E2E`)과 글자 그대로 같아야 한다.
이 이름을 바꾸면 필수 검사가 영원히 "대기 중"이 되어 모든 PR이 막힌다. 버전·설명은 Job 이름이 아니라 단계 이름에 적는다.

## 적용 순서 (중요)

1. Job 이름을 바꾼 CI 변경 PR을 먼저 병합한다. 이 PR의 검사 이름도 이미 `Backend`/`Frontend`/`E2E`다.
   `main` HEAD(`a7e1c65`)의 기존 검사 이름은 `Backend (Lint, Unit, PostgreSQL 17.6 Integration)` 등이다.
   Ruleset을 먼저 적용하면 새 이름의 검사를 한 번도 실행하지 않은 다른 브랜치·PR은 필수 검사가 영원히 "대기 중"이 된다.
2. 병합 후 `main`에서 새 이름의 검사가 한 번 성공했는지 확인한다.
3. 아래 적용 명령을 실행한다.

## 적용 (PowerShell, 저장소 루트에서)

```powershell
gh auth status   # MyungjuKim0524, 저장소 admin 권한 필요
gh api -X POST repos/MyungjuKim0524/AcademyMessageManager/rulesets --input docs/ci/main-ruleset.json
```

성공하면 `id`, `enforcement: "active"`가 있는 JSON이 출력된다. 이 `id`를 아래 롤백에 쓴다.

## 적용 후 확인

```powershell
# 1) Ruleset 목록과 상태
gh api repos/MyungjuKim0524/AcademyMessageManager/rulesets --jq '.[] | {id, name, enforcement}'

# 2) main에 실제로 적용되는 규칙 (deletion, non_fast_forward, pull_request, required_status_checks가 보여야 한다)
gh api repos/MyungjuKim0524/AcademyMessageManager/rules/branches/main

# 3) 필수 검사 이름과 출처(app)
gh api repos/MyungjuKim0524/AcademyMessageManager/rules/branches/main `
  --jq '.[] | select(.type=="required_status_checks") | .parameters.required_status_checks'
```

동작 확인(되돌릴 수 있는 방법만):

| 시도 | 기대 결과 |
|---|---|
| `main`에 직접 push | `GH013: Repository rule violations` 로 거부 |
| `git push --force origin main` | 거부(non_fast_forward) |
| `git push origin :main` | 거부(deletion) |
| 검사가 실패하거나 진행 중인 PR | `Merge` 버튼 비활성, "Required statuses must pass" |
| `main`보다 뒤처진 브랜치의 PR | "Update branch" 요구(strict) |

## 롤백

Ruleset 전체를 즉시 끄거나 지운다. `bypass_actors`가 비어 있어도 저장소 관리자는 Ruleset 자체를 수정·삭제할 수 있다.

```powershell
$id = gh api repos/MyungjuKim0524/AcademyMessageManager/rulesets --jq '.[] | select(.name=="main protection") | .id'

# 비활성화(정의는 남기고 강제만 끈다)
gh api -X PUT repos/MyungjuKim0524/AcademyMessageManager/rulesets/$id -f enforcement=disabled

# 다시 켜기
gh api -X PUT repos/MyungjuKim0524/AcademyMessageManager/rulesets/$id -f enforcement=active

# 완전 삭제
gh api -X DELETE repos/MyungjuKim0524/AcademyMessageManager/rulesets/$id
```

필수 검사 이름을 바꿔야 할 때(Job `name` 변경)는 삭제 후 재생성하지 말고 JSON의 `context`를 고쳐
`gh api -X PUT repos/MyungjuKim0524/AcademyMessageManager/rulesets/$id --input docs/ci/main-ruleset.json`으로 갱신한다.
워크플로 변경 PR을 먼저 병합하면 필수 검사가 막히므로, 이름 변경 시에는 먼저 `enforcement=disabled`로 내린 뒤 병합하고 다시 켠다.

## 한계

- `enforcement: evaluate`(시험 모드)는 GitHub Enterprise 전용이라 이 저장소에서는 쓸 수 없다. 사전 시험은 정의 검증으로 대신했다:
  JSON의 규칙·파라미터를 GitHub 공식 OpenAPI 명세(`repository-rule-*` 스키마)와 대조했다(필수 키 누락·미정의 키 없음).
  실제 적용 결과는 위 "적용 후 확인"으로 확인한다.
- Ruleset은 force push·삭제·PR·필수 검사만 다룬다. 서명된 커밋, 선형 이력, 병합 방식 제한은 이번 범위가 아니다.
