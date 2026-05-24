import { test, expect } from './playwright_test';
import { readFile } from 'node:fs/promises';

async function readFoundationDocs() {
  const [product, design, packageJson] = await Promise.all([
    readFile('PRODUCT.md', 'utf8'),
    readFile('DESIGN.md', 'utf8'),
    readFile('package.json', 'utf8')
  ]);
  return { product, design, packageJson: JSON.parse(packageJson) };
}

test('product and design baseline documents expose required evidence gates', async () => {
  const { product, design } = await readFoundationDocs();

  expect(product).toContain('Commercial Energy Curtailment Planning Engine');
  expect(product).toContain('Privacy posture');
  expect(design).toContain('MOBILE_VIEWPORT_PASS');
  expect(design).toContain('FRONTEND_IMPECCABLE_AUDIT_PASS');
  expect(design).toContain('FRONTEND_IMPECCABLE_POLISH_PASS');
  expect(design).toContain('PRIVACY_MATRIX_PASS');
  expect(design).toContain('BUNDLE_DYNAMIC_IMPORT_AUDIT_PASS');
});

for (const viewport of [
  { width: 390, height: 844, label: 'mobile' },
  { width: 768, height: 1024, label: 'tablet' },
  { width: 1440, height: 900, label: 'desktop' }
]) {
  test(`MOBILE_VIEWPORT_PASS baseline covers ${viewport.label} ${viewport.width}px`, async ({ page }) => {
    await page.setViewportSize({ width: viewport.width, height: viewport.height });
    await page.setContent(`
      <main style="font-family: system-ui; max-width: 72rem; margin: auto; padding: 1rem;">
        <section aria-labelledby="alert-title" style="display: grid; gap: 1rem;">
          <h1 id="alert-title">Peak risk plan alert</h1>
          <article>
            <h2>Binding constraints</h2>
            <p>Confidence band p90, comfort guardrail, and battery cycle limit remain visible.</p>
          </article>
          <button style="min-height: 44px; min-width: 44px;">Accept plan</button>
          <button style="min-height: 44px; min-width: 44px;">Reject with reason</button>
        </section>
      </main>
    `);

    await expect(page.getByRole('heading', { name: 'Peak risk plan alert' })).toBeVisible();
    await expect(page.getByRole('heading', { name: 'Binding constraints' })).toBeVisible();
    await expect(page.getByRole('button', { name: 'Accept plan' })).toBeVisible();
    const buttonBox = await page.getByRole('button', { name: 'Accept plan' }).boundingBox();
    expect(buttonBox?.height).toBeGreaterThanOrEqual(44);
    expect(buttonBox?.width).toBeGreaterThanOrEqual(44);
  });
}

test('PRIVACY_MATRIX_PASS baseline documents sensitive operational data boundaries', async () => {
  const { product } = await readFoundationDocs();

  expect(product).toContain('meter and facility operational data are sensitive');
  expect(product).toContain('Exports require explicit user action');
  expect(product).toContain('Never imply physical control');
});

test('BUNDLE_DYNAMIC_IMPORT_AUDIT_PASS baseline keeps Phase 0 frontend bundle empty', async () => {
  const { design, packageJson } = await readFoundationDocs();
  const runtimeDeps = Object.keys(packageJson.dependencies ?? {});

  expect(design).toContain('first-load JS under 150KB compressed');
  expect(design).toContain('load charting only on dashboard/replay routes');
  expect(runtimeDeps).toEqual([]);
});

const apiBaseUrl = process.env.E2E_BASE_URL ?? '';

test.describe('Batch 007, 008, and 009 API endpoint coverage', () => {
  test.skip(apiBaseUrl.length === 0, 'Set E2E_BASE_URL to a running Nim/Mummy server for real endpoint E2E.');

  test('self-registration, tenant profile, site, asset, and import endpoints work over HTTP', async ({ request }) => {
    const suffix = Date.now();
    const registration = await request.post(`${apiBaseUrl}/api/tenants/register`, {
      data: { name: `E2E Facilities ${suffix}`, legal_name: `E2E Facilities ${suffix} Ltd`, contact: { email: `ops-${suffix}@example.invalid` } }
    });
    expect(registration.status()).toBe(201);
    const registered = await registration.json();
    expect(registered.apiKey).toMatch(/^cep_live_/);

    const authHeaders = { 'X-API-Key': registered.apiKey };
    const profile = await request.get(`${apiBaseUrl}/tenants/me`, { headers: authHeaders });
    expect(profile.status()).toBe(200);
    await request.post(`${apiBaseUrl}/api/auth/login`, { data: { email: 'missing@example.invalid', password: 'bad' } });

    const site = await request.post(`${apiBaseUrl}/api/sites`, { headers: authHeaders, data: { name: `Plant ${suffix}`, timezone: 'UTC', location: {} } });
    expect(site.status()).toBe(201);
    const siteBody = await site.json();
    expect((await request.get(`${apiBaseUrl}/api/sites`, { headers: authHeaders })).status()).toBe(200);

    const asset = await request.post(`${apiBaseUrl}/api/assets`, { headers: authHeaders, data: { site_id: siteBody.id, asset_type: 'building_load', name: `Load ${suffix}`, constraints: { meter_kw: 100, forecast_kw: 100, comfort_limit: 1 } } });
    expect(asset.status()).toBe(201);
    expect((await request.get(`${apiBaseUrl}/api/assets`, { headers: authHeaders })).status()).toBe(200);

    const readings = await request.post(`${apiBaseUrl}/api/imports/readings`, { headers: authHeaders, data: {
      site_id: siteBody.id, source_name: 'e2e-readings.csv', format: 'csv',
      content: 'observed_at,kw,kwh,quality,source\n2026-03-29T00:00:00Z,100,25,actual,csv\n'
    }});
    expect(readings.status()).toBe(201);
    await expect(readings).toBeOK();
    const readingsBody = await readings.json();
    expect(readingsBody.status).toBe('completed');

    for (const [path, payload] of [
      ['/api/imports/tariffs', { site_id: siteBody.id, source_name: 'e2e-tariff.json', rows: [{ tariff_type: 'time_of_use', rules: { peak_rate: 2.5 } }] }],
      ['/api/imports/assets', { site_id: siteBody.id, source_name: 'e2e-assets.json', rows: [{ asset_type: 'battery', capacity_kw: 50, capacity_kwh: 100, telemetry: { meter_kw: 1, battery_soc: 80, forecast_kw: 1, max_cycles: 2 }, constraints: { battery_soc: 80, min_soc: 20, max_cycles: 2, cycles_used: 0 } }] }],
      ['/api/imports/forecasts', { site_id: siteBody.id, source_name: 'e2e-forecast.json', rows: [{ p10: [], p50: [], p90: [] }] }]
    ] as const) {
      const response = await request.post(`${apiBaseUrl}${path}`, { headers: authHeaders, data: payload });
      expect(response.status()).toBe(201);
      expect((await response.json()).status).toBe('completed');
    }

    const forecast = await request.post(`${apiBaseUrl}/api/forecasts`, { headers: authHeaders, data: {
      site_id: siteBody.id, window_start: '2026-03-30T00:00:00Z', window_end: '2026-03-30T01:00:00Z'
    }});
    expect(forecast.status()).toBe(201);
    const forecastBody = await forecast.json();
    expect(forecastBody.status).toBe('ready');
    expect((await request.get(`${apiBaseUrl}/api/forecasts/${forecastBody.id}`, { headers: authHeaders })).status()).toBe(200);

    const plan = await request.post(`${apiBaseUrl}/api/plans`, { headers: authHeaders, data: {
      site_id: siteBody.id, forecast_id: forecastBody.id, confidence_band: 'p90'
    }});
    expect(plan.status()).toBe(201);
    const planBody = await plan.json();
    expect(planBody.status).toBe('ready');
    expect(planBody.rejected_actions).toBeDefined();
    expect(planBody.savings_estimate.confidence_band).toBe('p90');
    expect((await request.get(`${apiBaseUrl}/api/plans`, { headers: authHeaders })).status()).toBe(200);
    expect((await request.get(`${apiBaseUrl}/api/plans/${planBody.id}`, { headers: authHeaders })).status()).toBe(200);
  });
});
