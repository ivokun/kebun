{
  # Den entrypoint (ADR-0013). Outputs are produced by Den's evaluation
  # pipeline from modules/.
  outputs = inputs @ {self, ...}:
    (inputs.nixpkgs.lib.evalModules {
      modules = [
        inputs.den.flakeModule
        ./modules
      ];
      specialArgs = {inherit inputs self;};
    }).config.flake;

  inputs = {
    # Den — aspect-oriented resolution framework (ADR-0013).
    den.url = "github:denful/den";

    # Aspect-resolution diagram renderer (den-diagram).
    den-diagram.url = "github:denful/den-diagram";

    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Pinned to the Quattro migration target (ADR-0007 Stage 1): v4's Lua config
    # layer requires 0.56+, and 0.56.0/0.56.1 emitted invalid `hyprctl -j binds`
    # JSON. Bump the ref deliberately, not via a blanket flake update.
    hyprland = {
      url = "github:hyprwm/Hyprland?ref=v0.56.2";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Schema library behind den's aspect resolution (den.lib.schema). Pinned
    # to the exact rev in den's CI lock — its no-input fallback — so declaring
    # the input keeps den off the impure builtins.fetchTarball fallback.
    gen-schema = {
      url = "github:sini/gen-schema/4bd0f6eb1799bf3c38eb3707419157b1f70eb1f5";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Nix-index database for command-not-found
    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Activation-time secret decryption (ADR-0018). Hosts decrypt with their
    # SSH host key converted to age; secrets live encrypted under secrets/.
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Rust toolchains whose `cargo` is cargo (libnix): every build is a Nix
    # derivation, so undeclared system dependencies fail instead of silently
    # working and artifacts land in /nix/store. A temporary fork until the
    # backend merges into fenix/cargo; x86_64-linux only, and the toolchains
    # are prebuilt downloads (nothing is compiled here).
    libfenix = {
      url = "github:nixcloud/libfenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Mission control for AI coding agents. Pin release tags deliberately;
    # home/common.nix installs the package for every managed host.
    luvus = {
      url = "github:RizRiyz/luvus/v0.14.3";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Rex terminal multiplexer, prebuilt (unfree; the flake allows only rex).
    # The channel URL redirects to an immutable per-release tarball, which is
    # what flake.lock records; move forward with `nix flake update rex`.
    rex = {
      url = "https://pkgs.superlogical.com/rex/nix/snapshot.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Headless game streaming server for Moonlight clients (ume only).
    # Pinned ahead of nixpkgs' 0.19.2 for the Mesa 26.3+ AMD black-frame fix
    # (#314), bubblewrap gamepad isolation (72-moonshine-isolation.rules),
    # per-session PipeWire/WirePlumber, and Moonlight packet-reorder fix (#355).
    moonshine = {
      url = "github:hgaiser/moonshine/v0.24.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };
}
