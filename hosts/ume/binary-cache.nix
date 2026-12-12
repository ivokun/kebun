# ume's binary cache (ADR-0022).
#
# Harmonia serves ume's own /nix/store over the tailnet so sakura can
# substitute what ume already built instead of compiling it again. Nothing is
# pushed: the cache is exactly ume's store, signed on the fly with the
# `ume-1` key. Clients trust only that key; the public half lives in
# hosts/sakura/default.nix.
#
# The secret key is a sops-nix secret (root-only by default); the harmonia
# unit reads it through systemd LoadCredential, so its DynamicUser never
# needs direct file access. Rotating it means a new key name (ume-2) on
# both sides — see ADR-0022.
{config, ...}: {
  # sops.defaultSopsFile = secrets/ume.yaml is set in ./backup.nix.
  sops.secrets.harmonia-signing-key = {};

  services.harmonia.cache = {
    enable = true;
    signKeyPaths = [config.sops.secrets.harmonia-signing-key.path];
    # Module defaults kept explicit: bind [::]:5000 on every interface (the
    # firewall below is what scopes it), and priority 50 so cache.nixos.org
    # (40) stays preferred for everything it has.
    settings = {
      bind = "[::]:5000";
      priority = 50;
    };
  };

  # Tailnet only, the same scope as ume's SSH.
  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [5000];
}
