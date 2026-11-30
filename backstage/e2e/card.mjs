// Screen test of the remediation card: the reasoning and the DAG show, Approve
// resumes the human-approval step on the (fake) Argo server, the DAG finishes.
import { chromium } from 'playwright';
import fs from 'node:fs';

const OUT = process.env.OUT ?? 'e2e/out';
const fail = message => {
  console.error(`FAIL: ${message}`);
  process.exit(1);
};
const b = await chromium.launch();
const p = await b.newPage({ viewport: { width: 1400, height: 1300 } });
p.on('pageerror', e => console.log('[pageerror]', e.message.slice(0, 300)));
await p.goto('http://localhost:3000/catalog/default/component/orders');
await p.getByRole('button', { name: 'Enter' }).click({ timeout: 60000 });
const card = p.getByText('Self-healing', { exact: true });
await card.waitFor({ timeout: 90000 });
await p.getByText('Agent reasoning').waitFor({ timeout: 30000 });
await p.waitForTimeout(2000);
await p.screenshot({ path: `${OUT}/card-pending.png`, fullPage: true });
if ((await p.getByRole('button', { name: 'Approve' }).count()) !== 1) fail('no Approve button');
await p.getByRole('button', { name: 'Approve' }).click();
await p.getByText('Approved.').waitFor({ timeout: 15000 });
await p.waitForTimeout(9000);
await p.screenshot({ path: `${OUT}/card-approved.png`, fullPage: true });
if ((await p.getByRole('button', { name: 'Approve' }).count()) !== 0) fail('Approve still shown');
const dag = await p.locator('svg[aria-label="Argo Workflow DAG"]').textContent();
if (!/verify: Succeeded/.test(dag ?? '')) fail(`DAG not finished: ${dag}`);
await b.close();

const log = fs.readFileSync(`${OUT}/fake.log`, 'utf8');
const resume = log.split('\n').filter(l => l.includes('/resume'));
if (resume.length !== 1 || !resume[0].includes('auth=ok') || !resume[0].includes('displayName=human-approval')) {
  fail(`unexpected resume calls:\n${resume.join('\n')}`);
}
if (/ (POST|DELETE) /.test(log)) fail('the card submitted or deleted a workflow');
console.log('OK: reasoning, DAG and approval verified; screenshots in', OUT);
