# Extra Claude Desktop profiles: separate Electron user-data dirs, so each one
# signs in to its own Claude account/subscription and runs as its own instance
# (the app's single-instance lock is per user-data dir). The default profile
# stays ~/.config/Claude, launched by the deb's own com.anthropic.Claude entry.
#
# --user-data-dir was verified on 4.23118.0: the second instance starts next
# to a running default one and populates only the given dir. (The app's own
# CLAUDE_USER_DATA_DIR env var is ignored by signed builds.)
#
# Caveats:
#   - Sign-in finishes on a claude:// callback, and x-scheme-handler/claude
#     stays on the default profile (home/common.nix). These entries
#     deliberately declare no MimeType. To sign a profile in, quit the default
#     instance, run `xdg-mime default claude-<name>.desktop
#     x-scheme-handler/claude`, sign in, then rebuild (or switch it back) to
#     restore the default handler.
#   - Every instance shares the com.anthropic.Claude app_id, so window rules
#     and focus-or-launch can't tell them apart.
#   - Run the Cowork VM in one profile at a time.
#   - claude-mcp.nix merges the managed MCP servers into each profile's
#     claude_desktop_config.json; keep its profile list in sync with this one.
{
  config,
  lib,
  pkgs,
  ...
}: let
  claudeDesktop = pkgs.callPackage ../../packages/claude-desktop {};

  # name -> label. Profile dir: ~/.config/Claude-<name>.
  profiles = {
    work = "Work";
  };

  launcher = name:
    pkgs.writeShellScriptBin "claude-desktop-${name}" ''
      exec ${lib.getExe claudeDesktop} \
        --user-data-dir=${lib.escapeShellArg "${config.xdg.configHome}/Claude-${name}"} "$@"
    '';
in {
  home.packages = lib.mapAttrsToList (name: _: launcher name) profiles;

  xdg.desktopEntries = lib.mapAttrs' (name: label:
    lib.nameValuePair "claude-${name}" {
      name = "Claude (${label})";
      genericName = "AI Assistant";
      comment = "Claude Desktop, ${label} profile";
      exec = "claude-desktop-${name} %U";
      icon = "claude-desktop";
      categories = ["Utility" "Development"];
      settings = {
        Keywords = "AI;Chat;Assistant;Claude;Code;LLM;";
        StartupWMClass = "com.anthropic.Claude";
        SingleMainWindow = "true";
      };
    })
  profiles;
}
