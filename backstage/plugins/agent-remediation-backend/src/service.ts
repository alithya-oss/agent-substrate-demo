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
import { ConflictError, InputError, NotFoundError } from '@backstage/errors';
import {
  ArgoClient,
  ArgoWorkflow,
  ConfigMap,
  KubernetesClient,
} from './clients';
import { Decision, Incident, ReasoningStep, WorkflowNode } from './types';

export const INCIDENT_LABEL = 'agent-substrate.io/incident';
export const APPROVAL_STEP = 'human-approval';
const REASONING_KEY = 'reasoning.json';
const INCIDENT_ID = /^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$/;

/** Node types worth drawing. Steps and step groups only add nesting. */
const VISIBLE_TYPES = new Set(['Pod', 'Suspend', 'Skipped', 'Container']);

function parseReasoning(configMap: ConfigMap): ReasoningStep[] {
  const raw = configMap.data?.[REASONING_KEY];
  if (!raw) return [];
  try {
    const parsed = JSON.parse(raw);
    return Array.isArray(parsed)
      ? parsed.filter(
          (s): s is ReasoningStep =>
            s && typeof s.text === 'string' && typeof s.step === 'string',
        )
      : [];
  } catch {
    return [{ at: '', step: 'error', text: `Unreadable ${REASONING_KEY}` }];
  }
}

/**
 * Reduces the Argo node map to the visible nodes, with edges that skip the
 * hidden ones (steps, step groups, the workflow root).
 */
export function toNodes(workflow: ArgoWorkflow): WorkflowNode[] {
  const all = workflow.status?.nodes ?? {};
  const visible = (id: string) => VISIBLE_TYPES.has(all[id]?.type ?? '');
  const visibleChildren = (id: string, seen = new Set<string>()): string[] =>
    (all[id]?.children ?? []).flatMap(child => {
      if (seen.has(child)) return [];
      seen.add(child);
      return visible(child) ? [child] : visibleChildren(child, seen);
    });
  return Object.values(all)
    .filter(node => visible(node.id))
    .map(node => ({
      id: node.id,
      displayName: node.displayName ?? node.name ?? node.id,
      type: node.type ?? '',
      phase: node.phase ?? 'Pending',
      children: visibleChildren(node.id),
      message: node.message,
    }));
}

function approvalNode(workflow: ArgoWorkflow) {
  return Object.values(workflow.status?.nodes ?? {}).find(
    node => node.displayName === APPROVAL_STEP && node.type === 'Suspend',
  );
}

function approvalOf(workflow?: ArgoWorkflow): Incident['approval'] {
  const node = workflow && approvalNode(workflow);
  if (!workflow || !node) return { required: false, state: 'none' };
  if (node.phase === 'Running' && workflow.status?.phase === 'Running') {
    return { required: true, state: 'pending' };
  }
  if (node.phase === 'Succeeded') return { required: true, state: 'approved' };
  return { required: true, state: 'cancelled' };
}

function created(workflow: ArgoWorkflow) {
  return workflow.status?.startedAt ?? workflow.metadata.creationTimestamp ?? '';
}

/** Joins the agent reasoning and the Argo Workflows of one service. */
export class RemediationService {
  constructor(
    private readonly options: {
      argo: ArgoClient;
      kubernetes: KubernetesClient;
      namespace: string;
    },
  ) {}

  /** Incidents of the service matched by `selector`, most recent first. */
  async listIncidents(selector: string): Promise<Incident[]> {
    const { argo, kubernetes, namespace } = this.options;
    const [workflows, configMaps] = await Promise.all([
      argo.listWorkflows(namespace, `${INCIDENT_LABEL},${selector}`),
      kubernetes.listConfigMaps(namespace, `${INCIDENT_LABEL},${selector}`),
    ]);

    const incidents = new Map<string, Incident>();
    const get = (id: string) => {
      let incident = incidents.get(id);
      if (!incident) {
        incident = {
          id,
          reasoning: [],
          approval: { required: false, state: 'none' },
        };
        incidents.set(id, incident);
      }
      return incident;
    };

    for (const configMap of configMaps) {
      const id = configMap.metadata.labels?.[INCIDENT_LABEL];
      if (!id) continue;
      const incident = get(id);
      incident.service = configMap.metadata.labels?.app;
      incident.reasoning = parseReasoning(configMap);
    }

    // When the agent submitted several workflows, show the latest one.
    const latest = [...workflows].sort((a, b) =>
      created(a).localeCompare(created(b)),
    );
    for (const workflow of latest) {
      const id = workflow.metadata.labels?.[INCIDENT_LABEL];
      if (!id) continue;
      const incident = get(id);
      incident.service ??= workflow.metadata.labels?.app;
      incident.workflow = {
        name: workflow.metadata.name,
        phase: workflow.status?.phase ?? 'Pending',
        startedAt: workflow.status?.startedAt,
        finishedAt: workflow.status?.finishedAt,
        nodes: toNodes(workflow),
      };
      incident.approval = approvalOf(workflow);
    }

    const at = (incident: Incident) =>
      incident.workflow?.startedAt ?? incident.reasoning[0]?.at ?? '';
    return [...incidents.values()].sort((a, b) => at(b).localeCompare(at(a)));
  }

  /**
   * Resumes (approve) or stops (cancel) the workflow of an incident that waits
   * on its `human-approval` step. Only workflows matched by the service
   * selector are considered.
   */
  async decide(
    selector: string,
    incidentId: string,
    decision: Decision,
    actor: string,
  ): Promise<{ workflow: string }> {
    if (!INCIDENT_ID.test(incidentId)) {
      throw new InputError(`Invalid incident id '${incidentId}'`);
    }
    const { argo, namespace } = this.options;
    const workflows = await argo.listWorkflows(
      namespace,
      `${INCIDENT_LABEL}=${incidentId},${selector}`,
    );
    const waiting = workflows.find(w => approvalOf(w).state === 'pending');
    if (!waiting) {
      if (workflows.length === 0) {
        throw new NotFoundError(`No workflow for incident ${incidentId}`);
      }
      throw new ConflictError(
        `Incident ${incidentId} is not waiting for an approval`,
      );
    }
    const name = waiting.metadata.name;
    if (decision === 'approve') {
      await argo.resume(namespace, name, APPROVAL_STEP);
    } else {
      await argo.stop(namespace, name, `Cancelled in Backstage by ${actor}`);
    }
    return { workflow: name };
  }
}
