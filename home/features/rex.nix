# Rex, the terminal multiplexer (prebuilt flake input `rex`).
#
# programs.rex installs the `rex` command and the xterm-rex terminfo entry
# under ~/.terminfo. services.rex runs the personal server as the `rex`
# systemd user service. Lingering for the account (`users.users.<name>.linger`
# in modules/users.nix) starts the user manager at boot, so the server runs
# after every reboot without a login and survives logout.
#
# `home-manager switch` never restarts a running server (a restart ends every
# session); after a Rex update run `systemctl --user restart rex` when ready.
# Logs: `journalctl --user -u rex`.
#
# The module's ssh guard works only through programs.ssh, which kebun does not
# enable, so it is turned off here to silence the module warning. Run
# `rex terminfo setup` once if ssh from a Rex terminal must stop sending
# TERM=xterm-rex to remote hosts.
{...}: {
  programs.rex = {
    enable = true;
    sshGuard = false;
  };

  services.rex.enable = true;
}
