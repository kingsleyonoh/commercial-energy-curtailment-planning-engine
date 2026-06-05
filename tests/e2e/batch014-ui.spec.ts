import { test, expect } from './playwright_test';

const apiBaseUrl = process.env.E2E_BASE_URL ?? '';
const uiJwt = process.env.E2E_JWT ?? '';
const planId = process.env.E2E_PLAN_ID ?? '';

test.describe('Batch 014 live UI routes', () => {
  test.skip(apiBaseUrl.length === 0, 'Set E2E_BASE_URL to a running Nim/Mummy server for real UI route E2E.');

  test('live UI routes enforce tenant JWT authentication', async ({ page }) => {
    for (const path of ['/', '/imports', '/assets', '/tariffs', '/replay', '/settings/integrations', '/settings']) {
      await page.goto(`${apiBaseUrl}${path}`);
      await expect(page.getByRole('heading', { name: 'Authentication required' })).toBeVisible();
    }
  });

  test('authenticated dashboard/import/admin/plan pages expose operational states', async ({ page }) => {
    test.skip(uiJwt.length === 0 || planId.length === 0, 'Set E2E_JWT and E2E_PLAN_ID to inspect authenticated Batch 014 UI states.');
    await page.context().addCookies([{ name: 'tenant_jwt', value: uiJwt, url: apiBaseUrl }]);

    for (const width of [390, 768, 1440]) {
      await page.setViewportSize({ width, height: 900 });
      await page.goto(`${apiBaseUrl}/`);
      await expect(page.getByRole('heading', { name: 'Current peak risk' })).toBeVisible();
      await expect(page.getByRole('heading', { name: 'Latest forecast' })).toBeVisible();
      await expect(page.getByRole('button', { name: 'Run forecast from selected site' })).toBeEnabled();
      await expect(page.getByRole('button', { name: 'Run plan after selecting site/forecast' })).toBeEnabled();

      await page.goto(`${apiBaseUrl}/imports`);
      await expect(page.getByRole('heading', { name: 'Line-error inspection' })).toBeVisible();
      await expect(page.getByRole('button', { name: 'Upload and validate' })).toBeEnabled();

      await page.goto(`${apiBaseUrl}/assets`);
      await expect(page.getByRole('heading', { name: /Assets|Permission denied/ })).toBeVisible();

      await page.goto(`${apiBaseUrl}/replay`);
      await expect(page.getByRole('heading', { name: 'Replay and backtest' })).toBeVisible();

      await page.goto(`${apiBaseUrl}/settings/integrations`);
      await expect(page.getByRole('heading', { name: 'Integrations' })).toBeVisible();

      await page.goto(`${apiBaseUrl}/settings`);
      await expect(page.getByRole('heading', { name: 'Tenant identity and users' })).toBeVisible();

      await page.goto(`${apiBaseUrl}/plans/${planId}`);
      await expect(page.getByRole('heading', { name: 'Recommended actions' })).toBeVisible();
      await expect(page.getByRole('heading', { name: 'Rejected actions' })).toBeVisible();
      await expect(page.getByRole('heading', { name: 'Binding constraints' })).toBeVisible();
      await expect(page.getByRole('link', { name: 'Export JSON' })).toHaveAttribute('href', `/api/plans/${planId}`);
    }
  });
});

test('Batch 014 server and worker entrypoints remain wired', async ({ request }) => {
  test.skip(apiBaseUrl.length === 0, 'Set E2E_BASE_URL to a running Nim/Mummy server for route inventory E2E.');
  const health = await request.get(`${apiBaseUrl}/health`);
  expect(health.status()).toBe(200);
});
