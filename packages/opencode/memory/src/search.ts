import type { MemoryGraph } from "./graph.js";

const stopWords = new Set(["a", "an", "and", "are", "as", "at", "be", "by", "can", "do", "does", "for", "from", "how", "i", "in", "is",
  "it", "me", "my", "of", "on", "or", "please", "that", "the", "this", "to", "was", "we", "what", "when", "where", "why", "with", "you",
  "ada", "apa", "dan", "dari", "di", "itu", "ini", "ke", "untuk", "yang"]);
const MAX_TERMS = 64;
const NAME_WEIGHT = 3;
// Weak incidental matches in a long query are noise next to a strong hit.
const RELATIVE_FLOOR = 0.2;

interface Document { weights: Map<string, number>; texts: string[]; }

const fold = (text: string): string => text.normalize("NFC").toLowerCase();
const tokenize = (text: string): string[] => fold(text).match(/[\p{L}\p{N}]+/gu) ?? [];

function queryTerms(query: string): string[] {
  const unique = [...new Set(tokenize(query))];
  const meaningful = unique.filter((term) => !stopWords.has(term));
  return (meaningful.length > 0 ? meaningful : unique).slice(0, MAX_TERMS);
}

/** Exact words count most; shared prefixes cover plurals and other inflections. */
function similarity(term: string, token: string): number {
  if (term === token) return 1;
  if (term.length >= 3 && token.startsWith(term)) return 0.6;
  if (token.length >= 4 && term.startsWith(token)) return 0.5;
  return 0;
}

function documents(graph: MemoryGraph): Map<string, Document> {
  const result = new Map<string, Document>();
  const add = (entity: string, text: string, weight: number): void => {
    const document = result.get(entity) ?? { weights: new Map<string, number>(), texts: [] };
    for (const token of tokenize(text)) document.weights.set(token, (document.weights.get(token) ?? 0) + weight);
    document.texts.push(fold(text));
    result.set(entity, document);
  };
  // Concurrent assertions remain searchable even if their entity declaration
  // was observed-removed; recall must not invent replacement declarations.
  for (const assertion of graph.assertions) {
    if (assertion.kind === "entity.add") {
      add(assertion.data.name, assertion.data.name, NAME_WEIGHT);
      add(assertion.data.name, assertion.data.entityType, 1);
    } else if (assertion.kind === "observation.add") {
      add(assertion.data.entity, assertion.data.text, 1);
    } else {
      const { from, to, relationType } = assertion.data;
      for (const end of [from, to]) for (const text of [from, to, relationType]) add(end, text, 1);
    }
  }
  return result;
}

/** Entity names, best match first. Any query word may match; rare words count most. */
export function rankEntities(graph: MemoryGraph, query: string, limit: number): string[] {
  const corpus = documents(graph);
  const phrase = fold(query).trim();
  const terms = queryTerms(query);
  const matches = new Map<string, Map<string, number>>();
  const frequency = new Map<string, number>();
  for (const [name, document] of corpus) {
    const matched = new Map<string, number>();
    for (const term of terms) {
      let strength = 0;
      for (const [token, weight] of document.weights) strength += similarity(term, token) * weight;
      if (strength === 0) continue;
      matched.set(term, strength);
      frequency.set(term, (frequency.get(term) ?? 0) + 1);
    }
    matches.set(name, matched);
  }
  const rarity = (term: string): number => Math.log(1 + corpus.size / (frequency.get(term) ?? corpus.size));
  const phraseBonus = 1 + terms.reduce((sum, term) => sum + rarity(term), 0);
  const scored = [...corpus].map(([name, document]) => {
    let score = document.texts.some((text) => text.includes(phrase)) ? phraseBonus : 0;
    // Saturate repeated words so long entries do not win merely by length.
    for (const [term, strength] of matches.get(name) ?? []) score += rarity(term) * strength / (strength + 1);
    return { name, score };
  }).filter(({ score }) => score > 0)
    .sort((left, right) => right.score - left.score || (left.name < right.name ? -1 : 1));
  const floor = (scored[0]?.score ?? 0) * RELATIVE_FLOOR;
  return scored.filter(({ score }) => score >= floor).slice(0, limit).map(({ name }) => name);
}
