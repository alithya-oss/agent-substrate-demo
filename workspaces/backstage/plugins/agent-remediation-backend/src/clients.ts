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
  NotAllowedError,
  NotFoundError,
  ResponseError,
} from '@backstage/errors';

/** Minimal shapes of the Argo and Kubernetes objects read by the plugin. */
export type ArgoNode = {
  id: string;
  name?: string;
  displayName?: string;
  type?: string;
  phase?: string;
  children?: string[];
  message?: string;
};

export type ArgoWorkflow = {
  metadata: {
    name: string;
    namespace?: string;
    labels?: Record<string, string>;
    creationTimestamp?: string;
  };
  spec?: { suspend?: boolean; shutdown?: string };
  status?: {
    phase?: string;
    startedAt?: string;
    finishedAt?: string;
    nodes?: Record<string, ArgoNode>;
  };
};

export type ConfigMap = {
  metadata: { name: string; labels?: Record<string, string> };
  data?: Record<string, string>;
};

type Endpoint = { baseUrl: string; token: string };

async function call<T>(
  endpoint: Endpoint,
  path: string,
  init?: { method?: string; body?: unknown },
): Promise<T> {
  const response = await fetch(`${endpoint.baseUrl.replace(/\/+$/, '')}${path}`, {
    method: init?.method ?? 'GET',
    headers: {
      Authorization: `Bearer ${endpoint.token}`,
      ...(init?.body ? { 'Content-Type': 'application/json' } : {}),
    },
    body: init?.body ? JSON.stringify(init.body) : undefined,
  });
  if (response.status === 401 || response.status === 403) {
    // The ServiceAccount token is not allowed to do this (RBAC).
    throw new NotAllowedError(`${init?.method ?? 'GET'} ${path} refused`);
  }
  if (response.status === 404) {
    throw new NotFoundError(`${path} not found`);
  }
  if (!response.ok) {
    throw await ResponseError.fromResponse(response);
  }
  return (await response.json()) as T;
}

/**
 * Client of the Argo Workflows server API. The server runs with
 * `--auth-mode=client`, so the token decides what is allowed.
 */
export class ArgoClient {
  constructor(private readonly endpoint: Endpoint) {}

  async listWorkflows(namespace: string, labelSelector: string) {
    const query = new URLSearchParams({
      'listOptions.labelSelector': labelSelector,
    });
    const list = await call<{ items?: ArgoWorkflow[] | null }>(
      this.endpoint,
      `/api/v1/workflows/${encodeURIComponent(namespace)}?${query}`,
    );
    return list.items ?? [];
  }

  async resume(namespace: string, name: string, nodeDisplayName: string) {
    await call(this.endpoint, this.path(namespace, name, 'resume'), {
      method: 'PUT',
      body: {
        namespace,
        name,
        nodeFieldSelector: `displayName=${nodeDisplayName}`,
      },
    });
  }

  async stop(namespace: string, name: string, message: string) {
    await call(this.endpoint, this.path(namespace, name, 'stop'), {
      method: 'PUT',
      body: { namespace, name, message },
    });
  }

  private path(namespace: string, name: string, action: string) {
    return `/api/v1/workflows/${encodeURIComponent(namespace)}/${encodeURIComponent(name)}/${action}`;
  }
}

/** Read-only client of the Kubernetes API, for the reasoning ConfigMaps. */
export class KubernetesClient {
  constructor(private readonly endpoint: Endpoint) {}

  async listConfigMaps(namespace: string, labelSelector: string) {
    const query = new URLSearchParams({ labelSelector });
    const list = await call<{ items?: ConfigMap[] }>(
      this.endpoint,
      `/api/v1/namespaces/${encodeURIComponent(namespace)}/configmaps?${query}`,
    );
    return list.items ?? [];
  }
}
