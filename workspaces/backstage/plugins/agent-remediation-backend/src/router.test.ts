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
import {
  mockCredentials,
  mockErrorHandler,
  mockServices,
} from '@backstage/backend-test-utils';
import { catalogServiceMock } from '@backstage/plugin-catalog-node/testUtils';
import { AuthorizeResult } from '@backstage/plugin-permission-common';
import express from 'express';
import request from 'supertest';
import { ArgoClient, ArgoWorkflow, KubernetesClient } from './clients';
import { createRouter } from './router';
import { RemediationService } from './service';

const ARGO = 'http://argo.test';
const KUBE = 'http://kube.test';
const TOKEN = 'sa-token';

const orders = {
  apiVersion: 'backstage.io/v1alpha1',
  kind: 'Component',
  metadata: {
    name: 'orders',
    annotations: { 'argoworkflows.argoproj.io/workflow-selector': 'app=orders' },
  },
  spec: { type: 'service' },
};
const plain = {
  apiVersion: 'backstage.io/v1alpha1',
  kind: 'Component',
  metadata: { name: 'catalog' },
  spec: { type: 'service' },
};

const labels = { app: 'orders', 'agent-substrate.io/incident': 'inc-1' };

function workflow(approvalPhase: string): ArgoWorkflow {
  return {
    metadata: { name: 'remediate-orders-x1', labels },
    status: {
      phase: 'Running',
      startedAt: '2026-11-30T20:00:00Z',
      nodes: {
        root: { id: 'root', displayName: 'remediate-orders-x1', type: 'Steps', phase: 'Running', children: ['g1'] },
        g1: { id: 'g1', displayName: '[0]', type: 'StepGroup', phase: 'Running', children: ['ha'] },
        ha: { id: 'ha', displayName: 'human-approval', type: 'Suspend', phase: approvalPhase, children: ['g2'] },
        g2: { id: 'g2', displayName: '[1]', type: 'StepGroup', phase: 'Pending', children: ['rs'] },
        rs: { id: 'rs', displayName: 'restart', type: 'Pod', phase: 'Pending', children: [] },
      },
    },
  };
}

const reasoning = [
  { at: '2026-11-30T20:00:01Z', step: 'diagnosis', text: 'Memory grows 512 KiB/s' },
  { at: '2026-11-30T20:00:02Z', step: 'strategy', text: 'Rolling restart' },
];

/**
 * Fake Argo server and Kubernetes API. Like the `backstage` ServiceAccount on
 * kind: 200 on list, resume and stop; 403 on submit and delete.
 */
function fakeApis(state: { approvalPhase: string }) {
  const calls: { method: string; url: string; body?: any; auth?: string }[] = [];
  const json = (status: number, body: unknown) =>
    new Response(JSON.stringify(body), {
      status,
      headers: { 'Content-Type': 'application/json' },
    });
  jest.spyOn(global, 'fetch').mockImplementation(async (input, init) => {
    const url = String(input);
    const method = init?.method ?? 'GET';
    const headers = (init?.headers ?? {}) as Record<string, string>;
    calls.push({
      method,
      url,
      body: init?.body ? JSON.parse(String(init.body)) : undefined,
      auth: headers.Authorization,
    });
    if (url.startsWith(`${KUBE}/api/v1/namespaces/remediation/configmaps`)) {
      return json(200, {
        items: [
          {
            metadata: { name: 'incident-inc-1-reasoning', labels },
            data: { 'reasoning.json': JSON.stringify(reasoning) },
          },
        ],
      });
    }
    if (method === 'GET' && url.startsWith(`${ARGO}/api/v1/workflows/remediation?`)) {
      return json(200, { items: [workflow(state.approvalPhase)] });
    }
    if (method === 'PUT' && /\/(resume|stop)$/.test(url)) {
      return json(200, {});
    }
    return json(403, { message: 'forbidden' });
  });
  return calls;
}

describe('createRouter', () => {
  let state: { approvalPhase: string };
  let calls: ReturnType<typeof fakeApis>;
  let permission: AuthorizeResult.ALLOW | AuthorizeResult.DENY;

  async function app() {
    const router = await createRouter({
      httpAuth: mockServices.httpAuth(),
      catalog: catalogServiceMock({ entities: [orders, plain] }),
      permissions: mockServices.permissions.mock({
        authorize: async () => [{ result: permission }],
      }),
      auditor: mockServices.auditor.mock(),
      service: new RemediationService({
        namespace: 'remediation',
        argo: new ArgoClient({ baseUrl: ARGO, token: TOKEN }),
        kubernetes: new KubernetesClient({ baseUrl: KUBE, token: TOKEN }),
      }),
    });
    return express().use(router).use(mockErrorHandler());
  }

  beforeEach(() => {
    state = { approvalPhase: 'Running' };
    calls = fakeApis(state);
    permission = AuthorizeResult.ALLOW;
  });

  afterEach(() => jest.restoreAllMocks());

  it('joins the reasoning and the DAG of the incidents of an entity', async () => {
    const response = await request(await app())
      .get('/incidents')
      .query({ entityRef: 'component:default/orders' });

    expect(response.status).toBe(200);
    expect(response.body.items).toEqual([
      {
        id: 'inc-1',
        service: 'orders',
        reasoning,
        workflow: {
          name: 'remediate-orders-x1',
          phase: 'Running',
          startedAt: '2026-11-30T20:00:00Z',
          nodes: [
            { id: 'ha', displayName: 'human-approval', type: 'Suspend', phase: 'Running', children: ['rs'] },
            { id: 'rs', displayName: 'restart', type: 'Pod', phase: 'Pending', children: [] },
          ],
        },
        approval: { required: true, state: 'pending' },
      },
    ]);
    // Both reads are scoped to the selector of the entity, with the SA token.
    expect(calls.map(c => decodeURIComponent(c.url))).toEqual([
      `${ARGO}/api/v1/workflows/remediation?listOptions.labelSelector=agent-substrate.io/incident,app=orders`,
      `${KUBE}/api/v1/namespaces/remediation/configmaps?labelSelector=agent-substrate.io/incident,app=orders`,
    ]);
    expect(calls.every(c => c.auth === `Bearer ${TOKEN}`)).toBe(true);
  });

  it('resumes the human-approval step on approve and stops on cancel', async () => {
    const server = await app();

    const approve = await request(server)
      .post('/incidents/inc-1/approval')
      .send({ entityRef: 'component:default/orders', decision: 'approve' });
    expect(approve.status).toBe(200);
    expect(approve.body).toEqual({ workflow: 'remediate-orders-x1', decision: 'approve' });

    const cancel = await request(server)
      .post('/incidents/inc-1/approval')
      .send({ entityRef: 'component:default/orders', decision: 'cancel' });
    expect(cancel.status).toBe(200);

    const writes = calls.filter(c => c.method !== 'GET');
    expect(writes).toEqual([
      expect.objectContaining({
        method: 'PUT',
        url: `${ARGO}/api/v1/workflows/remediation/remediate-orders-x1/resume`,
        body: {
          namespace: 'remediation',
          name: 'remediate-orders-x1',
          nodeFieldSelector: 'displayName=human-approval',
        },
      }),
      expect.objectContaining({
        method: 'PUT',
        url: `${ARGO}/api/v1/workflows/remediation/remediate-orders-x1/stop`,
        body: expect.objectContaining({
          message: `Cancelled in Backstage by ${mockCredentials.user().principal.userEntityRef}`,
        }),
      }),
    ]);
    // Only resume and stop: the plugin never submits or deletes workflows.
    expect(writes.every(c => /\/(resume|stop)$/.test(c.url))).toBe(true);
  });

  it('refuses decisions that are not allowed or not expected', async () => {
    const server = await app();
    const decide = (id: string, body: object) =>
      request(server).post(`/incidents/${id}/approval`).send(body);
    const valid = { entityRef: 'component:default/orders', decision: 'approve' };

    expect((await decide('inc-1', { ...valid, decision: 'delete' })).status).toBe(400);
    expect((await decide('INC_1', valid)).status).toBe(400);
    expect(
      (await decide('inc-1', { ...valid, entityRef: 'component:default/catalog' })).status,
    ).toBe(400);
    expect(
      (await decide('inc-1', { ...valid, entityRef: 'component:default/missing' })).status,
    ).toBe(404);

    const anonymous = await request(server)
      .post('/incidents/inc-1/approval')
      .set('Authorization', mockCredentials.none.header())
      .send(valid);
    expect(anonymous.status).toBe(401);

    permission = AuthorizeResult.DENY;
    expect((await decide('inc-1', valid)).status).toBe(403);

    permission = AuthorizeResult.ALLOW;
    state.approvalPhase = 'Succeeded';
    expect((await decide('inc-1', valid)).status).toBe(409);

    expect(calls.filter(c => c.method !== 'GET')).toEqual([]);
  });

  it('reports a refusal of the Argo server as 403', async () => {
    jest.restoreAllMocks();
    jest
      .spyOn(global, 'fetch')
      .mockResolvedValue(new Response('{}', { status: 403 }));

    const response = await request(await app())
      .get('/incidents')
      .query({ entityRef: 'component:default/orders' });
    expect(response.status).toBe(403);
  });
});
