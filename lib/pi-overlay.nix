# Blood toolchain, Pi CLI, and Pi Desktop are not packaged by the pinned
# nixpkgs revision. Keep this overlay shared between NixOS and nested Home
# Manager (matching lib/opencode-overlay.nix) so both evaluate the exact same
# pinned packages.
final: _prev: {
  blood = final.callPackage ../packages/blood {};
  pi = final.callPackage ../packages/pi/pi.nix {};
  pi-desktop = final.callPackage ../packages/pi/pi-desktop.nix {};
}
