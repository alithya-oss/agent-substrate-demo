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
import { layout, NODE_WIDTH } from './layout';

describe('layout', () => {
  it('puts each step one column after its parents', () => {
    const graph = layout([
      { id: 'a', displayName: 'a', type: 'Pod', phase: 'Succeeded', children: ['b', 'c'] },
      { id: 'b', displayName: 'b', type: 'Pod', phase: 'Running', children: ['d'] },
      { id: 'c', displayName: 'c', type: 'Pod', phase: 'Running', children: ['d'] },
      { id: 'd', displayName: 'd', type: 'Pod', phase: 'Pending', children: [] },
    ]);
    const x = Object.fromEntries(graph.nodes.map(n => [n.id, n.x]));
    expect(x.a).toBe(0);
    expect(x.b).toBe(x.c);
    expect(x.b).toBeGreaterThan(x.a + NODE_WIDTH - 1);
    expect(x.d).toBeGreaterThan(x.b);
    expect(graph.nodes.filter(n => n.x === x.b).map(n => n.y)).toEqual([0, 50]);
  });
});
