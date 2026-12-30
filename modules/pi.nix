# Blood toolchain, Pi CLI, and Pi Desktop flake outputs and checks (ADR-0023).
{
  inputs,
  lib,
  ...
}: {
  flake.packages = lib.genAttrs ["x86_64-linux"] (system: let
    pkgs = inputs.nixpkgs.legacyPackages.${system};
    blood = pkgs.callPackage ../packages/blood {};
    pi = pkgs.callPackage ../packages/pi/pi.nix {};
    pi-desktop = pkgs.callPackage ../packages/pi/pi-desktop.nix {inherit blood pi;};
  in {
    inherit blood pi pi-desktop;
  });

  flake.checks = lib.genAttrs ["x86_64-linux"] (system: let
    pkgs = inputs.nixpkgs.legacyPackages.${system};
    blood = pkgs.callPackage ../packages/blood {};
    pi = pkgs.callPackage ../packages/pi/pi.nix {};
    pi-desktop = pkgs.callPackage ../packages/pi/pi-desktop.nix {inherit blood pi;};
    managedPi = (import ../packages/pi {pkgs = pkgs // {inherit pi;};}).pi;
  in {
    pi-desktop =
      pkgs.runCommand "pi-desktop-check" {
        nativeBuildInputs = [pkgs.binutils];
      } ''
        set -euo pipefail
        export HOME="$TMPDIR/home"
        mkdir -p "$HOME"

        test -x "${pi-desktop}/bin/pi-desktop"
        test -x "${pi-desktop}/libexec/pi-desktop/pi-desktop"

        desktop="${pi-desktop}/share/applications/pi-desktop.desktop"
        icon="${pi-desktop}/share/icons/hicolor/scalable/apps/pi-desktop.svg"
        test -f "$desktop"
        test -f "$icon"
        grep -q '^Name=Pi Desktop$' "$desktop"
        grep -q '^Exec=pi-desktop$' "$desktop"
        grep -q '^Icon=pi-desktop$' "$desktop"
        grep -q '^StartupWMClass=Pi Desktop$' "$desktop"

        readelf -d "${pi-desktop}/libexec/pi-desktop/pi-desktop" > readelf.txt
        for needed in libwgpu_native.so libwayland-client.so libharfbuzz.so libfreetype.so; do
          grep -q "NEEDED.*$needed" readelf.txt || {
            echo "ERROR: pi-desktop missing DT_NEEDED $needed" >&2
            exit 1
          }
        done

        test "$("${managedPi}/bin/pi" --version)" = "1.12.0"
        printf '{"id":"check-1","type":"get_state"}\n' \
          | "${managedPi}/bin/pi" --mode rpc --no-session > rpc.out
        grep -q '"id":"check-1"' rpc.out
        grep -q '"command":"get_state"' rpc.out
        grep -q '"success":true' rpc.out

        touch "$out"
      '';
  });
}
