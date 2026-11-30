// Click Approve (or Cancel) on the remediation card of component:default/orders, on the
// Backstage of the kind cluster, and take screenshots before and after.
// Env: BASE_URL (default http://127.0.0.1:7007), OUT (screenshots), DECISION (approve|cancel).
import { chromium } from 'playwright';

const BASE_URL = process.env.BASE_URL ?? 'http://127.0.0.1:7007';
const OUT = process.env.OUT ?? 'out';
const DECISION = process.env.DECISION ?? 'approve';
const label = DECISION === 'cancel' ? 'Cancel' : 'Approve';
const done = DECISION === 'cancel' ? 'Cancelled.' : 'Approved.';

const fail = async (page, message) => {
  console.error(`FAIL: ${message}`);
  if (page) await page.screenshot({ path: `${OUT}/card-error.png`, fullPage: true });
  process.exit(1);
};

const browser = await chromium.launch();
const page = await browser.newPage({ viewport: { width: 1400, height: 1300 } });
page.on('pageerror', e => console.log('[pageerror]', e.message.slice(0, 300)));
await page.goto(`${BASE_URL}/catalog/default/component/orders`);
await page.getByRole('button', { name: 'Enter' }).click({ timeout: 60000 });
await page.getByText('Agent reasoning').waitFor({ timeout: 90000 }).catch(() => fail(page, 'no reasoning on the card'));
await page.getByRole('button', { name: label }).waitFor({ timeout: 60000 }).catch(() => fail(page, `no ${label} button`));
await page.waitForTimeout(2000);
await page.screenshot({ path: `${OUT}/card-pending.png`, fullPage: true });
console.log(`clicking ${label}`);
await page.getByRole('button', { name: label }).click();
await page.getByText(done, { exact: true }).waitFor({ timeout: 20000 }).catch(() => fail(page, `no confirmation after ${label}`));
console.log(`${label} confirmed by the card`);
// Let the card poll the DAG until the workflow ends.
await page.waitForTimeout(45000);
await page.screenshot({ path: `${OUT}/card-after.png`, fullPage: true });
const dag = (await page.locator('svg[aria-label="Argo Workflow DAG"]').textContent()) ?? '';
console.log(`DAG: ${dag.replace(/\s+/g, ' ').slice(0, 300)}`);
await browser.close();
