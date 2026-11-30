import { expect, test, type Page } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'

interface E2ESeed {
  admin: { id: number; email: string }
  teacher1: { id: number; email: string }
  teacher2: { id: number; email: string }
  class_a: { id: number; name: string }
  class_b: { id: number; name: string }
  student_a: { id: number; name: string }
  student_b: { id: number; name: string }
  lesson_a: { id: number }
  lesson_a_unrecorded: { id: number }
  lesson_b: { id: number }
  assessment_a: { id: number }
  upload_file: string
}

const PASSWORD = process.env.ACADEMY_E2E_PASSWORD ?? ''
const SEED_PATH = process.env.ACADEMY_E2E_SEED_FILE ?? path.resolve(process.cwd(), 'e2e-seed.json')

function loadSeed(): E2ESeed {
  if (!PASSWORD) {
    throw new Error('ACADEMY_E2E_PASSWORD must be set for E2E tests')
  }
  return JSON.parse(fs.readFileSync(SEED_PATH, 'utf-8')) as E2ESeed
}

async function loginThroughUI(page: Page, email: string, password: string) {
  await page.goto('/login')
  await expect(page.getByRole('heading', { name: '직원 로그인' })).toBeVisible()
  await page.getByLabel('이메일').fill(email)
  await page.getByLabel('비밀번호').fill(password)
  await page.getByRole('button', { name: '로그인' }).click()
  await expect(page).toHaveURL(/\/$/)
}

test.describe('Task 14-A2: 핵심 교육 업무 E2E (R20, R14)', () => {
  test('분석 화면에서 출결·성적 원본 기록으로 이동할 수 있다', async ({ page }) => {
    const seed = loadSeed()
    await loginThroughUI(page, seed.teacher1.email, PASSWORD)

    // 1) 출결 분석 → 미입력 수업에서 '출결 입력' 클릭 → /classes?classroom=...&tab=attendance&lesson=...
    await page.goto(`/analytics?tab=attendance&classroom=${seed.class_a.id}`)
    await expect(page.getByText('출결 미입력 수업')).toBeVisible()
    await page.getByRole('button', { name: '출결 입력' }).first().click()
    await expect(page).toHaveURL(
      new RegExp(`/classes\\?classroom=${seed.class_a.id}.*tab=attendance.*lesson=${seed.lesson_a_unrecorded.id}`),
    )

    // 2) 성적 분석 → 학생 학습 현황 → 평가 행 '학습 현황' 클릭 → /classes?classroom=...&tab=progress&day=...
    await page.goto(
      `/analytics?tab=grades&classroom=${seed.class_a.id}&student=${seed.student_a.id}`,
    )
    await expect(page.getByText('E2E 단원평가 A').first()).toBeVisible()
    await page.getByRole('button', { name: '학습 현황' }).first().click()
    await expect(page).toHaveURL(
      new RegExp(`/classes\\?classroom=${seed.class_a.id}.*tab=progress.*day=`),
    )
  })

  test('엑셀 미리보기·확정 후 생성된 메시지 초안을 확정하고 모의 발송한다', async ({ page }) => {
    const seed = loadSeed()
    await loginThroughUI(page, seed.teacher1.email, PASSWORD)

    // 1) 엑셀 업로드 → 미리보기 → 확정·초안 생성
    await page.goto(`/notifications?tab=upload&classroom=${seed.class_a.id}`)
    await page.getByLabel('엑셀 파일').setInputFiles(seed.upload_file)
    await page.getByRole('button', { name: '미리보기' }).click()
    await expect(page.getByText('2. 데이터 검증 결과 (저장 전)')).toBeVisible()
    await expect(page.getByText(seed.student_a.name).first()).toBeVisible()

    await page.getByRole('button', { name: '확정·초안 생성' }).click()
    await page.getByRole('button', { name: '확정', exact: true }).click()
    await expect(page.getByText(/4\. 처리 완료/)).toBeVisible()

    // 2) 검토·발송 탭(기본: 반 일괄 처리) → 초안 본문 확인 → 선택 확정 → 확정분 모의 발송 (실제 미전송)
    await page.goto(`/notifications?tab=review&classroom=${seed.class_a.id}`)
    const draftRow = page.getByRole('row', { name: new RegExp(seed.student_a.name) })
    await expect(draftRow).toContainText('초안')
    // The draft is built from the confirmed workbook row (attendance + the uploaded 어휘 score).
    await expect(draftRow).toContainText('출결:출석')
    await expect(draftRow).toContainText('어휘 9/10')

    await page.getByRole('checkbox', { name: `${seed.student_a.name} 확정 선택` }).check()
    await page.getByRole('button', { name: '선택한 1건 확정' }).click()
    await page.getByRole('button', { name: '확정', exact: true }).click()
    await expect(page.getByText('일괄 확정 결과')).toBeVisible()
    await expect(page.getByText(`${seed.student_a.name}: 확정`)).toBeVisible()

    await page.getByRole('button', { name: '확정된 1건 모의 발송' }).click()
    await page.getByRole('button', { name: '모의 발송', exact: true }).click()
    await expect(page.getByText('일괄 모의 발송 결과')).toBeVisible()
    await expect(page.getByText(`${seed.student_a.name}: 모의 발송 성공`)).toBeVisible()
  })
})
