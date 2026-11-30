/*
 * Copyright 2026 The Alithya OSS Authors
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *     http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

import { chromium } from 'playwright';
const url = 'http://localhost:3000/docs/default/component/agent-substrate-demo/architecture/';
const b = await chromium.launch();
const p = await b.newPage({ viewport: { width: 1400, height: 1800 } });
p.on('console', m => { if (['error','warning'].includes(m.type())) console.log('[console.'+m.type()+']', m.text().slice(0,300)); });
p.on('pageerror', e => console.log('[pageerror]', e.message.slice(0,300)));
await p.goto(url);
await p.getByRole('button', { name: 'Enter' }).click({ timeout: 30000 });
await p.waitForTimeout(40000);
await p.reload();
await p.waitForTimeout(15000);
const info = await p.evaluate(() => {
  const host = document.querySelector('[data-testid="techdocs-native-shadowroot"]');
  const sr = host?.shadowRoot;
  const els = sr ? [...sr.querySelectorAll('[view-id]')] : [];
  return {
    url: location.href,
    hasShadow: !!sr,
    elements: els.map(e => ({ tag: e.tagName, id: e.getAttribute('view-id'), shadowChildren: e.shadowRoot ? e.shadowRoot.childElementCount : null, h: e.getBoundingClientRect().height })),
    defined: !!customElements.get('agent-substrate-demo-view'),
    scripts: [...(sr?.querySelectorAll('script') ?? [])].length,
    body: document.body.innerText.slice(0, 300),
  };
});
console.log(JSON.stringify(info, null, 1));
await p.screenshot({ path: '/out/arch.png', fullPage: true });
await b.close();
