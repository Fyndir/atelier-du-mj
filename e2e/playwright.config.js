// @ts-check
const { defineConfig, devices } = require("@playwright/test");

/**
 * Les tests visent une instance déjà démarrée (docker compose en CI).
 *   E2E_BASE_URL        (défaut http://localhost:4000)
 *   E2E_ADMIN_EMAIL     (défaut admin@example.com)
 *   E2E_ADMIN_PASSWORD  (défaut change-me-please)
 *   E2E_CHROME_CHANNEL  pour utiliser un Chrome installé (ex. "chrome")
 */
module.exports = defineConfig({
  testDir: "./tests",
  timeout: 60_000,
  expect: { timeout: 10_000 },
  fullyParallel: false,
  workers: 1,
  retries: process.env.CI ? 1 : 0,
  reporter: [["list"], ["html", { open: "never" }]],
  use: {
    baseURL: process.env.E2E_BASE_URL || "http://localhost:4000",
    viewport: { width: 1400, height: 900 },
    locale: "fr-FR",
    trace: "retain-on-failure",
    screenshot: "only-on-failure",
  },
  projects: [
    {
      name: "chromium",
      use: {
        ...devices["Desktop Chrome"],
        viewport: { width: 1400, height: 900 },
        channel: process.env.E2E_CHROME_CHANNEL || undefined,
      },
    },
  ],
});
