import { reduceGraph, type MemoryGraph } from "./graph.js";
import { scopeSchema, type MemoryEvent } from "./protocol.js";

/*
 * The linked view over every scope. A relation may name an entity in another
 * scope as `scope#name`; this is a naming convention inside existing v1 events,
 * so peers and servers that predate it replicate it unchanged. Mentions are
 * derived from observation text on every read and never stored.
 */
export interface NodeRef { scope: string; name: string; }
export interface NetworkEdge { from: NodeRef; to: NodeRef; relationType: string; derived: boolean; }
export interface NetworkNode extends NodeRef { entityType: string | null; observations: string[]; }
export interface Network { nodes: Map<string, NetworkNode>; edges: NetworkEdge[]; }
export interface Exploration { nodes: (NetworkNode & { distance: number })[]; edges: NetworkEdge[]; truncated: boolean; }

export const MENTIONS = "mentions";
// Short names are too ambiguous to link, more so in another project's text.
const MIN_MENTION = 3;
const MIN_FOREIGN_MENTION = 5;

export const nodeKey = ({ scope, name }: NodeRef): string => `${scope}#${name}`;

export function resolveRef(scope: string, name: string): NodeRef {
  const separator = name.indexOf("#");
  if (separator > 0 && separator < name.length - 1) {
    const foreign = scopeSchema.safeParse(name.slice(0, separator));
    if (foreign.success) return { scope: foreign.data, name: name.slice(separator + 1).trim() };
  }
  return { scope, name };
}

// Whole tokens only: `ume` must not match inside `ume-bluetooth`.
const tokens = (text: string): string[] => text.normalize("NFC").toLowerCase().match(/[\p{L}\p{N}_-]+/gu) ?? [];

function addNodes(nodes: Map<string, NetworkNode>, scope: string, graph: MemoryGraph): void {
  for (const { name, entityType } of graph.entities) nodes.set(nodeKey({ scope, name }), { scope, name, entityType, observations: [] });
  for (const assertion of graph.assertions) {
    if (assertion.kind !== "observation.add") continue;
    const { entity: name, text } = assertion.data;
    const key = nodeKey({ scope, name });
    const node = nodes.get(key) ?? { scope, name, entityType: null, observations: [] };
    if (!node.observations.includes(text)) node.observations.push(text);
    nodes.set(key, node);
  }
}

function mentionEdges(nodes: Map<string, NetworkNode>, linked: Set<string>): NetworkEdge[] {
  const byFirstToken = new Map<string, { node: NetworkNode; rest: string[] }[]>();
  for (const node of nodes.values()) {
    const [first, ...rest] = tokens(node.name);
    if (first === undefined || node.name.length < MIN_MENTION) continue;
    byFirstToken.set(first, [...byFirstToken.get(first) ?? [], { node, rest }]);
  }
  const edges: NetworkEdge[] = [];
  for (const source of nodes.values()) {
    for (const text of source.observations) {
      const words = tokens(text);
      words.forEach((word, index) => {
        for (const { node, rest } of byFirstToken.get(word) ?? []) {
          if (node === source || !rest.every((token, offset) => words[index + 1 + offset] === token)) continue;
          if (node.scope !== source.scope) {
            // A project's own entity of that name wins over another project's.
            if (node.name.length < MIN_FOREIGN_MENTION || nodes.has(nodeKey({ scope: source.scope, name: node.name }))) continue;
          }
          const pair = `${nodeKey(source)}\n${nodeKey(node)}`;
          if (linked.has(pair)) continue;
          linked.add(pair);
          edges.push({ from: { scope: source.scope, name: source.name }, to: { scope: node.scope, name: node.name }, relationType: MENTIONS, derived: true });
        }
      });
    }
  }
  return edges;
}

export function buildNetwork(events: readonly MemoryEvent[]): Network {
  const nodes = new Map<string, NetworkNode>();
  const edges: NetworkEdge[] = [];
  const linked = new Set<string>();
  for (const scope of [...new Set(events.map((event) => event.scope))].sort()) {
    const graph = reduceGraph(events.filter((event) => event.scope === scope), scope);
    addNodes(nodes, scope, graph);
    for (const relation of graph.relations) {
      const from = resolveRef(scope, relation.from);
      const to = resolveRef(scope, relation.to);
      edges.push({ from, to, relationType: relation.relationType, derived: false });
      linked.add(`${nodeKey(from)}\n${nodeKey(to)}`);
    }
  }
  return { nodes, edges: [...edges, ...mentionEdges(nodes, linked)] };
}

/** Breadth-first, nearest first, stated links before derived mentions. */
export function explore(network: Network, start: NodeRef, options: {
  direction: "out" | "in" | "both"; depth: number; limit: number; relationType?: string | undefined;
}): Exploration {
  const adjacent = new Map<string, NodeRef[]>();
  const connect = (from: NodeRef, to: NodeRef): void => {
    adjacent.set(nodeKey(from), [...adjacent.get(nodeKey(from)) ?? [], to]);
  };
  const edges = network.edges.filter((edge) => options.relationType === undefined || edge.relationType === options.relationType);
  for (const edge of edges) {
    if (options.direction !== "in") connect(edge.from, edge.to);
    if (options.direction !== "out") connect(edge.to, edge.from);
  }
  const distances = new Map([[nodeKey(start), 0]]);
  const found: (NetworkNode & { distance: number })[] = [];
  const visit = (ref: NodeRef, distance: number): void => {
    found.push({ ...network.nodes.get(nodeKey(ref)) ?? { ...ref, entityType: null, observations: [] }, distance });
  };
  visit(start, 0);
  let truncated = false;
  for (let index = 0; index < found.length; index += 1) {
    const current = found[index];
    if (!current || current.distance >= options.depth) continue;
    for (const next of adjacent.get(nodeKey(current)) ?? []) {
      if (distances.has(nodeKey(next))) continue;
      if (found.length >= options.limit) { truncated = true; continue; }
      distances.set(nodeKey(next), current.distance + 1);
      visit(next, current.distance + 1);
    }
  }
  return {
    nodes: found, truncated,
    edges: edges.filter((edge) => distances.has(nodeKey(edge.from)) && distances.has(nodeKey(edge.to))),
  };
}
