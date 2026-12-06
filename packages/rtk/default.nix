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
  version = "1.2.1";

  src = fetchFromGitHub {
    owner = "rtk-ai";
    repo = "rtk";
    tag = "v${finalAttrs.version}";
    hash = "sha256-sfx7rfoiXgnaqW0Gq5fiQqKY2NsSO7rwmxWxqTgkzbQ=";
  };

  cargoDeps = rustPlatform.fetchCargoVendor {
    inherit (finalAttrs) src;
    hash = "sha256-X1TkZyG/aYEhUeQmpxEG/rXi1iUCFkxSNc7iD1ZGCy8=";
  };
})
