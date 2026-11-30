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
export interface Config {
  agentRemediation?: {
    /** Namespace of the remediation workflows and reasoning ConfigMaps. Default: remediation */
    namespace?: string;
    argoWorkflows: {
      /** Argo Workflows server, running with --auth-mode=client. */
      baseUrl: string;
      /**
       * Token of the `backstage` ServiceAccount.
       * @visibility secret
       */
      token: string;
    };
    kubernetes?: {
      /** Kubernetes API. Default: https://kubernetes.default.svc */
      baseUrl?: string;
      /**
       * Token for the Kubernetes API. Default: the Argo token.
       * @visibility secret
       */
      token?: string;
    };
  };
}
