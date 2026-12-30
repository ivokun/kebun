{callPackage}: let
  version = "1.12.0";
  # Fetched at evaluation time (not with fetchFromGitHub) so calling upstream's
  # ${src}/nix/package.nix avoids import-from-derivation, matching
  # packages/opencode/opencode-v2.nix. Hash from
  # `nix flake prefetch github:earendil-works/pi/v<version> --json`.
  src = builtins.fetchTarball {
    url = "https://github.com/earendil-works/pi/archive/refs/tags/v${version}.tar.gz";
    sha256 = "sha256-ivbJVyL22LtbPofPM7DuOa0G54Vq6iHL6gAtwnRBVfk=";
  };
in
  callPackage "${src}/nix/package.nix" {source = src;}
