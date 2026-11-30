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
  createApiRef,
  DiscoveryApi,
  FetchApi,
} from '@backstage/frontend-plugin-api';
import { ResponseError } from '@backstage/errors';

/** One reasoning step written by the agent. */
export type ReasoningStep = { at: string; step: string; text: string };

/** One node of the Argo Workflow DAG. */
export type WorkflowNode = {
  id: string;
  displayName: string;
  type: string;
  phase: string;
  children: string[];
  message?: string;
};

/** An incident handled by the agent, as returned by the backend. */
export type Incident = {
  id: string;
  service?: string;
  reasoning: ReasoningStep[];
  workflow?: {
    name: string;
    phase: string;
    startedAt?: string;
    finishedAt?: string;
    nodes: WorkflowNode[];
  };
  approval: {
    required: boolean;
    state: 'pending' | 'approved' | 'cancelled' | 'none';
  };
};

export type Decision = 'approve' | 'cancel';

export interface AgentRemediationApi {
  listIncidents(entityRef: string): Promise<Incident[]>;
  decide(entityRef: string, incidentId: string, decision: Decision): Promise<void>;
}

export const agentRemediationApiRef = createApiRef<AgentRemediationApi>({
  id: 'plugin.agent-remediation.client',
});

export class AgentRemediationClient implements AgentRemediationApi {
  constructor(
    private readonly deps: { discoveryApi: DiscoveryApi; fetchApi: FetchApi },
  ) {}

  async listIncidents(entityRef: string): Promise<Incident[]> {
    const query = new URLSearchParams({ entityRef });
    const body = await this.call(`/incidents?${query}`);
    return body.items;
  }

  async decide(entityRef: string, incidentId: string, decision: Decision) {
    await this.call(`/incidents/${encodeURIComponent(incidentId)}/approval`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ entityRef, decision }),
    });
  }

  private async call(path: string, init?: RequestInit) {
    const base = await this.deps.discoveryApi.getBaseUrl('agent-remediation');
    const response = await this.deps.fetchApi.fetch(`${base}${path}`, init);
    if (!response.ok) {
      throw await ResponseError.fromResponse(response);
    }
    return response.json();
  }
}
