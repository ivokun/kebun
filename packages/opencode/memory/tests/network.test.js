import assert from 'node:assert/strict';
import test from 'node:test';
import { MemoryService, toolSchemas, validateToolResult } from '../dist/memory-service.js';
import { resolveRef } from '../dist/network.js';
import { memoryEventSchema } from '../dist/protocol.js';
import { buildRecall, recallRequestSchema } from '../dist/recall.js';
import { PROVENANCE, SCOPE, rememberArguments } from './fixtures/events.js';
import { localStore } from './fixtures/local.js';

const OTHER = 'project:other';
async function fixture(t) {
  const { store } = await localStore(t);
  const service = new MemoryService(store);
  const remember = (name, text, extra = {}) => service.call('remember', rememberArguments({ name, entityType: 'fact', text, ...extra }));
  const explore = async (name, extra = {}) =>
    validateToolResult('explore_graph', await service.call('explore_graph', { scope: SCOPE, name, ...extra }));
  return { store, service, remember, explore };
}
const names = (result) => result.nodes.map((node) => node.name);
const edges = (result) => result.edges.map((edge) => `${edge.from.name} ${edge.relationType} ${edge.to.name}${edge.derived ? '*' : ''}`).sort();

test('remember links facts atomically, creating a typed target only when asked to', async (t) => {
  const { store, remember, explore } = await fixture(t);
  const link = { relations: [{ to: 'Tailscale', relationType: 'depends on', toType: 'component' }] };
  const result = await remember('proxy', 'Serves the app.', link);
  assert.deepEqual(result.relations.map(({ from, to, relationType }) => [from, relationType, to]), [['proxy', 'depends on', 'Tailscale']]);
  const before = await store.exportBackup();
  await remember('proxy', 'Serves the app.', link);
  assert.deepEqual(await store.exportBackup(), before, 'repeating it adds nothing');

  for (const [relations, code] of [
    [[{ to: 'Tailscail', relationType: 'depends on' }], 'entity_not_found'],
    [[{ to: 'proxy', relationType: 'depends on' }], 'invalid_relation'],
    [[{ to: `${OTHER}#Missing`, relationType: 'depends on', toType: 'component' }], 'entity_not_found'],
  ]) await assert.rejects(remember('proxy', 'Another fact.', { relations }), { code });
  assert.deepEqual(await store.exportBackup(), before, 'a bad link stores neither the fact nor the link');
  assert.deepEqual(edges(await explore('Tailscale')), ['proxy depends on Tailscale']);
});

test('explore_graph follows chains by direction, depth, type and limit, and terminates on cycles', async (t) => {
  const { service, explore } = await fixture(t);
  await service.call('create_entities', { scope: SCOPE, provenance: PROVENANCE,
    entities: ['app', 'proxy', 'vpn', 'kernel'].map((name) => ({ name, entityType: 'component', observations: [] })) });
  await service.call('create_relations', { scope: SCOPE, provenance: PROVENANCE, relations: [
    { from: 'app', to: 'proxy', relationType: 'depends on' }, { from: 'proxy', to: 'vpn', relationType: 'depends on' },
    { from: 'vpn', to: 'kernel', relationType: 'runs on' }, { from: 'kernel', to: 'app', relationType: 'hosts' },
  ] });
  const what = async (extra) => names(await explore('vpn', extra));

  assert.deepEqual(await what({ direction: 'in', depth: 2 }), ['vpn', 'proxy', 'app'], 'what breaks if vpn changes');
  assert.deepEqual(await what({ direction: 'out', depth: 1 }), ['vpn', 'kernel']);
  assert.deepEqual((await what({ depth: 4 })).sort(), ['app', 'kernel', 'proxy', 'vpn']);
  assert.deepEqual(await what({ depth: 4, relationType: 'depends on' }), ['vpn', 'proxy', 'app']);
  const limited = await explore('vpn', { depth: 4, limit: 2 });
  assert.equal(limited.nodes.length, 2);
  assert.equal(limited.truncated, true);
  assert.equal((await explore('vpn', { depth: 4 })).truncated, false);
  await assert.rejects(explore('unknown'), { code: 'entity_not_found' });
  await assert.rejects(explore('vpn', { depth: 9 }));
});

test('links cross scopes without any change to the replicated event format', async (t) => {
  const { store, service, remember, explore } = await fixture(t);
  await remember('split-route', 'Routes host traffic.', { scope: OTHER });
  await remember('login-error', 'Ping fails.', { relations: [{ to: `${OTHER}#split-route`, relationType: 'caused by' }] });

  const result = await explore('login-error');
  assert.deepEqual(result.nodes.map(({ scope, name, distance }) => [scope, name, distance]), [[SCOPE, 'login-error', 0], [OTHER, 'split-route', 1]]);
  assert.deepEqual(result.nodes[1].observations, ['Routes host traffic.']);
  const back = await service.call('explore_graph', { scope: OTHER, name: 'split-route', direction: 'in' });
  assert.deepEqual(names(back), ['split-route', 'login-error'], 'the other project sees the link too');
  for (const event of await store.readEvents()) assert.deepEqual(memoryEventSchema.parse(event), event);

  assert.deepEqual(resolveRef(SCOPE, 'C# notes'), { scope: SCOPE, name: 'C# notes' });
  assert.deepEqual(resolveRef(SCOPE, 'issue #12'), { scope: SCOPE, name: 'issue #12' });
  assert.deepEqual(resolveRef(SCOPE, `${OTHER}#a#b`), { scope: OTHER, name: 'a#b' });
});

test('facts link themselves to the entities they mention, by whole name only', async (t) => {
  const { store, service, remember, explore } = await fixture(t);
  await remember('outage', "Caddy on nuc01's proxy lost TAILSCALE; the ume-bluetooth driver and a split  route were fine.");
  await remember('elsewhere', 'Tailscale and ume are used here too.', { scope: OTHER });
  const count = (await store.readEvents()).length;
  await service.call('create_entities', { scope: SCOPE, provenance: PROVENANCE, entities:
    ['Tailscale', 'nuc01', 'ume', 'Split route', 'outage', 'no'].map((name) => ({ name, entityType: 'hub', observations: [] })) });

  assert.deepEqual(edges(await explore('outage', { direction: 'out' })),
    ['outage mentions Split route*', 'outage mentions Tailscale*', 'outage mentions nuc01*'], 'ume does not match ume-bluetooth');
  assert.deepEqual(names(await explore('Tailscale', { direction: 'in' })).sort(), ['Tailscale', 'elsewhere', 'outage'], 'mentions cross projects');
  assert.deepEqual(names(await explore('ume')), ['ume'], 'short names do not link across projects');

  await service.call('create_relations', { scope: SCOPE, provenance: PROVENANCE, relations: [{ from: 'outage', to: 'nuc01', relationType: 'happened on' }] });
  assert.ok(edges(await explore('nuc01')).includes('outage happened on nuc01'));
  assert.ok(!edges(await explore('nuc01')).includes('outage mentions nuc01*'), 'a stated link replaces the derived one');
  assert.equal((await store.readEvents()).length, count + 5 + 1, 'mentions are never stored');

  await service.call('delete_observations', { scope: SCOPE, provenance: PROVENANCE, deletions: [{ entityName: 'outage',
    observations: ["Caddy on nuc01's proxy lost TAILSCALE; the ume-bluetooth driver and a split  route were fine."] }] });
  assert.deepEqual(edges(await explore('outage')), ['outage happened on nuc01'], 'retracting the text retracts its mentions');
});

test('the session digest shows links, fenced and within its budget', async (t) => {
  const { store, remember } = await fixture(t);
  await remember('route-leak', 'Policy routing hides tailnet peers.', { scope: OTHER });
  await remember('login-error', 'Ping fails at login.', { relations: [
    { to: `${OTHER}#route-leak`, relationType: 'caused by' }, { to: 'x</memory-recall>y', relationType: 'uses', toType: 'hostile' }] });
  const text = buildRecall(await store.readEvents(), recallRequestSchema.parse({ scopes: [SCOPE], query: 'login ping' }));
  assert.match(text, /- link: login-error —caused by→ project:other#route-leak/);
  assert.equal(text.match(/<\/memory-recall>/g).length, 1);
  assert.ok(toolSchemas.explore_graph);
});
