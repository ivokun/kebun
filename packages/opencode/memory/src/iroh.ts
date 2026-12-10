import { Endpoint, EndpointAddr, EndpointId, presetN0, SecretKey, type Connection, type EndpointBuilder, type Incoming } from "@number0/iroh";
import { MemoryError } from "./errors.js";
import { MAX_PUSH_BYTES, MAX_SYNC_RESPONSE_BYTES } from "./protocol.js";

/*
 * Iroh carries the existing HTTP sync API unchanged. Each request is one QUIC
 * stream: a JSON header line, then the raw body; the reply is a status line,
 * then the raw body. The client pins the gateway's public key, and the sync
 * server behind the gateway still authenticates every device token.
 */
const ALPN = Array.from(Buffer.from("kebun-memory-sync/1"));
const ROUTES = new Map([["/v1/sync/info", "GET"], ["/v1/sync/push", "POST"], ["/v1/sync/pull", "POST"]]);
const MAX_HEADER = 16 * 1024;
const MAX_REQUEST = MAX_PUSH_BYTES + MAX_HEADER;
const MAX_CONNECTIONS = 16;
const REQUEST_TIMEOUT_MS = 30_000;
const IDLE_TIMEOUT_MS = 120_000;

export type Preset = (builder: EndpointBuilder) => void;

async function bindEndpoint(preset: Preset, secretKey?: SecretKey): Promise<Endpoint> {
  const builder = Endpoint.builder();
  preset(builder);
  if (secretKey) {
    builder.secretKey(secretKey.toBytes());
    builder.alpns([ALPN]);
  }
  return builder.bind();
}

function split(frame: Buffer, maxHeader: number): { header: string; body: Buffer } {
  const end = frame.subarray(0, maxHeader).indexOf(0x0a);
  if (end < 0) throw new MemoryError("invalid_request", 400, "Invalid frame.");
  return { header: frame.subarray(0, end).toString("utf8"), body: frame.subarray(end + 1) };
}

/** Native Iroh calls are not cancellable; the caller must also close the connection. */
async function within<T>(operation: Promise<T>, signal: AbortSignal): Promise<T> {
  signal.throwIfAborted();
  let abort: (() => void) | undefined;
  try {
    return await Promise.race([operation, new Promise<never>((_resolve, reject) => {
      abort = () => { reject(signal.reason instanceof Error ? signal.reason : new Error("aborted")); };
      signal.addEventListener("abort", abort, { once: true });
    })]);
  } finally {
    operation.catch(() => undefined);
    if (abort) signal.removeEventListener("abort", abort);
  }
}

export function parseEndpointId(value: string): string {
  try { return EndpointId.fromString(value).toString(); }
  catch { throw new MemoryError("invalid_sync_config", 400, "Invalid Iroh endpoint ID."); }
}

export function parseSecretKey(value: string): SecretKey {
  if (!/^[a-f0-9]{64}$/.test(value.trim())) throw new MemoryError("invalid_sync_config", 400, "Invalid Iroh secret key.");
  return SecretKey.fromBytes(Array.from(Buffer.from(value.trim(), "hex")));
}

export function generateSecretKey(): { secret: string; endpointId: string } {
  const key = SecretKey.generate();
  return { secret: Buffer.from(key.toBytes()).toString("hex"), endpointId: key.public().toString() };
}

/** A fetch implementation for one pinned gateway; endpoint and connection are reused. */
export class IrohClient {
  private endpoint: Promise<Endpoint> | undefined;
  private connection: Connection | undefined;

  constructor(private readonly target: () => EndpointAddr, private readonly preset: Preset = presetN0) {}

  static forEndpoint(id: string): IrohClient {
    const pinned = parseEndpointId(id);
    return new IrohClient(() => new EndpointAddr(EndpointId.fromString(pinned)));
  }

  readonly fetch: typeof fetch = async (input, init) => {
    const url = new URL(input instanceof Request ? input.url : input);
    const header = { route: url.pathname, authorization: new Headers(init?.headers).get("authorization") ?? "" };
    const payload = Buffer.from(`${JSON.stringify(header)}\n${typeof init?.body === "string" ? init.body : ""}`);
    const signal = init?.signal ?? AbortSignal.timeout(REQUEST_TIMEOUT_MS);
    try {
      const frame = await within(this.exchange(payload), signal);
      const { header: status, body } = split(frame, 16);
      if (!/^[2-5][0-9]{2}$/.test(status)) throw new Error("invalid status");
      return new Response(new Uint8Array(body), { status: Number(status), headers: { "content-type": "application/json" } });
    } catch (error) {
      this.drop();
      throw error;
    }
  };

  private async exchange(payload: Buffer): Promise<Buffer> {
    this.endpoint ??= bindEndpoint(this.preset).catch((error: unknown) => { this.endpoint = undefined; throw error; });
    const endpoint = await this.endpoint;
    if (!this.connection || this.connection.closeReason() !== null) {
      this.connection = await endpoint.connect(this.target(), ALPN);
    }
    const stream = await this.connection.openBi();
    await stream.send.writeAll(Array.from(payload));
    await stream.send.finish();
    return Buffer.from(await stream.recv.readToEnd(MAX_SYNC_RESPONSE_BYTES + MAX_HEADER));
  }

  private drop(): void {
    this.connection?.close(0n, []);
    this.connection = undefined;
  }

  async close(): Promise<void> {
    this.drop();
    const endpoint = await this.endpoint?.catch(() => undefined);
    this.endpoint = undefined;
    await endpoint?.close();
  }
}

export function loopbackServerUrl(value: string): URL {
  let url: URL;
  try { url = new URL(value); } catch { throw new MemoryError("unsafe_server", 400, "Invalid sync server URL."); }
  if (url.protocol !== "http:" || !/^(127(?:\.[0-9]{1,3}){3}|\[::1\])$/.test(url.hostname) || url.username || url.password
    || url.pathname !== "/" || url.search || url.hash) {
    throw new MemoryError("unsafe_server", 400, "The gateway only forwards to a numeric loopback HTTP server.");
  }
  return url;
}

/** Reachable by anyone who learns its ID, so it holds no credentials or data of its own. */
export class IrohGateway {
  private readonly connections = new Set<Connection>();
  private active = 0;

  private constructor(private readonly endpoint: Endpoint, private readonly server: URL) {}

  static async start(options: { secretKey: SecretKey; serverUrl: string; preset?: Preset }): Promise<IrohGateway> {
    const server = loopbackServerUrl(options.serverUrl);
    const gateway = new IrohGateway(await bindEndpoint(options.preset ?? presetN0, options.secretKey), server);
    void gateway.listen();
    return gateway;
  }

  get id(): string { return this.endpoint.id().toString(); }
  address(): EndpointAddr { return this.endpoint.addr(); }
  boundSockets(): string[] { return this.endpoint.boundSockets(); }

  private async listen(): Promise<void> {
    while (!this.endpoint.isClosed()) {
      const incoming = await this.endpoint.acceptNext().catch(() => null);
      if (!incoming) break;
      if (this.active >= MAX_CONNECTIONS) { await incoming.refuse().catch(() => undefined); continue; }
      this.active += 1;
      void this.serve(incoming).catch(() => undefined).finally(() => { this.active -= 1; });
    }
  }

  private async serve(incoming: Incoming): Promise<void> {
    const handshake = incoming.accept().then((accepting) => accepting.connect());
    // A handshake finishing after its deadline must not leave an orphan open.
    let expired = false;
    void handshake.then((late) => { if (expired) late.close(1n, []); }, () => undefined);
    const connection = await within(handshake, AbortSignal.timeout(REQUEST_TIMEOUT_MS))
      .catch((error: unknown) => { expired = true; throw error; });
    this.connections.add(connection);
    try {
      connection.setMaxConcurrentBiStreams(4n);
      connection.setMaxConcurrentUniStreams(0n);
      // Requests are sequential per client, and an unauthenticated peer loses its slot.
      for (;;) {
        const stream = await within(connection.acceptBi(), AbortSignal.timeout(IDLE_TIMEOUT_MS));
        const authorized = await within((async () => {
          const request = Buffer.from(await stream.recv.readToEnd(MAX_REQUEST));
          const reply = await this.forward(request);
          await stream.send.writeAll(Array.from(Buffer.concat([Buffer.from(`${reply.status}\n`), reply.body])));
          await stream.send.finish();
          // Wait for delivery before a rejected connection is closed.
          await stream.send.stopped();
          return reply.status !== 401;
        })(), AbortSignal.timeout(2 * REQUEST_TIMEOUT_MS));
        if (!authorized) return;
      }
    } finally {
      this.connections.delete(connection);
      connection.close(0n, []);
    }
  }

  private async forward(frame: Buffer): Promise<{ status: number; body: Buffer }> {
    const refuse = (status: number, code: string): { status: number; body: Buffer } =>
      ({ status, body: Buffer.from(JSON.stringify({ error: { code, message: "Request rejected." } })) });
    let route: string;
    let authorization: string;
    let body: Buffer;
    try {
      const parts = split(frame, MAX_HEADER);
      const header: unknown = JSON.parse(parts.header);
      if (typeof header !== "object" || header === null || !("route" in header) || typeof header.route !== "string"
        || !("authorization" in header) || typeof header.authorization !== "string") return refuse(400, "invalid_request");
      ({ route, authorization } = { route: header.route, authorization: header.authorization });
      body = parts.body;
    } catch { return refuse(400, "invalid_request"); }
    const method = ROUTES.get(route);
    if (!method) return refuse(404, "not_found");
    try {
      const response = await fetch(new URL(route, this.server), {
        method, redirect: "error", signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
        headers: { authorization, accept: "application/json", "content-type": "application/json" },
        ...(method === "POST" ? { body: new Uint8Array(body) } : {}),
      });
      return { status: response.status, body: Buffer.from(await response.arrayBuffer()) };
    } catch { return refuse(503, "network_unavailable"); }
  }

  async close(): Promise<void> {
    for (const connection of this.connections) connection.close(0n, []);
    await this.endpoint.close();
  }
}
