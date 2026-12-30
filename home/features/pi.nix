{pkgs, ...}: let
  managedPi = (import ../../packages/pi {inherit pkgs;}).pi;
in {
  # Apply the shared overlay to nested Home Manager too (matching
  # home/features/opencode.nix) so HM never drifts from the host package set.
  nixpkgs.overlays = [(import ../../lib/pi-overlay.nix)];

  home.packages = [
    managedPi
    pkgs.pi-desktop
  ];

  # Ensure the Nix-managed wrapper precedes any user-local install on PATH.
  home.sessionPath = ["${managedPi}/bin"];

  # Pi v1.12.0 checks PI_SKIP_VERSION_CHECK to suppress startup update checks.
  home.sessionVariables.PI_SKIP_VERSION_CHECK = "1";

  # Mutable runtime state under ~/.pi/ (sessions, OAuth/API credentials,
  # extensions, caches) is deliberately not Home Manager-owned. OpenCode stays
  # configured alongside Pi so both tools coexist cleanly.
}
