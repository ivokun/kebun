# Headless game streaming host for Moonlight clients (ume -> gamestation).
# Runs Moonshine v0.24.0 (flake input) in its own in-memory Wayland compositor
# (ferriscope) with per-session PipeWire/WirePlumber and bubblewrap gamepad
# isolation, so ume's Hyprland work desktop, monitors, audio, and controllers
# stay untouched while streaming to gamestation.
#
# Pairing: open http://localhost:47990 (or http://localhost:47989/pin) on ume
# — or run `curl -X POST http://localhost:47989/submit-pin -d pin=<PIN>` —
# after selecting ume in Moonlight on gamestation.
{
  inputs,
  lib,
  pkgs,
  ...
}: let
  # Moonshine's sandbox hides host gamepad hidraw nodes by checking the HID
  # report descriptor, /input children, and Valve's vendor ID (000028DE).
  # 8BitDo USB dongles (VID 00002DC8, e.g. Ultimate 2 / Ultimate Wireless on
  # ume) expose vendor-defined hidraw nodes without an /input child, so they
  # leak into the sandbox and Proton's winebus grabs them as Controller 0/1
  # ahead of the streamed Moonlight gamepad (breaking slot-0-only games like
  # Elden Ring). Exclude 00002DC8 in hostdev.rs too so host 8BitDo dongles
  # never enter the sandbox regardless of hidraw numbering.
  moonshineWith8BitDoIsolation =
    (pkgs.callPackage "${inputs.moonshine}/nix/package.nix" {
      ferriscopeSrc = inputs.moonshine.inputs.ferriscope;
    }).overrideAttrs
    (old: {
      postPatch =
        (old.postPatch or "")
        + ''
          substituteInPlace src/sandbox/hostdev.rs \
            --replace-fail \
              'vendor.eq_ignore_ascii_case(VALVE_VENDOR)' \
              '(vendor.eq_ignore_ascii_case(VALVE_VENDOR) || vendor.eq_ignore_ascii_case("00002DC8"))'
        '';
    });

  # Steam enforces a single instance per user. If desktop Steam is open on ume
  # when gamestation starts a stream, launching Steam would hand focus to the
  # desktop instance instead of Moonshine's headless compositor. Pre-commands
  # run outside the sandbox, so shut down any desktop Steam cleanly first.
  stopDesktopSteam = pkgs.writeShellScript "moonshine-stop-desktop-steam" ''
    if ${pkgs.procps}/bin/pgrep -x steam >/dev/null; then
      /run/current-system/sw/bin/steam -shutdown >/dev/null 2>&1 || true
      for _ in $(${pkgs.coreutils}/bin/seq 1 30); do
        if ! ${pkgs.procps}/bin/pgrep -x steam >/dev/null; then
          break
        fi
        ${pkgs.coreutils}/bin/sleep 1
      done
    fi
  '';

  # Moonshine listens on LAN and Tailscale only (never on public interfaces).
  # Port 47990 (web control panel / browser streaming) stays loopback-only;
  # ui.allowed_networks restricts it to 127.0.0.1/32 and ::1/128.
  moonshineFirewall = {
    allowedTCPPorts = [
      47984 # HTTPS (pairing / app list)
      47989 # HTTP (pairing / discovery)
      48010 # RTSP (stream start)
    ];
    allowedUDPPorts = [
      5353 # embedded mDNS discovery
      47998 # video
      47999 # control & input
      48000 # audio
      48001 # microphone
    ];
  };
in {
  services.moonshine = {
    enable = true;
    package = moonshineWith8BitDoIsolation;
    user = "ivokun";
    # users.users.ivokun does not declare a fixed uid in modules/users.nix;
    # set the live uid explicitly so the module can order after user@1000.
    uid = 1000;
    # Keep firewall rules interface-scoped below instead of opening globally.
    openFirewall = false;
    # Silence idle Moonlight TLS handshake probe warnings in the journal.
    logFilter = "moonshine=info,moonshine::tls=error";

    settings = {
      name = "ume";
      address = "0.0.0.0";

      stream.video = {
        # Avoid RADV padding frames with filler data up to the CBR budget.
        rate_control = "vbr";
      };

      ui = {
        enabled = true;
        port = 47990;
        allowed_networks = [
          "127.0.0.1/32"
          "::1/128"
        ];
      };

      application = [
        {
          title = "Steam";
          # Omit -steamos3: SteamOS mode redirects Proton compatdata to
          # ~/.local/share/Steam/steamapps/compatdata/ instead of the game's
          # library (/mnt/entertainments/SteamLibrary/steamapps/compatdata/),
          # hiding existing local saves for non-Steam-Cloud games.
          command = [
            "/run/current-system/sw/bin/steam"
            "steam://open/bigpicture"
          ];
          steam_integration = true;
          pre_command = [["${stopDesktopSteam}"]];
        }
      ];

      application_scanner = [
        {
          type = "steam";
          library = "$HOME/.local/share/Steam";
          command = [
            "/run/current-system/sw/bin/steam"
            "-bigpicture"
            "steam://rungameid/{game_id}"
          ];
          pre_command = [["${stopDesktopSteam}"]];
        }
      ];
    };
  };

  # Grant virtual-gamepad (/dev/uhid, /dev/uinput) and render access directly
  # to the Moonshine service so streaming works even when ume is locked or has
  # no active graphical seat, without adding ivokun to input/uinput globally.
  # Wait for network-online so enp4s0 is up before Moonshine starts mDNS.
  systemd.services."moonshine@ivokun" = {
    after = ["network-online.target"];
    wants = ["network-online.target"];
    serviceConfig.SupplementaryGroups = lib.mkForce [
      "video"
      "render"
      "input"
      "uinput"
    ];
  };

  networking.firewall.interfaces = {
    "en+" = moonshineFirewall;
    tailscale0 = moonshineFirewall;
  };

  # Enable Wake-on-LAN (magic packet) on ume's wired NIC (enp4s0, r8169) so
  # Moonlight on gamestation can wake ume. Carry 99-default.link's naming
  # policies because systemd-udevd stops at the first matching .link file.
  systemd.network.links."10-wired-wol" = {
    matchConfig.PermanentMACAddress = "9c:6b:00:89:8a:d8";
    linkConfig = {
      NamePolicy = "keep kernel database onboard slot path";
      AlternativeNamesPolicy = "database onboard slot path mac";
      MACAddressPolicy = "persistent";
      WakeOnLan = "magic";
    };
  };
}
