import { test, expect } from './playwright_test';

const apiBaseUrl = process.env.E2E_BASE_URL ?? '';
const operatorJwt = process.env.E2E_OPERATOR_JWT ?? process.env.E2E_JWT ?? '';
const seededPlanId = process.env.E2E_DECISION_PLAN_ID ?? process.env.E2E_PLAN_ID ?? '';
const acceptPlanId = process.env.E2E_ACCEPT_PLAN_ID ?? '';
const rejectPlanId = process.env.E2E_REJECT_PLAN_ID ?? '';
const modifyPlanId = process.env.E2E_MODIFY_PLAN_ID ?? '';
const duplicatePlanId = process.env.E2E_DUPLICATE_DECISION_PLAN_ID ?? seededPlanId;
const replayApiKey = process.env.E2E_REPLAY_API_KEY ?? process.env.E2E_API_KEY ?? '';
const replaySiteId = process.env.E2E_REPLAY_SITE_ID ?? '';
const replayTariffId = process.env.E2E_REPLAY_TARIFF_ID ?? '';

function uniqueName(prefix: string) {
  return `${prefix} ${Date.now()} ${Math.floor(Math.random() * 10000)}`;
}

async function registerTenant(request: any) {
  const name = uniqueName('Batch 017 Facilities');
  const registration = await request.post(`${apiBaseUrl}/api/tenants/register`, {
    data: {
      name,
      legal_name: `${name} Ltd`,
      contact: { email: `${name.toLowerCase().replace(/[^a-z0-9]+/g, '-')}@example.invalid` }
    }
  });
  if (registration.status() === 403 || registration.status() === 404) {
    test.skip(true, 'SELF_REGISTRATION_ENABLED is disabled on this live server.');
  }
  expect(registration.status()).toBe(201);
  const registered = await registration.json();
  expect(registered.apiKey).toMatch(/^cep_live_/);
  return { tenant: registered, headers: { 'X-API-Key': registered.apiKey } };
}

async function createSiteWithAssetsAndTariff(request: any) {
  const { headers } = await registerTenant(request);

  const profile = await request.get(`${apiBaseUrl}/tenants/me`, { headers });
  expect(profile.status()).toBe(200);
  const tenantProfile = await profile.json();
  expect(tenantProfile.name).toBeTruthy();

  const site = await request.post(`${apiBaseUrl}/api/sites`, {
    headers,
    data: { name: uniqueName('E2E Plant'), timezone: 'UTC', location: { country: 'GB' } }
  });
  expect(site.status()).toBe(201);
  const siteBody = await site.json();
  expect(siteBody.id).toBeTruthy();

  const asset = await request.post(`${apiBaseUrl}/api/assets`, {
    headers,
    data: {
      site_id: siteBody.id,
      asset_type: 'building_load',
      name: uniqueName('Main Load'),
      constraints: { meter_kw: 225, forecast_kw: 215, comfort_limit: 1.5 }
    }
  });
  expect(asset.status()).toBe(201);

  const tariffImport = await request.post(`${apiBaseUrl}/api/imports/tariffs`, {
    headers,
    data: {
      site_id: siteBody.id,
      source_name: 'batch017-critical-peak.json',
      rows: [{ tariff_type: 'critical_peak', rules: { peak_rate: 3.2, off_peak_rate: 0.18, demand_rate: 12 } }]
    }
  });
  expect(tariffImport.status()).toBe(201);
  const tariffReport = await tariffImport.json();
  expect(tariffReport.status).toMatch(/completed/);

  const assetsImport = await request.post(`${apiBaseUrl}/api/imports/assets`, {
    headers,
    data: {
      site_id: siteBody.id,
      source_name: 'batch017-assets.json',
      rows: [{
        asset_type: 'battery',
        name: uniqueName('Battery'),
        capacity_kw: 80,
        capacity_kwh: 160,
        telemetry: { meter_kw: 1, battery_soc: 82, forecast_kw: 1, max_cycles: 2 },
        constraints: { battery_soc: 82, min_soc: 20, max_cycles: 2, cycles_used: 0 }
      }]
    }
  });
  expect(assetsImport.status()).toBe(201);
  expect((await assetsImport.json()).status).toMatch(/completed/);

  return { headers, siteId: siteBody.id, tariffReport };
}

test.describe('Batch 017 Playwright live journeys', () => {
  test.skip(apiBaseUrl.length === 0, 'Set E2E_BASE_URL to a running Nim/Mummy server for Batch 017 live journey E2E.');

  test('registration, import, forecast, and plan journey works over live HTTP', async ({ request }) => {
    const { headers, siteId } = await createSiteWithAssetsAndTariff(request);

    const readings = await request.post(`${apiBaseUrl}/api/imports/readings`, {
      headers,
      data: {
        site_id: siteId,
        source_name: 'batch017-readings.csv',
        format: 'csv',
        content: [
          'observed_at,kw,kwh,quality,source',
          '2026-03-29T00:00:00Z,180,45,actual,csv',
          '2026-03-29T00:15:00Z,192,48,actual,csv',
          '2026-03-29T00:30:00Z,205,51.25,actual,csv'
        ].join('\n')
      }
    });
    expect(readings.status()).toBe(201);
    expect((await readings.json()).status).toMatch(/completed/);

    const forecast = await request.post(`${apiBaseUrl}/api/forecasts`, {
      headers,
      data: { site_id: siteId, window_start: '2026-03-30T00:00:00Z', window_end: '2026-03-30T02:00:00Z' }
    });
    expect(forecast.status()).toBe(201);
    const forecastBody = await forecast.json();
    expect(forecastBody.status).toBe('ready');
    expect(forecastBody.p10).toBeDefined();
    expect(forecastBody.p50).toBeDefined();
    expect(forecastBody.p90).toBeDefined();

    const plan = await request.post(`${apiBaseUrl}/api/plans`, {
      headers,
      data: { site_id: siteId, forecast_id: forecastBody.id, confidence_band: 'p90' }
    });
    expect(plan.status()).toBe(201);
    const planBody = await plan.json();
    expect(planBody.status).toBe('ready');
    expect(planBody.confidence_band ?? planBody.savings_estimate?.confidence_band).toBe('p90');
    expect(planBody.plan_actions ?? planBody.actions).toBeDefined();
    expect(planBody.rejected_actions).toBeDefined();

    const planDetail = await request.get(`${apiBaseUrl}/api/plans/${planBody.id}`, { headers });
    expect(planDetail.status()).toBe(200);
    expect(await planDetail.json()).toEqual(expect.objectContaining({ id: planBody.id }));
  });

  test('line-level import errors are visible for invalid readings rows', async ({ request }) => {
    const { headers, siteId } = await createSiteWithAssetsAndTariff(request);
    const response = await request.post(`${apiBaseUrl}/api/imports/readings`, {
      headers,
      data: {
        site_id: siteId,
        source_name: 'batch017-invalid-readings.csv',
        format: 'csv',
        content: [
          'observed_at,kw,kwh,quality,source',
          '2026-03-29T01:00:00Z,200,50,actual,csv',
          '2026-03-29T01:15:00Z,not-a-number,50,actual,csv'
        ].join('\n')
      }
    });
    expect(response.status()).toBe(201);
    const body = await response.json();
    expect(body.status).toBe('completed_with_errors');
    expect(body.invalid_count).toBeGreaterThan(0);
    expect(JSON.stringify(body.error_report)).toMatch(/line|row|kw/i);
  });

  test('invalid confidence band is rejected before a plan can run', async ({ request }) => {
    const { headers, siteId } = await createSiteWithAssetsAndTariff(request);
    const response = await request.post(`${apiBaseUrl}/api/plans`, {
      headers,
      data: { site_id: siteId, confidence_band: 'p95' }
    });
    expect(response.status()).toBe(400);
    expect(JSON.stringify(await response.json())).toMatch(/confidence|p10|p50|p90/i);
  });

  test('accepted, rejected, and modified decisions preserve original_snapshot audit visibility', async ({ request }) => {
    test.skip(operatorJwt.length === 0 || !acceptPlanId || !rejectPlanId || !modifyPlanId, 'Set E2E_OPERATOR_JWT plus E2E_ACCEPT_PLAN_ID/E2E_REJECT_PLAN_ID/E2E_MODIFY_PLAN_ID for decision happy-path E2E.');
    const headers = { Authorization: `Bearer ${operatorJwt}` };
    const cases = [
      { id: acceptPlanId, decision: 'accepted', reason_code: 'manual_override', note: 'Batch 017 accepted urgent plan.' },
      { id: rejectPlanId, decision: 'rejected', reason_code: 'comfort_risk', note: 'Batch 017 rejected for comfort risk.' },
      { id: modifyPlanId, decision: 'modified', reason_code: 'production_risk', note: 'Batch 017 modified for production window.', modified_actions: [{ action_type: 'shift_load', kw: 25 }] }
    ];

    for (const payload of cases) {
      const response = await request.post(`${apiBaseUrl}/api/plans/${payload.id}/decision`, { headers, data: payload });
      expect([200, 201]).toContain(response.status());
      const body = await response.json();
      expect(JSON.stringify(body)).toContain(payload.decision);
      expect(JSON.stringify(body)).toContain('original_snapshot');
    }
  });

  test('duplicate decisions conflict on the decision API', async ({ request }) => {
    test.skip(operatorJwt.length === 0 || duplicatePlanId.length === 0, 'Set E2E_OPERATOR_JWT and E2E_DUPLICATE_DECISION_PLAN_ID for duplicate decision E2E.');
    const headers = { Authorization: `Bearer ${operatorJwt}` };
    const payload = { decision: 'accepted', reason_code: 'manual_override', note: 'Batch 017 duplicate decisions conflict' };
    const first = await request.post(`${apiBaseUrl}/api/plans/${duplicatePlanId}/decision`, { headers, data: payload });
    expect([200, 201, 409]).toContain(first.status());
    const second = await request.post(`${apiBaseUrl}/api/plans/${duplicatePlanId}/decision`, { headers, data: payload });
    expect(second.status()).toBe(409);
    expect(JSON.stringify(await second.json())).toMatch(/duplicate|conflict|existing/i);
  });

  test('replay compares planner, no_action, threshold and exports CSV/JSON', async ({ request }) => {
    test.skip(replayApiKey.length === 0 || replaySiteId.length === 0 || replayTariffId.length === 0, 'Set E2E_REPLAY_API_KEY/E2E_REPLAY_SITE_ID/E2E_REPLAY_TARIFF_ID for replay E2E.');
    const headers = { 'X-API-Key': replayApiKey };
    const response = await request.post(`${apiBaseUrl}/api/replays`, {
      headers,
      data: {
        site_id: replaySiteId,
        tariff_id: replayTariffId,
        window_start: '2025-01-01T00:00:00Z',
        window_end: '2025-12-31T23:45:00Z',
        policies: ['planner', 'no_action', 'threshold']
      }
    });
    expect(response.status()).toBe(201);
    const replay = await response.json();
    expect(JSON.stringify(replay)).toContain('same_historical_input_snapshot');
    for (const policy of ['planner', 'no_action', 'threshold']) {
      expect(JSON.stringify(replay)).toContain(policy);
    }

    const replayDetail = await request.get(`${apiBaseUrl}/api/replays/${replay.id}`, { headers });
    expect(replayDetail.status()).toBe(200);
    const csvExport = await request.get(`${apiBaseUrl}/api/replays/${replay.id}/export.csv`, { headers });
    expect(csvExport.status()).toBe(200);
    expect(await csvExport.text()).toMatch(/planner|no_action|threshold/);
    const jsonExport = await request.get(`${apiBaseUrl}/api/replays/${replay.id}/export.json`, { headers });
    expect(jsonExport.status()).toBe(200);
    expect(JSON.stringify(await jsonExport.json())).toContain('same_historical_input_snapshot');
  });

  test('invalid replay policy is rejected', async ({ request }) => {
    test.skip(replayApiKey.length === 0 || replaySiteId.length === 0 || replayTariffId.length === 0, 'Set replay E2E env vars to exercise invalid replay policy rejection.');
    const response = await request.post(`${apiBaseUrl}/api/replays`, {
      headers: { 'X-API-Key': replayApiKey },
      data: {
        site_id: replaySiteId,
        tariff_id: replayTariffId,
        window_start: '2025-01-01T00:00:00Z',
        window_end: '2025-12-31T23:45:00Z',
        policies: ['planner', 'free_energy']
      }
    });
    expect(response.status()).toBe(400);
    expect(JSON.stringify(await response.json())).toMatch(/policy|planner|no_action|threshold/i);
  });

  test('mobile urgent decision opens plan alert, inspects binding constraints, and offers Reject with reason controls', async ({ page }) => {
    await page.setViewportSize({ width: 390, height: 844 });
    if (seededPlanId.length > 0) {
      await page.goto(`${apiBaseUrl}/plans/${seededPlanId}`);
      await expect(page.getByRole('heading', { name: 'Authentication required' })).toBeVisible();
    }

    test.skip(operatorJwt.length === 0 || seededPlanId.length === 0, 'Set E2E_OPERATOR_JWT/E2E_PLAN_ID for mobile urgent decision UI E2E.');
    await page.context().addCookies([{ name: 'tenant_jwt', value: operatorJwt, url: apiBaseUrl }]);
    await page.goto(`${apiBaseUrl}/plans/${seededPlanId}`);

    await expect(page.getByRole('heading', { name: /Recommended actions|Plan detail/i })).toBeVisible();
    await expect(page.getByRole('heading', { name: 'Binding constraints' })).toBeVisible();
    await expect(page.getByText(/confidence band|comfort|battery|constraint/i).first()).toBeVisible();

    const acceptButton = page.getByRole('button', { name: /Accept/i }).first();
    const rejectButton = page.getByRole('button', { name: /Reject|Reject with reason/i }).first();
    await expect(acceptButton).toBeVisible();
    await expect(rejectButton).toBeVisible();
    for (const control of [acceptButton, rejectButton]) {
      const box = await control.boundingBox();
      expect(box?.height).toBeGreaterThanOrEqual(44);
      expect(box?.width).toBeGreaterThanOrEqual(44);
    }

    await rejectButton.click();
    await expect(page.getByLabel(/reason/i).or(page.locator('[name="reason_code"]'))).toBeVisible();
  });
});
