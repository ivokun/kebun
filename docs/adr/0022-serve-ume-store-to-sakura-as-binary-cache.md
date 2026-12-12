# ADR-0022: Serve ume's Store to sakura as a Binary Cache

- Status: Accepted
- Date: 2026-12-12
- Deciders: Ivokun
- Tags: nix, cache, ume, sakura, trust

## Context

Both kebun hosts rebuild from the same commit, and cache.nixos.org plus
hyprland.cachix cover most of the closure. What they do not cover is kebun's
own derivations: OpenCode V2 and opencode-desktop (Electron), browse (Rust),
kebun-memory, the vendored Omarchy packages, and the cargo-libnix builds
(ADR-0020). Each host compiles these separately, and sakura (a Renoir
laptop) is far slower at it than ume (a Ryzen 9 5900X).

We considered three other places for a shared cache:

- **nuc01 (pasal), with Attic or Harmonia.** It is always on, but slow.
  Attic compresses and chunks every upload, so the box would hold up every
  push. Sharing with pasal would also widen the trust boundary to servers
  that kebun does not manage.
- **orbit002 (pasal VPS), with Harmonia.** Harmonia only serves its host's
  own store, so ume would have to `nix copy` into it as a trusted user. That
  user is root-equivalent on the box that holds the Hermes bot secrets. VPS
  disk and bandwidth are also limited, and orbit002's GC would delete the
  copied paths unless they were rooted.
- **Cloudflare R2 as an S3 binary cache.** No server to run and always
  reachable, but it needs a push step and its own retention policy. It is
  only worth that cost if sakura often needs ume's builds while ume is off.

## Decision

1. **ume runs Harmonia** (`hosts/ume/binary-cache.nix`). Harmonia serves
   ume's own `/nix/store` and signs each path as it serves it. Nothing is
   pushed and nothing runs off-box. It listens on port 5000, opened on
   `tailscale0` only, the same scope as ume's SSH.
2. **The signing key `ume-1` is a sops-nix secret** in `secrets/ume.yaml`
   (`harmonia-signing-key`, root-only). The unit reads it through systemd
   `LoadCredential`. The public key is committed in plain text in sakura's
   host file.
3. **sakura is the only client** (`hosts/sakura/default.nix`). It substitutes
   from `http://ume.tetra-banded.ts.net:5000?priority=50` and trusts
   `ume-1`. Priority 50 keeps cache.nixos.org (40) first, so ume serves
   only what upstream lacks. `connect-timeout = 3` and `fallback = true` mean
   that when ume is off, a rebuild gives up on it quickly and builds locally.
   The setting is host-scoped, not in `core.nix`, so ume never lists itself.
4. **Pasal is out of scope.** This cache is for kebun only.

## Consequences

### Positive

- sakura downloads kebun's own builds from ume instead of compiling them.
- The only new trust is sakura trusting ume's key. ume's builds already run
  as root on ume, so no new principal can sign.
- There is no upload path, no extra copy of the store, and no separate
  retention policy.

### Negative

- Paths are available only while ume is on and still holds them. ume's
  weekly GC deletes anything older than 7 days, so sakura gets only recent
  builds.
- sakura-only derivations (laptop scripts and anything gated on
  `kebun.host.isLaptop`) are cached only if ume builds sakura's toplevel:
  `nix build .#nixosConfigurations.sakura.config.system.build.toplevel` on
  ume before switching sakura.
- Away from home, sakura reaches ume over Tailscale. That is slower when the
  connection goes through a relay (DERP).
- Anyone who obtains the `ume-1` secret key can sign paths that sakura
  accepts. It is root-only on ume and sealed in sops.

### Neutral

- To rotate the key, generate `ume-2`, replace the sops secret, update
  sakura's `trusted-public-keys`, and switch ume first. Reinstalling ume also
  changes its SSH host key, which needs `sops updatekeys` (ADR-0018).
- If sakura ever needs ume's builds while ume is off, add an R2 cache that
  ume pushes to. Harmonia stays the fast path at home.

## References

- ADR-0014: trust boundaries
- ADR-0017: machine facts live in `hosts/<name>/`
- ADR-0018: sops-nix secrets
- ADR-0020: cargo-libnix builds produce many local derivations
- `hosts/ume/binary-cache.nix`, `hosts/sakura/default.nix`

## Notes

- Date proposed: 2026-12-12
- Date accepted: 2026-12-12
- Proposed by: Sisyphus (OpenCode agent)
- Accepted by: Ivokun
