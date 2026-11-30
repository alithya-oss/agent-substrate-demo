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
import { screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { renderInTestApp } from '@backstage/frontend-test-utils';
import { EntityProvider } from '@backstage/plugin-catalog-react';
import { AgentRemediationApi, agentRemediationApiRef, Incident } from '../../api';
import { RemediationCard } from './RemediationCard';

const entity = {
  apiVersion: 'backstage.io/v1alpha1',
  kind: 'Component',
  metadata: {
    name: 'orders',
    annotations: { 'argoworkflows.argoproj.io/workflow-selector': 'app=orders' },
  },
  spec: { type: 'service' },
};

const waiting: Incident = {
  id: 'inc-1',
  service: 'orders',
  reasoning: [
    { at: '2026-11-30T20:00:01Z', step: 'diagnosis', text: 'Memory grows 512 KiB/s' },
    { at: '2026-11-30T20:00:02Z', step: 'strategy', text: 'Rolling restart of orders' },
  ],
  workflow: {
    name: 'remediate-orders-x1',
    phase: 'Running',
    nodes: [
      { id: 'ha', displayName: 'human-approval', type: 'Suspend', phase: 'Running', children: ['rs'] },
      { id: 'rs', displayName: 'restart', type: 'Pod', phase: 'Pending', children: [] },
    ],
  },
  approval: { required: true, state: 'pending' },
};

function render(api: AgentRemediationApi) {
  return renderInTestApp(
    <EntityProvider entity={entity}>
      <RemediationCard />
    </EntityProvider>,
    { apis: [[agentRemediationApiRef, api]] },
  );
}

describe('RemediationCard', () => {
  it('shows the reasoning and the DAG, and approves the remediation', async () => {
    const api = {
      listIncidents: jest
        .fn()
        .mockResolvedValueOnce([waiting])
        .mockResolvedValue([
          { ...waiting, approval: { required: true, state: 'approved' } },
        ]),
      decide: jest.fn().mockResolvedValue(undefined),
    };
    render(api);

    expect(await screen.findByText('Memory grows 512 KiB/s')).toBeInTheDocument();
    expect(screen.getByText('Rolling restart of orders')).toBeInTheDocument();
    expect(screen.getByRole('img', { name: 'Argo Workflow DAG' })).toBeInTheDocument();
    expect(screen.getByText('human-approval')).toBeInTheDocument();
    expect(screen.getByText('waiting')).toBeInTheDocument();
    expect(api.listIncidents).toHaveBeenCalledWith('component:default/orders');

    await userEvent.click(screen.getByRole('button', { name: 'Approve' }));

    expect(await screen.findByText('Approved.')).toBeInTheDocument();
    expect(api.decide).toHaveBeenCalledWith('component:default/orders', 'inc-1', 'approve');
    expect(screen.queryByRole('button', { name: 'Approve' })).not.toBeInTheDocument();
  });

  it('cancels, and shows why a decision is refused', async () => {
    const api = {
      listIncidents: jest.fn().mockResolvedValue([waiting]),
      decide: jest
        .fn()
        .mockRejectedValue(new Error('Not allowed to approve remediations')),
    };
    render(api);

    await userEvent.click(await screen.findByRole('button', { name: 'Cancel' }));

    expect(await screen.findByText('Not allowed to approve remediations')).toBeInTheDocument();
    expect(api.decide).toHaveBeenCalledWith('component:default/orders', 'inc-1', 'cancel');
  });

  it('has no buttons when nothing waits for a human', async () => {
    render({
      listIncidents: jest.fn().mockResolvedValue([]),
      decide: jest.fn(),
    });
    expect(await screen.findByText('No incident handled by the agent.')).toBeInTheDocument();
    expect(screen.queryByRole('button')).not.toBeInTheDocument();
  });
});
