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
  lesson_b: { id: number }
  assessment_a: { id: number }
}

const PASSWORD = process.env.ACADEMY_E2E_PASSWORD ?? ''
const SEED_PATH = process.env.ACADEMY_E2E_SEED_FILE ?? path.resolve(process.cwd(), 'e2e-seed.json')

function loadSeed(): E2ESeed {
  if (!PASSWORD) {
    throw new Error('ACADEMY_E2E_PASSWORD must be set for E2E tests')
  }
  const raw = fs.readFileSync(SEED_PATH, 'utf-8')
  return JSON.parse(raw) as E2ESeed
}

async function loginThroughUI(page: Page, email: string, password: string) {
  await page.goto('/login')
  await expect(page.getByRole('heading', { name: '직원 로그인' })).toBeVisible()
  await page.getByLabel('이메일').fill(email)
  await page.getByLabel('비밀번호').fill(password)
  await page.getByRole('button', { name: '로그인' }).click()
  await expect(page).toHaveURL(/\/$/)
}

test.describe('Task 14-A1: 핵심 로그인 및 권한 경계 (R19)', () => {
  test('관리자 로그인·로그아웃 및 관리자 메뉴 접근', async ({ page }) => {
    const seed = loadSeed()
    await loginThroughUI(page, seed.admin.email, PASSWORD)

    await expect(page.getByText('관리자', { exact: false }).first()).toBeVisible()
    await page.getByRole('menuitem', { name: '직원·담당 반 배정' }).click()
    await expect(page).toHaveURL(/\/staff/)

    await page.getByRole('button', { name: '로그아웃' }).click()
    await expect(page).toHaveURL(/\/login/)

    await page.goto('/staff')
    await expect(page).toHaveURL(/\/login/)
  })

  test('교사는 담당 반만 접근 가능하며 타 반 URL·API 직접 접근이 차단된다', async ({ page }) => {
    const seed = loadSeed()
    await loginThroughUI(page, seed.teacher1.email, PASSWORD)

    // Assigned classroom A is accessible
    await page.goto(`/classes?classroom=${seed.class_a.id}`)
    await expect(page.getByText(seed.class_a.name).first()).toBeVisible()
    await expect(page.getByText(seed.student_a.name).first()).toBeVisible()

    // Direct URL access to unassigned classroom B does not expose classroom B data
    await page.goto(`/classes?classroom=${seed.class_b.id}`)
    await expect(page.getByText(seed.student_b.name)).toHaveCount(0)

    await page.goto(`/analytics?classroom=${seed.class_b.id}`)
    await expect(page.getByText(seed.student_b.name)).toHaveCount(0)

    // Direct API request with browser session to unassigned classroom B returns 403
    const today = new Date().toISOString().slice(0, 10)
    const apiStatus = await page.evaluate(
      async ({ classBId, day }) => {
        const res = await fetch(
          `/api/analytics/attendance?classroom_id=${classBId}&date_from=${day}&date_to=${day}`,
        )
        return { status: res.status, body: await res.json() }
      },
      { classBId: seed.class_b.id, day: today },
    )
    expect(apiStatus.status).toBe(403)
    expect(apiStatus.body.code).toBe('CLASSROOM_ACCESS_DENIED')

    // Teacher cannot use the admin-only /staff route: the app keeps the URL and shows its
    // "no permission" page, and no staff account (e.g. teacher2) is listed.
    await page.goto('/staff')
    await expect(page.getByText('접근 권한이 없습니다')).toBeVisible()
    await expect(page.getByText(seed.teacher2.email)).toHaveCount(0)
  })

  test('비활성화된 계정의 기존 브라우저 세션은 즉시 차단된다', async ({ browser }) => {
    const seed = loadSeed()
    const teacherContext = await browser.newContext()
    const adminContext = await browser.newContext()

    try {
      const teacherPage = await teacherContext.newPage()
      await loginThroughUI(teacherPage, seed.teacher2.email, PASSWORD)
      await teacherPage.goto(`/classes?classroom=${seed.class_b.id}`)
      await expect(teacherPage.getByText(seed.student_b.name).first()).toBeVisible()

      // Admin logs in separately and deactivates teacher2
      const adminPage = await adminContext.newPage()
      await loginThroughUI(adminPage, seed.admin.email, PASSWORD)

      const deactivateResult = await adminPage.evaluate(async (teacher2Id) => {
        const csrfCookie = document.cookie
          .split('; ')
          .find((part) => part.startsWith('academy_csrf='))
          ?.split('=')[1]
        const res = await fetch(`/api/staff/${teacher2Id}/status`, {
          method: 'PATCH',
          headers: {
            'Content-Type': 'application/json',
            'X-CSRF-Token': decodeURIComponent(csrfCookie ?? ''),
          },
          body: JSON.stringify({ status: 'INACTIVE' }),
        })
        return res.status
      }, seed.teacher2.id)
      expect(deactivateResult).toBe(200)

      // Existing teacher2 browser session is rejected on next navigation/API call
      await teacherPage.reload()
      await expect(teacherPage).toHaveURL(/\/login/)
    } finally {
      await teacherContext.close()
      await adminContext.close()
    }
  })
})
