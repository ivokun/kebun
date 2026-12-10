import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFile, stat, writeFile } from 'node:fs/promises';
import path from 'node:path';
import test from 'node:test';
import { EndpointAddr, EndpointId, presetMinimal } from '@number0/iroh';
import { IrohClient, IrohGateway, generateSecretKey, loopbackServerUrl, parseEndpointId, parseSecretKey } from '../dist/iroh.js';
import { syncOnce } from '../dist/sync.js';
import { ACCOUNT, ACTOR_A, ACTOR_B, entity } from './fixtures/events.js';
import { localStore } from './fixtures/local.js';
import { ephemeralPostgres } from './fixtures/postgres.js';
import { exited, remoteServer, spawnCli } from './fixtures/process.js';
import { cleanup, cliPath, run, temporaryDirectory } from './fixtures/resources.js';
import { TOKEN_A, TOKEN_B, tokenFile } from './fixtures/sync.js';

// Loopback only: no relays or public discovery, so this runs without a network.
const preset = (builder) => { presetMinimal(builder); builder.bindAddr('127.0.0.1:0'); };
const tokenHash = (token) => createHash('sha256').update(token).digest('hex');
const URL_ = 'https://iroh.invalid';

async function gatewayFor(t, serverUrl, secretKey = parseSecretKey(generateSecretKey().secret)) {
  const gateway = await IrohGateway.start({ secretKey, serverUrl, preset });
  cleanup(t, () => gateway.close());
  return gateway;
}
function clientFor(t, gateway, id = gateway.id) {
  const addresses = gateway.boundSockets().filter((address) => address.startsWith('127.'));
  const client = new IrohClient(() => new EndpointAddr(EndpointId.fromString(id), null, addresses), preset);
  cleanup(t, () => client.close());
  return client;
}

test('two devices synchronize through the Iroh gateway, which survives a restart and never bypasses authentication', { timeout: 120_000 }, async (t) => {
  const postgres = await ephemeralPostgres(t);
  const databaseFile = path.join(postgres.directory, 'database-url');
  const devicesFile = path.join(postgres.directory, 'devices.json');
  await writeFile(databaseFile, postgres.databaseUrl, { mode: 0o600 });
  await writeFile(devicesFile, JSON.stringify([
    { accountId: ACCOUNT, actorId: ACTOR_A, tokenHash: tokenHash(TOKEN_A) },
    { accountId: ACCOUNT, actorId: ACTOR_B, tokenHash: tokenHash(TOKEN_B) },
  ]), { mode: 0o600 });
  const server = await remoteServer(t, ['--database-url-file', databaseFile, '--devices-file', devicesFile]);
  const secretKey = parseSecretKey(generateSecretKey().secret);
  let gateway = await gatewayFor(t, server.url, secretKey);
  const a = await localStore(t);
  const b = await localStore(t, { actorId: ACTOR_B });
  const files = [await tokenFile(a.directory, TOKEN_A), await tokenFile(b.directory, TOKEN_B)];
  let clients = [clientFor(t, gateway), clientFor(t, gateway)];
  const sync = (index) => syncOnce([a, b][index].store, { url: URL_, tokenFile: files[index], fetchImpl: clients[index].fetch });

  await a.store.appendLocal(Array.from({ length: 100 }, (_, index) => entity(5000 + index, `Fact ${index} ünïcode`)));
  await b.store.appendLocal([entity(5200, 'From B', 'project', { actorId: ACTOR_B })]);
  await sync(0);
  await sync(1);
  await sync(0);
  assert.deepEqual(await a.store.readEvents(), await b.store.readEvents());
  assert.equal((await a.store.readEvents()).length, 101);
  assert.equal((await a.store.status()).pendingCount, 0);

  await t.test('an unknown token is rejected and pending events are retained', async () => {
    await b.store.appendLocal([entity(5201, 'Pending', 'project', { actorId: ACTOR_B })]);
    const wrong = await tokenFile(b.directory, 'revoked-test-only-token');
    await assert.rejects(syncOnce(b.store, { url: URL_, tokenFile: wrong, fetchImpl: clients[1].fetch }), { code: 'unauthorized' });
    assert.equal((await b.store.status()).pendingCount, 1);
    await tokenFile(b.directory, TOKEN_B);
    await sync(1);
    assert.equal((await b.store.status()).pendingCount, 0, 'a closed connection is re-established');
  });

  await t.test('only the sync API is reachable and malformed frames are refused', async () => {
    const client = clientFor(t, gateway);
    assert.equal((await client.fetch(`${URL_}/metrics`, { headers: { authorization: `Bearer ${TOKEN_A}` } })).status, 404);
    assert.equal((await client.fetch(`${URL_}/v1/sync/push`, { method: 'POST', body: '{bad', headers: { authorization: `Bearer ${TOKEN_A}` } })).status, 400);
  });

  await t.test('a different key at the same address is refused', async () => {
    const impostor = clientFor(t, gateway, generateSecretKey().endpointId);
    await assert.rejects(impostor.fetch(`${URL_}/v1/sync/info`, { signal: AbortSignal.timeout(5_000) }));
  });

  await t.test('an unavailable gateway leaves local writes working, and the client recovers', async () => {
    await gateway.close();
    await a.store.appendLocal([entity(5300, 'Offline')]);
    const unreachable = AbortSignal.timeout(3_000);
    await assert.rejects(syncOnce(a.store, { url: URL_, tokenFile: files[0], fetchImpl: clients[0].fetch, signal: unreachable }));
    assert.equal((await a.store.status()).pendingCount, 1);
    const id = gateway.id;
    gateway = await gatewayFor(t, server.url, secretKey);
    assert.equal(gateway.id, id, 'identity follows the key file');
    clients = [clientFor(t, gateway), clientFor(t, gateway)];
    await sync(0);
    assert.equal((await a.store.status()).pendingCount, 0);
  });
});

test('gateway configuration fails closed and the CLI manages its private key', { timeout: 60_000 }, async (t) => {
  for (const url of ['https://127.0.0.1:8790', 'http://example.invalid', 'http://0.0.0.0:8790', 'http://127.0.0.1:8790/x', 'http://localhost:8790', 'bad']) {
    assert.throws(() => loopbackServerUrl(url), url);
  }
  assert.throws(() => parseEndpointId('not-an-endpoint'));
  assert.throws(() => parseSecretKey('abc'));

  const directory = await temporaryDirectory(t, 'iroh');
  const keyFile = path.join(directory, 'key');
  const { stdout } = await run(process.execPath, [cliPath, 'iroh-keygen', '--output', keyFile]);
  assert.equal((await stat(keyFile)).mode & 0o777, 0o600);
  assert.equal(parseSecretKey(await readFile(keyFile, 'utf8')).public().toString(), stdout.trim());
  await run(process.execPath, [cliPath, 'iroh-keygen', '--output', keyFile], { expectedExitCodes: [1] });

  const base = ['daemon', '--state-dir', path.join(directory, 'state'), '--socket', path.join(directory, 's.sock'), '--account-id', ACCOUNT, '--actor-id', ACTOR_A];
  for (const extra of [
    ['--iroh-endpoint', stdout.trim()],
    ['--iroh-endpoint', 'bad', '--token-file', path.join(directory, 't')],
    ['--iroh-endpoint', stdout.trim(), '--sync-url', 'https://memory.example.invalid', '--token-file', path.join(directory, 't')],
  ]) assert.notEqual((await exited(spawnCli(t, [...base, ...extra]))).code, 0);
});
