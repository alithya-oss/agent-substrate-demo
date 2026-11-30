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

export type PlacedNode = WorkflowNode & { x: number; y: number };

export const NODE_WIDTH = 132;
export const NODE_HEIGHT = 36;
const GAP_X = 36;
const GAP_Y = 14;

/**
 * Places the DAG nodes in columns by depth (longest path from a root), in a
 * left-to-right layout.
 */
export function layout(nodes: WorkflowNode[]) {
  const byId = new Map(nodes.map(n => [n.id, n]));
  const parents = new Map<string, string[]>();
  for (const node of nodes) {
    for (const child of node.children) {
      if (byId.has(child)) {
        parents.set(child, [...(parents.get(child) ?? []), node.id]);
      }
    }
  }
  const depth = new Map<string, number>();
  const depthOf = (id: string, stack = new Set<string>()): number => {
    const known = depth.get(id);
    if (known !== undefined) return known;
    if (stack.has(id)) return 0;
    stack.add(id);
    const value = Math.max(
      0,
      ...(parents.get(id) ?? []).map(p => depthOf(p, stack) + 1),
    );
    depth.set(id, value);
    return value;
  };
  const columns: WorkflowNode[][] = [];
  for (const node of nodes) {
    (columns[depthOf(node.id)] ??= []).push(node);
  }
  const placed: PlacedNode[] = columns.flatMap((column, i) =>
    (column ?? []).map((node, j) => ({
      ...node,
      x: i * (NODE_WIDTH + GAP_X),
      y: j * (NODE_HEIGHT + GAP_Y),
    })),
  );
  const rows = Math.max(1, ...columns.map(c => c?.length ?? 0));
  return {
    nodes: placed,
    width: Math.max(1, columns.length) * (NODE_WIDTH + GAP_X) - GAP_X,
    height: rows * (NODE_HEIGHT + GAP_Y) - GAP_Y,
  };
}
