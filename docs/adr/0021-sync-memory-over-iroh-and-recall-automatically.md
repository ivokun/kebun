# ADR-0021: Sync Memory over Iroh and Recall It Automatically

- Status: Accepted (client and gateway built; hosts stay on HTTPS until the orbit001 gateway is deployed)
- Date: 2026-12-10
- Amends: [ADR-0019](0019-use-local-first-curated-opencode-memory.md) (transport only)

## Context

Synchronization reached orbit001 through a dedicated Tailscale node. The
operator wants it to work without Tailscale. Separately, recall was weak: a
search matched its whole query as one substring, ran only when the model chose
to, and nothing but policy kept credentials out of the log.

## Decision

- **Keep orbit001 as the always-on peer; replace only the transport.** Iroh
  connects peers that are online together. A pure ume↔sakura link would hold
  changes while either sleeps and drop the server-side copy. The sync protocol,
  event log, device tokens and PostgreSQL are unchanged.
- **A separate gateway process.** `kebun-memory iroh-gateway` accepts Iroh
  connections and forwards three allowlisted routes to the loopback sync
  server. It holds no database or device credentials, so the server keeps its
  loopback-only sandbox and only the gateway faces the internet.
- **Trust.** Clients pin the gateway's public key (`memorySync.irohEndpoint`);
  the server still authenticates each device's bearer token. Client keys are
  ephemeral and are not an identity.
- **Use n0's public discovery and relays.** Traffic is end-to-end encrypted.
  Relays can see IP addresses, timing and volume, and have no SLA. Sync is
  background work, so an outage only delays it.
- **Recall.** Search ranks entities by matching words. An OpenCode plugin adds
  a digest of at most 4,000 characters to each session, fetched once so that it
  does not defeat prompt caching, and fenced as data.
- **Reject credentials rather than mask them.** A silently altered fact is
  worse than an error the writer can correct. Deletion stays possible.
- **Stay in kebun.** The package is not split into its own repository.

## Consequences

Sync needs no VPN or inbound port, at the cost of a prebuilt native library
(`@number0/iroh`) and a dependency on n0's infrastructure. The library loads
only when Iroh is configured, so local memory never depends on it. Anyone who
learns the endpoint ID can occupy the gateway's 16 connection slots and delay
sync; they cannot read or write without a device token. Public relays only
support current Iroh releases, so the dependency must be kept updated.

The digest goes to whichever model provider serves the session, as searched
memory already did. The credential filter recognizes common formats only.

## References

- [Operations and recovery](../opencode-memory.md)
- `packages/opencode/memory/src/iroh.ts`, `search.ts`, `recall.ts`, `secrets.ts`
- `home/opencode/plugins/memory-recall.js`
- <https://docs.iroh.computer/iroh-services/relays/public>
