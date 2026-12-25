{
  config,
  lib,
  pkgs,
  inputs,
  ...
}: let
  # libfenix (flake input) is fenix shaped but ships cargo (libnix) as the
  # toolchain's cargo. Only 1.99 matches the nixpkgs Rust used before, and the
  # components below are the old set plus rust-src and the dist rust-analyzer.
  rust = inputs.libfenix.packages.${pkgs.stdenv.hostPlatform.system}.rust-1_99;
  rustToolchain = rust.withComponents [
    "rustc"
    "cargo"
    "rust-std"
    "rust-src"
    "rust-analyzer"
    "rustfmt"
    "clippy"
  ];
in {
  # ─── Rootless Docker (shared workstation policy) ───
  # Preserves the lazydocker workflow without granting the desktop user
  # root-equivalent access to the system daemon socket.
  virtualisation.docker.rootless = {
    enable = true;
    setSocketVariable = true;
  };

  # cargo (libnix) only routes builds through Nix when CARGO_BACKEND=nix is
  # set. Enable it for every session so agent-invoked builds cannot silently
  # succeed against ambient system libraries: an undeclared -sys dependency
  # fails until Cargo.dependencies.nix lists it. `CARGO_BACKEND=legacy cargo
  # …` is the per-command escape hatch (editors need it for `cargo check`,
  # which the nix backend does not support yet).
  environment.sessionVariables.CARGO_BACKEND = "nix";

  # OpenCode Desktop downloads its browser pane (CEF) and Office preview
  # engines at runtime as ordinary glibc binaries, which need a loader at
  # /lib64 plus these libraries. Side effect, accepted for that: any unpatched
  # Linux binary can now start on the host. Keep the list to what OpenCode
  # needs; prefer packaging or an FHS env for everything else.
  programs.nix-ld = {
    enable = true;
    # v2.6.7's own list misses glib and expat, which libcef.so links, and
    # libpulseaudio, which it dlopens for sound.
    libraries =
      pkgs.opencode-desktop.nixLdLibraries
      ++ (with pkgs; [expat glib libpulseaudio]);
  };

  environment.systemPackages = with pkgs; [
    # ─── C / C++ build toolchain ───
    # gcc is the host compiler; clang brings clangd and clang-format, which
    # home/nvim/lua/plugins/lspconfig.lua expects on PATH (marked mason=false
    # there, so Mason never installs a second copy). gdb is the debugger.
    gcc
    clang
    clang-tools
    gdb
    gnumake
    cmake
    ninja
    pkg-config
    autoconf
    automake
    libtool
    bison
    flex
    tree-sitter
    figlet

    # ─── Go ───
    # The compiler alone is not a working Go environment: gopls serves the
    # editor, gotools provides goimports/godoc, go-tools is staticcheck,
    # golangci-lint aggregates linters, delve is the debugger. gopls is wired
    # as a native (mason=false) LSP in home/nvim/lua/plugins/lspconfig.lua.
    go
    gopls
    gotools
    go-tools
    golangci-lint
    gofumpt
    gotestsum
    delve

    # ─── Rust ───
    # The toolchain's cargo is cargo (libnix), so `cargo build` produces store
    # paths in target/ (see CARGO_BACKEND above). nix-prefetch-scripts is what
    # the backend uses for git dependencies; upstream's devShell ships it too.
    rustToolchain
    nix-prefetch-scripts

    # ─── Node / Python ───
    nodejs
    bun
    pnpm_10
    python3
    uv

    docker-compose

    nixfmt
    alejandra
    nixd

    postgresql
    sqlite

    # OpenCode is installed by home/features/opencode.nix through the managed
    # wrapper. Do not expose the raw package through the system profile: it
    # would bypass update blocking and ambient GitHub-token cleanup.
    awscli2
    just
  ];
}
