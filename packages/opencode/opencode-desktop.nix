# OpenCode Desktop: the native Rust/Rune GUI that replaced Electron in 2.6.
#
# This is upstream's own nix/desktop.nix, taken from the same pinned source as
# the CLI (packages/opencode/opencode-v2.nix), so a version bump needs no
# desktop hashes as long as upstream's nix/hashes.json is current at that tag
# (Cargo git, Zig and Ghostty sources). It can lag the lockfile; corrections go
# in `cargoGit` below.
#
# What upstream's file already covers, and kebun used to patch in by hand:
# - the managed CLI is bundled as the sidecar;
# - service discovery reads the prod channel's service-prod.json;
# - the updater disables itself when running from /nix/store.
#
# The browser pane and Office previews download FHS binaries at runtime. They
# need programs.nix-ld with passthru.nixLdLibraries (modules/aspects/dev.nix).
{
  callPackage,
  lib,
  opencode,
}: let
  upstream = (lib.importJSON "${opencode.src}/nix/hashes.json").desktop;
  # v2.6.7's hashes.json still lists the previous rune commit. Keys are
  # "<repo>#<rev>" from packages/desktop/Cargo.lock; drop entries on a bump
  # unless the build reports a mismatch against the all-A fake hash.
  cargoGit = {
    "https://github.com/anomalyco/rune#591bc516d500b169855c176a50eab40f38c11dec" = "sha256-uohehumJeJS1fUV3nCdQYwJjmxa/8ZgfVw/RaGyNfJ0=";
  };
  # The app only runs engine downloads whose SHA-256 was compiled in. Upstream's
  # release workflow sets these pins but its Nix file does not, so without them
  # both panes report the engine as not published. Take the hashes of the
  # linux-x64-wrapper, linux-x64-cef and (office) linux-x64 targets from
  #   https://opencode.ai/update/api/latest/{browser,office}-engine/opencode
  # where `version` ends in the revision the source asks for (else look in
  # metadata.history).
  engines = {
    browserRevision = "76"; # 158.0.7-76
    browserWrapper = "6105ec8794f4f1d6c1646642d737b054f9a3b420ad5b4ca73c4c6e343fa4ef6d";
    browserCef = "ee19d19d4f5c6d23def5fd7f10172f4717e8cbbd84196ebdc5eaba1ddf1af5b1";
    officeRevision = "15"; # 0.5.1-15
    office = "114816a21c5b99a537e521e158a3afeb18ca7344408c4c2cba43abd99a9cdc98";
  };
in
  (callPackage "${opencode.src}/nix/desktop.nix" {
    inherit opencode;
    desktopHashes = upstream // {cargoGit = upstream.cargoGit // cargoGit;};
  }).overrideAttrs (prev: {
    env =
      prev.env
      // {
        OPENCODE_BROWSER_ENGINE_TRUST = "sha256:${engines.browserWrapper}";
        OPENCODE_BROWSER_CEF_TRUST = "sha256:${engines.browserCef}";
        OPENCODE_OFFICE_ENGINE_TRUST = "sha256:${engines.office}";
      };
    # A pin for another revision builds fine but leaves the panes dead.
    postPatch =
      prev.postPatch
      + ''
        grep -qF 'const ENGINE_REVISION: u32 = ${engines.browserRevision};' \
          crates/browser-pane/src/installer.rs \
          && grep -qF 'const OFFICE_ENGINE_REVISION: u32 = ${engines.officeRevision};' \
            features/office/src/engine/installer.rs \
          || { echo "engine revision changed: update engines in packages/opencode/opencode-desktop.nix" >&2; exit 1; }
      '';
  })
