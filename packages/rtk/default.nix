# rtk — nixpkgs' derivation re-pointed at a newer upstream release.
#
# Same trick as packages/amp-cli: the pinned nixpkgs revision trails rtk's
# releases (it ships 1.1.0), so only the source and vendored-crate hashes are
# swapped and nixpkgs keeps owning the build, wrapper and checks.
#
# Updates: bump `version`, set both hashes to lib.fakeHash, and rebuild to
# read the real values from the mismatch errors. Drop this override once the
# pinned nixpkgs ships at least this version.
{
  rtk,
  fetchFromGitHub,
  rustPlatform,
}:
rtk.overrideAttrs (finalAttrs: previousAttrs: {
  version = "1.3.0";

  src = fetchFromGitHub {
    owner = "rtk-ai";
    repo = "rtk";
    tag = "v${finalAttrs.version}";
    hash = "sha256-xLHs8+kw9hSGbenKBryCSpkLsYB5LseqBpLV/XCyAd0=";
  };

  cargoDeps = rustPlatform.fetchCargoVendor {
    inherit (finalAttrs) src;
    hash = "sha256-rom7Axo1S0J8mqddO3K5qZdzlyBFKTVmkzXeZzLA1qU=";
  };

  # 1.3.0's exec-equivalence oracle records programs through PATH stubs that
  # the sandbox's subshells never reach ("ran nothing a stub recorded"), so
  # it cannot prove anything there. Skip those two on top of nixpkgs' skips.
  checkFlags =
    (previousAttrs.checkFlags or [])
    ++ [
      "--skip=the_oracle_objects_to_a_rewrite_that_changes_what_runs"
      "--skip=a_rewrite_runs_the_same_programs"
    ];
})
