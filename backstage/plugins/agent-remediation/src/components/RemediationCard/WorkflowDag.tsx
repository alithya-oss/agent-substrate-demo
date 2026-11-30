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
import { WorkflowNode } from '../../api';
import { layout, NODE_HEIGHT, NODE_WIDTH } from './layout';
import styles from './RemediationCard.module.css';

const PHASE_CLASS: Record<string, string> = {
  Succeeded: styles.succeeded,
  Running: styles.running,
  Failed: styles.failed,
  Error: styles.failed,
  Skipped: styles.skipped,
  Omitted: styles.skipped,
};

/** Argo Workflow DAG: one box per step, coloured by phase. */
export const WorkflowDag = ({ nodes }: { nodes: WorkflowNode[] }) => {
  const graph = layout(nodes);
  const byId = new Map(graph.nodes.map(n => [n.id, n]));
  return (
    <svg
      role="img"
      aria-label="Argo Workflow DAG"
      className={styles.dag}
      viewBox={`-2 -2 ${graph.width + 4} ${graph.height + 4}`}
      width={graph.width + 4}
      height={graph.height + 4}
    >
      {graph.nodes.flatMap(node =>
        node.children
          .map(id => byId.get(id))
          .filter(child => child !== undefined)
          .map(child => (
            <line
              key={`${node.id}-${child.id}`}
              className={styles.edge}
              x1={node.x + NODE_WIDTH}
              y1={node.y + NODE_HEIGHT / 2}
              x2={child.x}
              y2={child.y + NODE_HEIGHT / 2}
            />
          )),
      )}
      {graph.nodes.map(node => (
        <g key={node.id} transform={`translate(${node.x},${node.y})`}>
          <title>{`${node.displayName}: ${node.phase}${node.message ? ` (${node.message})` : ''}`}</title>
          <rect
            className={`${styles.node} ${PHASE_CLASS[node.phase] ?? styles.pending}`}
            width={NODE_WIDTH}
            height={NODE_HEIGHT}
            rx={6}
          />
          <text className={styles.label} x={NODE_WIDTH / 2} y={15}>
            {node.displayName}
          </text>
          <text className={styles.phase} x={NODE_WIDTH / 2} y={29}>
            {node.type === 'Suspend' && node.phase === 'Running'
              ? 'waiting'
              : node.phase}
          </text>
        </g>
      ))}
    </svg>
  );
};
