// Fake Argo Workflows server and Kubernetes API for the screen test.
// Same codes as the `backstage` ServiceAccount on kind: 200 on list, resume
// and stop; 403 on submit (POST) and delete; 401 without token.
import http from 'node:http';
import fs from 'node:fs';

const OUT = process.env.OUT ?? 'e2e/out';
fs.mkdirSync(OUT, { recursive: true });

const TOKEN = 'demo-token';
const log = m => fs.appendFileSync(`${OUT}/fake.log`, `${new Date().toISOString()} ${m}\n`);
const labels = { app: 'orders', 'agent-substrate.io/incident': 'servicememoryleak-orders-7f9c' };
const t0 = new Date(Date.now() - 90_000).toISOString();
const nodes = {
  wf: { id: 'wf', displayName: 'remediate-orders-k2x9p', type: 'Steps', phase: 'Running', children: ['g0'] },
  g0: { id: 'g0', displayName: '[0]', type: 'StepGroup', phase: 'Running', children: ['ha'] },
  ha: { id: 'ha', displayName: 'human-approval', type: 'Suspend', phase: 'Running', children: ['g1'] },
  g1: { id: 'g1', displayName: '[1]', type: 'StepGroup', phase: 'Pending', children: ['rs'] },
  rs: { id: 'rs', displayName: 'restart', type: 'Pod', phase: 'Pending', children: ['g2'] },
  g2: { id: 'g2', displayName: '[2]', type: 'StepGroup', phase: 'Pending', children: ['vf'] },
  vf: { id: 'vf', displayName: 'verify', type: 'Pod', phase: 'Pending', children: [] },
};
const wf = { metadata: { name: 'remediate-orders-k2x9p', namespace: 'remediation', labels }, status: { phase: 'Running', startedAt: t0, nodes } };
const cm = {
  metadata: { name: 'incident-servicememoryleak-orders-7f9c-reasoning', labels },
  data: { 'reasoning.json': JSON.stringify([
    { at: t0, step: 'diagnosis', text: 'Alert ServiceMemoryLeak (warning) fired for pod orders-6d8f: memory grows ~512 KiB/s, limit 128Mi.' },
    { at: t0, step: 'diagnosis', text: 'Catalog (backstage): owner group:default/platform-team, dependsOn catalog, payments, runbook memory-leak.md.' },
    { at: t0, step: 'strategy', text: 'Runbook: rolling restart frees the memory without downtime. Critical action: human approval required.' },
    { at: t0, step: 'action', text: 'Submitted WorkflowTemplate rolling-restart (deployment orders, approval=required).' },
  ]) },
};
const send = (res, code, body) => { res.writeHead(code, { 'Content-Type': 'application/json' }); res.end(JSON.stringify(body)); };
http.createServer((req, res) => {
  let body = '';
  req.on('data', c => (body += c));
  req.on('end', () => {
    const auth = req.headers.authorization;
    log(`${req.method} ${req.url} auth=${auth === `Bearer ${TOKEN}` ? 'ok' : auth ?? 'none'} ${body}`);
    if (auth !== `Bearer ${TOKEN}`) return send(res, 401, { message: 'unauthorized' });
    const url = new URL(req.url, 'http://x');
    if (req.method === 'GET' && url.pathname === '/api/v1/namespaces/remediation/configmaps') return send(res, 200, { items: [cm] });
    if (req.method === 'GET' && url.pathname === '/api/v1/workflows/remediation') return send(res, 200, { items: [wf] });
    if (req.method === 'PUT' && url.pathname.endsWith('/resume')) {
      nodes.ha.phase = 'Succeeded'; nodes.g0.phase = 'Succeeded'; nodes.rs.phase = 'Running'; nodes.g1.phase = 'Running';
      setTimeout(() => { nodes.rs.phase = 'Succeeded'; nodes.vf.phase = 'Running'; }, 3000);
      setTimeout(() => { nodes.vf.phase = 'Succeeded'; nodes.wf.phase = 'Succeeded'; wf.status.phase = 'Succeeded'; }, 6000);
      return send(res, 200, wf);
    }
    if (req.method === 'PUT' && url.pathname.endsWith('/stop')) {
      nodes.ha.phase = 'Failed'; wf.status.phase = 'Failed';
      return send(res, 200, wf);
    }
    return send(res, 403, { message: 'forbidden' });
  });
}).listen(2746, () => log('listening'));
