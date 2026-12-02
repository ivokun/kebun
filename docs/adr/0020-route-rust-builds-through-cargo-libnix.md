# ADR-0020: Route Rust Builds Through cargo (libnix)

- Status: Accepted
- Date: 2026-12-02

## Context

Stock cargo compiles against ambient system state. A `-sys` crate can appear to
build because the host happens to have the library, while the project is not
buildable from a clean checkout — the exact failure mode the operator sees from
AI-generated Rust projects. Advice does not scale to agents; the build path has
to make undeclared dependencies fail.

[cargo (libnix)](https://github.com/nixcloud/cargo) is an unofficial cargo fork
with a Nix build backend: with `CARGO_BACKEND=nix`, `cargo build` generates and
evaluates a Nix build system, so each crate is a derivation and the artifact is
a `/nix/store` path. [libfenix](https://github.com/nixcloud/libfenix) is a
fenix fork that pairs each supported Rust version with the cargo (libnix)
release of that version. Both are prebuilt downloads (rust-lang dist components
plus the cargo release asset); installing them compiles nothing.

## Decision

- Add `github:nixcloud/libfenix` as a pinned flake input (`nixpkgs` follows the
  flake's own pin). It is x86_64-linux only.
- `modules/aspects/dev.nix` installs the `rust-1_99` toolchain with `rustc`,
  `cargo` (libnix), `rust-std`, `rust-src`, `rust-analyzer`, `rustfmt` and
  `clippy`, plus `nix-prefetch-scripts` for git dependencies. It replaces the
  nixpkgs `rustc`/`cargo`/`rust-analyzer` packages.
- `environment.sessionVariables.CARGO_BACKEND = "nix"` makes the backend the
  session default — this is the enforcement switch. `CARGO_BACKEND=legacy` is
  the per-command escape hatch.
- Neovim's rust-analyzer runs with `CARGO_BACKEND=legacy` and
  `cargo.targetDir = true`: the nix backend has no `cargo check`, and a legacy
  build in `target/` would replace the store links.
- A `Cargo.dependencies.nix` next to `Cargo.toml` declares system libraries for
  `-sys` crates; a missing entry is the intended build failure.

## Consequences

### Positive

- A project that builds here is buildable from a clean machine once its
  `Cargo.dependencies.nix` is complete.
- Crates are content-addressed: shared across projects and, with a binary
  cache, across machines.
- Agents cannot silently succeed against ambient system libraries.

### Negative

- The nix backend does not support `cargo check`, `doc`, `bench`, `package`,
  incremental builds, or non-crates.io registries; editors use the legacy
  backend.
- First build is slow (evaluation plus the generated system's pinned toolchain
  download): a hello-world took ~84s on ume.
- Third-party, explicitly temporary flake; cargo (libnix) is unofficial. The
  input is pinned by revision and the assets by hash, per ADR-0015's supply
  chain reasoning.
- x86_64-linux only.

### Neutral

- Rust remains 1.99.0, the version nixpkgs shipped before this change.
- Removing the input later restores plain cargo without changing any project,
  apart from keeping `Cargo.dependencies.nix` files.

## References

- https://github.com/nixcloud/cargo
- https://github.com/nixcloud/libfenix
- ADR-0015 — OpenCode supply chain

## Notes

- Date proposed: 2026-12-02
- Date accepted: 2026-12-02
- Proposed by: ivokun
- Accepted by: ivokun
