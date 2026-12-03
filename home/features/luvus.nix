# Luvus (mission control for AI agents; flake input installed in
# home/common.nix) spawns panes with the shell recorded in
# ~/.luvus/config.json. That file is runtime-mutable state — the TUI
# rewrites it on every settings change (`luvus theme use` alone bumps its
# mtime) — so it is deliberately NOT Home-Manager-owned, like the omarchy
# shell's shell.json.
#
# The trap: upstream's default config for an Arch machine carries
# "shell": "/usr/bin/zsh", and luvus treats the value as a literal command
# (only "default"/"" fall back to $SHELL). NixOS has no /usr/bin, so every
# shell pane fails to spawn: the server's restore dies at startup
# (pty.spawn_failed / pty.exit in ~/.luvus/logs/server.log), all
# workspaces auto-close, and the TUI attaches to an empty session — a
# blank screen with no error shown.
#
# Instead of owning the file, an activation repairs only the shell field
# when it names something unrunnable (missing absolute path, or a
# GC'd /nix/store path), pointing it at the current system zsh. Anything
# the user deliberately configured stays untouched. (The `LUVUS_SHELL`
# env var would be the heavier hammer — it overrides Settings entirely.)
{
  lib,
  pkgs,
  config,
  ...
}: {
  home.activation.fixLuvusShell = lib.hm.dag.entryAfter ["writeBoundary"] ''
    luvusCfg="${config.home.homeDirectory}/.luvus/config.json"
    luvusShell="/run/current-system/sw/bin/zsh"
    if [[ -f "$luvusCfg" ]]; then
      luvusChoice=$(${pkgs.jq}/bin/jq -r '.shell // ""' "$luvusCfg")
      luvusOk=no
      case "$luvusChoice" in
        ""|"default") luvusOk=yes ;;  # sentinel: resolves to $SHELL at spawn
        /*) [[ -x "$luvusChoice" ]] && luvusOk=yes ;;
        *) ${pkgs.bash}/bin/sh -c 'command -v "$1" >/dev/null 2>&1' sh "$luvusChoice" && luvusOk=yes ;;
      esac
      if [[ "$luvusOk" == no ]]; then
        luvusTmp="$(mktemp "$luvusCfg.tmp.XXXXXX")" &&
        ${pkgs.jq}/bin/jq --arg shell "$luvusShell" '.shell = $shell' "$luvusCfg" > "$luvusTmp" &&
        mv "$luvusTmp" "$luvusCfg" ||
        warnEcho "Luvus shell fix was not applied; panes may stay blank until ~/.luvus/config.json is corrected."
      fi
    fi
    unset luvusCfg luvusShell luvusChoice luvusOk luvusTmp
  '';
}
