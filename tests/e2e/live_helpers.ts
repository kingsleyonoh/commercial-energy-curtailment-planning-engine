import { createHmac } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { expect } from './playwright_test';

export const apiBaseUrl = process.env.E2E_BASE_URL ?? 'http://127.0.0.1:8080';

export function uniqueName(prefix: string) {
  return `${prefix} ${Date.now()} ${Math.floor(Math.random() * 10000)}`;
}

function base64Url(value: string | Buffer) {
  return Buffer.from(value).toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/g, '');
}

export function issueE2eJwt(tenant: { id: string; name: string; admin_user_id?: string }, role = 'operator') {
  const secret = process.env.E2E_JWT_SECRET ?? process.env.JWT_SECRET ?? 'change-me';
  const header = base64Url(JSON.stringify({ alg: 'HS256', typ: 'JWT' }));
  const payload = base64Url(JSON.stringify({
    tenant_id: tenant.id,
    tenant_name: tenant.name,
    user_id: tenant.admin_user_id ?? '00000000-0000-4000-8000-000000000017',
    role,
    exp: Math.floor(Date.now() / 1000) + 8 * 60 * 60
  }));
  const unsigned = `${header}.${payload}`;
  const signature = base64Url(createHmac('sha256', secret).update(unsigned).digest());
  return `${unsigned}.${signature}`;
}

export async function registerTenant(request: any) {
  const name = uniqueName('Batch 018 Facilities');
  const registration = await request.post(`${apiBaseUrl}/api/tenants/register`, {
    data: {
      name,
      legal_name: `${name} Ltd`,
      contact: { email: `${name.toLowerCase().replace(/[^a-z0-9]+/g, '-')}@example.invalid` }
    }
  });
  expect(registration.status()).toBe(201);
  const tenant = await registration.json();
  expect(tenant.apiKey).toMatch(/^cep_live_/);
  return { tenant, headers: { 'X-API-Key': tenant.apiKey }, operatorJwt: issueE2eJwt(tenant, 'operator'), analystJwt: issueE2eJwt(tenant, 'analyst') };
}

export function readingCsv(startHour = 0, count = 16) {
  const rows = ['observed_at,kw,kwh,quality,source'];
  for (let i = 0; i < count; i += 1) {
    const minutes = i * 15;
    const hour = String(startHour + Math.floor(minutes / 60)).padStart(2, '0');
    const minute = String(minutes % 60).padStart(2, '0');
    const kw = 180 + i * 4;
    rows.push(`2026-03-29T${hour}:${minute}:00Z,${kw},${kw / 4},actual,csv`);
  }
  return rows.join('\n');
}

export async function createSiteWithAssetsAndTariff(request: any) {
  const auth = await registerTenant(request);
  const profile = await request.get(`${apiBaseUrl}/tenants/me`, { headers: auth.headers });
  expect(profile.status()).toBe(200);

  const site = await request.post(`${apiBaseUrl}/api/sites`, {
    headers: auth.headers,
    data: { name: uniqueName('E2E Plant'), timezone: 'UTC', location: { country: 'GB' } }
  });
  expect(site.status()).toBe(201);
  const siteBody = await site.json();

  const load = await request.post(`${apiBaseUrl}/api/assets`, {
    headers: auth.headers,
    data: { site_id: siteBody.id, asset_type: 'building_load', name: uniqueName('Main Load'), constraints: { meter_kw: 225, forecast_kw: 215, comfort_limit: 1.5 } }
  });
  expect(load.status()).toBe(201);

  const batteryImport = await request.post(`${apiBaseUrl}/api/imports/assets`, {
    headers: auth.headers,
    data: { site_id: siteBody.id, source_name: 'batch018-assets.json', rows: [{ asset_type: 'battery', name: uniqueName('Battery'), capacity_kw: 80, capacity_kwh: 160, telemetry: { meter_kw: 1, battery_soc: 82, forecast_kw: 1, max_cycles: 2 }, constraints: { battery_soc: 82, min_soc: 20, max_cycles: 2, cycles_used: 0 } }] }
  });
  expect(batteryImport.status()).toBe(201);

  const tariffImport = await request.post(`${apiBaseUrl}/api/imports/tariffs`, {
    headers: auth.headers,
    data: { site_id: siteBody.id, source_name: 'batch018-critical-peak.json', rows: [{ name: uniqueName('Critical Peak Tariff'), tariff_type: 'critical_peak', currency: 'GBP', rules: { peak_rate: 3.2, off_peak_rate: 0.18, energy_rate: 0.18, demand_rate: 12 } }] }
  });
  expect(tariffImport.status()).toBe(201);
  expect((await tariffImport.json()).status).toMatch(/completed/);

  return { ...auth, siteId: siteBody.id };
}

export async function importReadings(request: any, scenario: { headers: Record<string, string>; siteId: string }, count = 16) {
  const readings = await request.post(`${apiBaseUrl}/api/imports/readings`, {
    headers: scenario.headers,
    data: { site_id: scenario.siteId, source_name: uniqueName('batch018-readings') + '.csv', format: 'csv', content: readingCsv(0, count) }
  });
  expect(readings.status()).toBe(201);
  const body = await readings.json();
  expect(body.status).toMatch(/completed/);
  return body;
}

export async function prepareDecisionPlan(request: any) {
  const scenario = await createSiteWithAssetsAndTariff(request);
  await importReadings(request, scenario, 16);
  const forecast = await request.post(`${apiBaseUrl}/api/forecasts`, {
    headers: scenario.headers,
    data: { site_id: scenario.siteId, window_start: '2026-03-30T00:00:00Z', window_end: '2026-03-30T02:00:00Z' }
  });
  expect(forecast.status()).toBe(201);
  const forecastBody = await forecast.json();
  expect(forecastBody.status).toBe('ready');
  const plan = await request.post(`${apiBaseUrl}/api/plans`, { headers: scenario.headers, data: { site_id: scenario.siteId, forecast_id: forecastBody.id, confidence_band: 'p90' } });
  expect(plan.status()).toBe(201);
  const planBody = await plan.json();
  expect(planBody.status).toBe('ready');
  return { ...scenario, forecast: forecastBody, plan: planBody, planId: planBody.id, tariffId: planBody.tariff_id };
}

export async function prepareReplayScenario(request: any) {
  const scenario = await prepareDecisionPlan(request);
  return { ...scenario, tariffId: scenario.plan.tariff_id };
}

export function runQueuedReplayJobs() {
  execFileSync('bash', ['-lc', 'docker compose --profile app run --rm -e APP_MODE=worker -e WORKER_ONCE=true app'], { stdio: 'pipe' });
}

export const LIVE_E2E_NO_SKIPS = true;
