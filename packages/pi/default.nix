# Managed Pi CLI wrapper (mirrors packages/opencode/default.nix):
# pins execution to pkgs.pi, blocks unmanaged self-updates, disables startup
# version checks, and strips ambient GitHub token variables before any
# extension or tool runs.
{pkgs}: {
  pi = pkgs.writeShellScriptBin "pi" ''
    case "''${1:-}" in
      update)
        if [[ $# -eq 1 || "''${2:-}" == "self" || "''${2:-}" == "pi" || "''${2:-}" == "--force" || "''${2:-}" == "-f" ]]; then
          echo "Pi is managed by Nix; update packages/pi/pi.nix and rebuild instead." >&2
          exit 1
        fi
        ;;
      upgrade)
        echo "Pi is managed by Nix; update packages/pi/pi.nix and rebuild instead." >&2
        exit 1
        ;;
    esac

    # Pi v1.12.0 reads PI_SKIP_VERSION_CHECK (not PI_DISABLE_AUTOUPDATE) to
    # skip startup version checks; also clear PI_SELF_UPDATE_COMMAND so an
    # ambient env var cannot bypass Nix-managed updates.
    exec ${pkgs.coreutils}/bin/env \
      -u GITHUB_TOKEN \
      -u GH_TOKEN \
      -u GITHUB_PERSONAL_ACCESS_TOKEN \
      -u GITHUB_ENTERPRISE_TOKEN \
      -u GH_ENTERPRISE_TOKEN \
      -u PI_SELF_UPDATE_COMMAND \
      PI_SKIP_VERSION_CHECK=1 \
      ${pkgs.pi}/bin/pi "$@"
  '';
}
