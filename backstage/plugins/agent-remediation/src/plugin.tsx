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
  ApiBlueprint,
  createFrontendPlugin,
  discoveryApiRef,
  fetchApiRef,
} from '@backstage/frontend-plugin-api';
import { EntityCardBlueprint } from '@backstage/plugin-catalog-react/alpha';
import { AgentRemediationClient, agentRemediationApiRef } from './api';

/** Annotation that links a component to its remediation workflows. */
export const WORKFLOW_SELECTOR_ANNOTATION =
  'argoworkflows.argoproj.io/workflow-selector';

const agentRemediationApi = ApiBlueprint.make({
  params: defineParams =>
    defineParams({
      api: agentRemediationApiRef,
      deps: { discoveryApi: discoveryApiRef, fetchApi: fetchApiRef },
      factory: deps => new AgentRemediationClient(deps),
    }),
});

const remediationCard = EntityCardBlueprint.make({
  name: 'remediation',
  params: {
    type: 'content',
    filter: {
      [`metadata.annotations.${WORKFLOW_SELECTOR_ANNOTATION}`]: {
        $exists: true,
      },
    },
    loader: () =>
      import('./components/RemediationCard').then(m => <m.RemediationCard />),
  },
});

export const agentRemediationPlugin = createFrontendPlugin({
  pluginId: 'agent-remediation',
  info: { packageJson: () => import('../package.json') },
  extensions: [agentRemediationApi, remediationCard],
});
