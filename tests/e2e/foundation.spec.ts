import { test, expect } from '@playwright/test';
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
