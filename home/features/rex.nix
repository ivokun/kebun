# Rex, the terminal multiplexer (prebuilt flake input `rex`).
#
# programs.rex installs the `rex` command and the xterm-rex terminfo entry
# under ~/.terminfo. The personal server (services.rex) is left off: the first
# `rex` command starts one on demand.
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
}
