import { test, expect } from './playwright_test';
import { apiBaseUrl, createSiteWithAssetsAndTariff, importReadings, prepareDecisionPlan, prepareReplayScenario, runQueuedReplayJobs, LIVE_E2E_NO_SKIPS } from './live_helpers';

test.describe('Batch 017 Playwright live journeys', () => {
  test('registration, import, forecast, and plan journey works over live HTTP', async ({ request }) => {
    expect(LIVE_E2E_NO_SKIPS).toBe(true);
    const scenario = await createSiteWithAssetsAndTariff(request);
    await importReadings(request, scenario, 16);

    const forecast = await request.post(`${apiBaseUrl}/api/forecasts`, {
      headers: scenario.headers,
      data: { site_id: scenario.siteId, window_start: '2026-03-30T00:00:00Z', window_end: '2026-03-30T02:00:00Z' }
    });
    expect(forecast.status()).toBe(201);
    const forecastBody = await forecast.json();
    expect(forecastBody.status).toBe('ready');
    expect(forecastBody.p10).toBeDefined();
    expect(forecastBody.p50).toBeDefined();
    expect(forecastBody.p90).toBeDefined();

    const plan = await request.post(`${apiBaseUrl}/api/plans`, {
      headers: scenario.headers,
      data: { site_id: scenario.siteId, forecast_id: forecastBody.id, confidence_band: 'p90' }
    });
    expect(plan.status()).toBe(201);
    const planBody = await plan.json();
    expect(planBody.status).toBe('ready');
    expect(planBody.confidence_band ?? planBody.savings_estimate?.confidence_band).toBe('p90');
    expect(planBody.plan_actions ?? planBody.actions).toBeDefined();
    expect(planBody.rejected_actions).toBeDefined();

    const planDetail = await request.get(`${apiBaseUrl}/api/plans/${planBody.id}`, { headers: scenario.headers });
    expect(planDetail.status()).toBe(200);
    expect(await planDetail.json()).toEqual(expect.objectContaining({ id: planBody.id }));
  });

  test('line-level import errors are visible for invalid readings rows', async ({ request }) => {
    const scenario = await createSiteWithAssetsAndTariff(request);
    const response = await request.post(`${apiBaseUrl}/api/imports/readings`, {
      headers: scenario.headers,
      data: {
        site_id: scenario.siteId,
        source_name: 'batch018-invalid-readings.csv',
        format: 'csv',
        content: [
          'observed_at,kw,kwh,quality,source',
          '2026-03-29T01:00:00Z,200,50,actual,csv',
          ',210,52.5,actual,csv'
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
    const scenario = await createSiteWithAssetsAndTariff(request);
    const response = await request.post(`${apiBaseUrl}/api/plans`, {
      headers: scenario.headers,
      data: { site_id: scenario.siteId, confidence_band: 'p95' }
    });
    expect(response.status()).toBe(400);
    expect(JSON.stringify(await response.json())).toMatch(/confidence|p10|p50|p90/i);
  });

  test('accepted, rejected, and modified decisions preserve original_snapshot audit visibility', async ({ request }) => {
    const cases = [
      { decision: 'accepted', reason_code: 'manual_override', note: 'Batch 018 accepted urgent plan.' },
      { decision: 'rejected', reason_code: 'comfort_risk', note: 'Batch 018 rejected for comfort risk.' },
      { decision: 'modified', reason_code: 'production_risk', note: 'Batch 018 modified for production window.', modified_actions: [{ action_type: 'shift_load', kw: 25 }] }
    ];

    for (const payload of cases) {
      const scenario = await prepareDecisionPlan(request);
      const headers = { Authorization: `Bearer ${scenario.operatorJwt}` };
      const response = await request.post(`${apiBaseUrl}/api/plans/${scenario.planId}/decision`, { headers, data: payload });
      expect([200, 201]).toContain(response.status());
      const body = await response.json();
      expect(JSON.stringify(body)).toContain(payload.decision);
      expect(JSON.stringify(body)).toContain('original_snapshot');
    }
  });

  test('duplicate decisions conflict on the decision API', async ({ request }) => {
    const scenario = await prepareDecisionPlan(request);
    const headers = { Authorization: `Bearer ${scenario.operatorJwt}` };
    const payload = { decision: 'accepted', reason_code: 'manual_override', note: 'Batch 018 duplicate decisions conflict' };
    const first = await request.post(`${apiBaseUrl}/api/plans/${scenario.planId}/decision`, { headers, data: payload });
    expect([200, 201]).toContain(first.status());
    const second = await request.post(`${apiBaseUrl}/api/plans/${scenario.planId}/decision`, { headers, data: payload });
    expect(second.status()).toBe(409);
    expect(JSON.stringify(await second.json())).toMatch(/duplicate|conflict|existing/i);
  });

  test('replay compares planner, no_action, threshold and exports CSV/JSON', async ({ request, page }) => {
    const scenario = await prepareReplayScenario(request);
    const response = await request.post(`${apiBaseUrl}/api/replays`, {
      headers: scenario.headers,
      data: {
        site_id: scenario.siteId,
        tariff_id: scenario.tariffId,
        window_start: '2026-03-29T00:00:00Z',
        window_end: '2026-03-29T04:00:00Z',
        confidence_band: 'p90',
        policies: ['planner', 'no_action', 'threshold']
      }
    });
    expect(response.status()).toBe(201);
    const replay = await response.json();
    expect(JSON.stringify(replay)).toContain('same_historical_input_snapshot');
    for (const policy of ['planner', 'no_action', 'threshold']) expect(JSON.stringify(replay)).toContain(policy);

    runQueuedReplayJobs();
    const replayId = replay.replays.find((item: any) => item.policy === 'planner')?.id ?? replay.replays?.[0]?.id;
    expect(replayId).toBeTruthy();
    const replayDetail = await request.get(`${apiBaseUrl}/api/replays/${replayId}`, { headers: scenario.headers });
    expect(replayDetail.status()).toBe(200);
    const detailBody = await replayDetail.json();
    expect(detailBody.status).toBe('completed');
    expect(JSON.stringify(detailBody)).toContain('replay_totals_parity');
    expect(detailBody.result_summary.confidence_band).toBe('p90');
    expect(detailBody.result_summary.forecast_band).toBe('p90');

    const csvExport = await request.get(`${apiBaseUrl}/api/replays/${replayId}/export.csv`, { headers: scenario.headers });
    expect(csvExport.status()).toBe(200);
    const csvBody = await csvExport.text();
    expect(csvBody).toMatch(/planner|replay_totals_parity/);
    const jsonExport = await request.get(`${apiBaseUrl}/api/replays/${replayId}/export.json`, { headers: scenario.headers });
    expect(jsonExport.status()).toBe(200);
    const jsonBody = await jsonExport.json();
    expect(JSON.stringify(jsonBody)).toContain('same_historical_input_snapshot');
    expect(JSON.stringify(jsonBody)).toContain('replay_totals_parity');

    await page.context().addCookies([{ name: 'tenant_jwt', value: scenario.operatorJwt, url: apiBaseUrl }]);
    await page.goto(`${apiBaseUrl}/replay`);
    await expect(page.getByText('Replay totals parity')).toBeVisible();
    await expect(page.getByText(/replay_totals_parity|total_cost|peak_kw/i).first()).toBeVisible();
  });

  test('invalid replay policy is rejected', async ({ request }) => {
    const scenario = await prepareReplayScenario(request);
    const response = await request.post(`${apiBaseUrl}/api/replays`, {
      headers: scenario.headers,
      data: {
        site_id: scenario.siteId,
        tariff_id: scenario.tariffId,
        window_start: '2026-03-29T00:00:00Z',
        window_end: '2026-03-29T04:00:00Z',
        policies: ['planner', 'free_energy']
      }
    });
    expect(response.status()).toBe(400);
    expect(JSON.stringify(await response.json())).toMatch(/policy|planner|no_action|threshold/i);
  });

  test('mobile urgent decision opens plan alert, inspects binding constraints, and offers Reject with reason controls', async ({ page, request }) => {
    const scenario = await prepareDecisionPlan(request);
    await page.setViewportSize({ width: 390, height: 844 });
    await page.goto(`${apiBaseUrl}/plans/${scenario.planId}`);
    await expect(page.getByRole('heading', { name: 'Authentication required' })).toBeVisible();

    await page.context().addCookies([{ name: 'tenant_jwt', value: scenario.operatorJwt, url: apiBaseUrl }]);
    await page.goto(`${apiBaseUrl}/plans/${scenario.planId}`);

    await expect(page.getByRole('heading', { name: 'Plan detail' })).toBeVisible();
    await expect(page.getByRole('heading', { name: 'Recommended actions' })).toBeVisible();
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
    await expect(page.locator('[name="reason_code"]').first()).toBeVisible();
  });
});
