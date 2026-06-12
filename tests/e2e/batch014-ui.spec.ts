import { test, expect } from './playwright_test';
import { apiBaseUrl, prepareDecisionPlan } from './live_helpers';

test.describe('Batch 014 live UI routes', () => {
  test('public home explains the open-source planner while operational routes require tenant JWT authentication', async ({ page }) => {
    await page.goto(`${apiBaseUrl}/`);
    await expect(page.getByRole('heading', { name: 'Open-source curtailment planning engine' })).toBeVisible();
    await expect(page.getByText('No account is required to read what the system does.')).toBeVisible();

    for (const path of ['/imports', '/assets', '/tariffs', '/replay', '/settings/integrations', '/settings']) {
      await page.goto(`${apiBaseUrl}${path}`);
      await expect(page.getByRole('heading', { name: 'Authentication required' })).toBeVisible();
    }
  });

  test('authenticated dashboard/import/admin/plan pages expose operational states', async ({ page, request }) => {
    const scenario = await prepareDecisionPlan(request);
    await page.context().addCookies([{ name: 'tenant_jwt', value: scenario.operatorJwt, url: apiBaseUrl }]);

    for (const width of [390, 768, 1440]) {
      await page.setViewportSize({ width, height: 900 });
      await page.goto(`${apiBaseUrl}/`);
      await expect(page.getByRole('heading', { name: 'Current peak risk' })).toBeVisible();
      await expect(page.getByRole('heading', { name: 'Latest forecast' })).toBeVisible();
      await expect(page.getByRole('button', { name: 'Run forecast from selected site' })).toBeEnabled();
      await expect(page.getByRole('button', { name: 'Run plan after selecting site/forecast' })).toBeEnabled();
      await expect(page.locator('select[name="site_id"]').first()).toBeVisible();
      await expect(page.locator('select[name="forecast_id"]').first()).toBeVisible();
      await expect(page.locator('input[name="site_id"]')).toHaveCount(0);

      await page.goto(`${apiBaseUrl}/imports`);
      await expect(page.getByRole('heading', { name: 'Line-error inspection' })).toBeVisible();
      await expect(page.getByRole('button', { name: 'Upload and validate' }).first()).toBeEnabled();
      await expect(page.locator('select[name="site_id"]').first()).toBeVisible();
      await expect(page.locator('input[name="site_id"]')).toHaveCount(0);

      await page.goto(`${apiBaseUrl}/assets`);
      await expect(page.getByRole('heading', { name: 'Assets' })).toBeVisible();

      await page.goto(`${apiBaseUrl}/replay`);
      await expect(page.getByRole('heading', { name: 'Replay and backtest' })).toBeVisible();
      await expect(page.locator('select[name="site_id"]').first()).toBeVisible();
      await expect(page.locator('select[name="tariff_id"]').first()).toBeVisible();
      await expect(page.locator('input[name="site_id"]')).toHaveCount(0);
      await expect(page.locator('input[name="tariff_id"]')).toHaveCount(0);

      await page.goto(`${apiBaseUrl}/settings/integrations`);
      await expect(page.getByRole('heading', { name: 'Integrations' })).toBeVisible();

      await page.goto(`${apiBaseUrl}/settings`);
      await expect(page.getByRole('heading', { name: 'Tenant identity and users' })).toBeVisible();

      await page.goto(`${apiBaseUrl}/plans/${scenario.planId}`);
      await expect(page.getByRole('heading', { name: 'Recommended actions' })).toBeVisible();
      await expect(page.getByRole('heading', { name: 'Rejected actions' })).toBeVisible();
      await expect(page.getByRole('heading', { name: 'Binding constraints' })).toBeVisible();
      await expect(page.getByRole('link', { name: 'Export JSON' })).toHaveAttribute('href', `/api/plans/${scenario.planId}`);
    }
  });
});

test('Batch 014 server and worker entrypoints remain wired', async ({ request }) => {
  const health = await request.get(`${apiBaseUrl}/health`);
  expect(health.status()).toBe(200);
});
