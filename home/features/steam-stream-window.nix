{ pkgs, ... }:

let
  watcher = pkgs.writeShellApplication {
    name = "steam-stream-window";
    runtimeInputs = [
      pkgs.python3
      pkgs.hyprland
    ];
    text = ''
      exec python3 ${./steam-stream-window.py}
    '';
  };
in
{
  home.packages = [ watcher ];
}
