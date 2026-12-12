import { defineConfig, devices } from '@playwright/test'

const baseURL = process.env.PLAYWRIGHT_BASE_URL ?? 'http://127.0.0.1:5173'

export default defineConfig({
  testDir: './e2e',
  // A committed test.only would silently skip the rest of the suite; fail the CI run instead.
  forbidOnly: !!process.env.CI,
  fullyParallel: false,
  workers: 1,
  // No retries: the specs change the seeded DB (staff deactivation, Excel confirm), so a retry
  // would run against a different state and could neither pass nor explain the first failure.
  retries: 0,
  reporter: process.env.CI ? [['github'], ['list']] : [['list']],
  timeout: 30_000,
  expect: {
    timeout: 10_000,
  },
  use: {
    baseURL,
    // retries is 0, so 'on-first-retry' would never record; keep the trace of failed tests only.
    trace: 'retain-on-failure',
    screenshot: 'only-on-failure',
  },
  projects: [
    {
      name: 'chromium',
      use: { ...devices['Desktop Chrome'] },
    },
  ],
})
