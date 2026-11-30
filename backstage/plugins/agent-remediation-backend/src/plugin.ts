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
  coreServices,
  createBackendPlugin,
} from '@backstage/backend-plugin-api';
import { catalogServiceRef } from '@backstage/plugin-catalog-node';
import { ArgoClient, KubernetesClient } from './clients';
import { agentRemediationApprovePermission } from './permissions';
import { createRouter, notConfiguredRouter } from './router';
import { RemediationService } from './service';

/**
 * Backend of the agent remediation card: agent reasoning, Argo Workflow DAG
 * and the human approval of critical remediations.
 *
 * @public
 */
export const agentRemediationPlugin = createBackendPlugin({
  pluginId: 'agent-remediation',
  register(env) {
    env.registerInit({
      deps: {
        config: coreServices.rootConfig,
        logger: coreServices.logger,
        httpAuth: coreServices.httpAuth,
        httpRouter: coreServices.httpRouter,
        permissions: coreServices.permissions,
        permissionsRegistry: coreServices.permissionsRegistry,
        auditor: coreServices.auditor,
        catalog: catalogServiceRef,
      },
      async init(deps) {
        deps.permissionsRegistry.addPermissions([
          agentRemediationApprovePermission,
        ]);
        const config = deps.config.getOptionalConfig('agentRemediation');
        if (!config) {
          deps.logger.warn(
            'agentRemediation is not configured: the remediation card is disabled',
          );
          deps.httpRouter.use(notConfiguredRouter());
          return;
        }
        const argoConfig = config.getConfig('argoWorkflows');
        const argoToken = argoConfig.getString('token');
        const kubeConfig = config.getOptionalConfig('kubernetes');

        const service = new RemediationService({
          namespace: config.getOptionalString('namespace') ?? 'remediation',
          argo: new ArgoClient({
            baseUrl: argoConfig.getString('baseUrl'),
            token: argoToken,
          }),
          kubernetes: new KubernetesClient({
            baseUrl:
              kubeConfig?.getOptionalString('baseUrl') ??
              'https://kubernetes.default.svc',
            token: kubeConfig?.getOptionalString('token') ?? argoToken,
          }),
        });

        deps.httpRouter.use(
          await createRouter({
            httpAuth: deps.httpAuth,
            catalog: deps.catalog,
            permissions: deps.permissions,
            auditor: deps.auditor,
            service,
          }),
        );
      },
    });
  },
});
