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
/** One reasoning step written by the agent in `reasoning.json`. */
export type ReasoningStep = {
  at: string;
  step: string;
  text: string;
};

/** One node of the Argo Workflow DAG, reduced to what the card draws. */
export type WorkflowNode = {
  id: string;
  displayName: string;
  type: string;
  phase: string;
  children: string[];
  message?: string;
};

export type ApprovalState = 'pending' | 'approved' | 'cancelled' | 'none';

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
  approval: { required: boolean; state: ApprovalState };
};

export type Decision = 'approve' | 'cancel';
