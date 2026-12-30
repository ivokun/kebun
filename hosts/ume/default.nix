# Host: ume — ASRock B550M-ITX/ac desktop, Ryzen 9 5900X, RX 9060 XT (Navi 44).
# The former ivokun-htpc hardware, installed 2026-10-15. Disk facts live in
# hardware-configuration.nix (the real post-install layout — re-verify its
# UUIDs against the live machine if the disk is repartitioned; see the
# banner there).
# Shared workstation policy comes from the aspects wired in
# modules/aspects.nix (networking NFS, dev Docker, snapper home timeline);
# only machine-specific facts live here.
{
  lib,
  pkgs,
  inputs,
  ...
}: {
  imports = [
    ./hardware-configuration.nix
    ./backup.nix
    ./binary-cache.nix
    ./moonshine.nix
  ];

  # ─── AMD Radeon RX 9060 XT / Navi 44 (discrete dGPU, amdgpu) ───
  services.xserver.videoDrivers = ["amdgpu"];
  hardware.amdgpu.initrd.enable = true;

  hardware.graphics = {
    enable = true;
    extraPackages = with pkgs; [mesa];
    # Steam games link 32-bit GL/Vulkan; enable32Bit adds the i686 mesa
    # driver set automatically (passing 64-bit pkgs.mesa here would collide
    # with it in buildEnv).
    enable32Bit = true;
  };

  # ─── Machine-specific kernel wiring (B550 / Vermeer desktop) ───
  # Follow the highest stable mainline kernel in the pinned nixpkgs
  # (linuxPackages_latest = 7.3.x) instead of the 6.18 LTS default.
  boot.kernelPackages = pkgs.linuxPackages_latest;

  # vhost_vsock is required by claude-desktop's Cowork VM; btusb serves the
  # board's Intel AC 3168 Bluetooth controller.
  boot.kernelModules = ["amdgpu" "kvm-amd" "btusb" "vhost_vsock"];

  # ─── LUKS TPM2 auto-unlock ───
  # NixOS 26.11 removed the scripted initrd; systemd's crypttab supports
  # tpm2-device=auto unconditionally. The mapper name ("root") must match
  # hardware-configuration.nix; if TPM2 policy breaks (e.g. firmware changes
  # PCR 7) the kernel falls back to the passphrase prompt. After the login
  # password is separately enrolled with `cryptsetup luksAddKey`,
  # desktop.nix's PAM hook can reuse it for devices listed in
  # boot.initrd.luks.devices.
  boot.initrd.luks.devices."root" = {
    device = "/dev/disk/by-uuid/af6c38b9-e330-47b5-97dd-da19a7f29a00";
    crypttabExtraOpts = ["tpm2-device=auto" "tpm2-measure-pcr=yes"];
  };

  # TPM2 userspace support
  security.tpm2 = {
    enable = true;
    pkcs11.enable = true;
  };

  # ─── Firmware (AMD CPU microcode set in hardware-configuration.nix) ───
  hardware = {
    enableRedistributableFirmware = true;

    # Bluetooth (Intel AC 3168)
    bluetooth = {
      enable = true;
      powerOnBoot = true;
      settings = {
        General = {
          Experimental = true;
        };
      };
    };
  };

  # ─── BTRFS maintenance ───
  services.btrfs.autoScrub = {
    enable = true;
    interval = "weekly";
    fileSystems = ["/"];
  };

  # ─── Swap ───
  # Preserve ivokun-htpc's two-tier strategy on ume: logical zram capacity
  # equals 100% of RAM, with priority above the disk swapfile. This does not
  # reserve all physical RAM. The shared zstd algorithm is inherited;
  # sakura keeps the shared 50% capacity and default priority.
  zramSwap = {
    memoryPercent = lib.mkForce 100;
    priority = 100;
  };

  # ─── Desktop power management ───
  # No lid/battery behavior: this is a desktop host (kebun.host.isLaptop =
  # false keeps Home Manager from emitting laptop-only pieces).
  powerManagement.enable = true;
  services.power-profiles-daemon.enable = true;
  services.upower.enable = true;
  services.logind.settings.Login = {
    # Same rationale as sakura: "lock", not "suspend" — a black screen
    # invites a stray power-button tap; long-press still powers off.
    HandlePowerKey = "lock";
    HandlePowerKeyLongPress = "poweroff";
  };

  # ─── Flatpak ───
  services.flatpak.enable = true;

  # ─── Steam ───
  programs.steam.enable = true;

  # ─── Xpadneo intentionally disabled ───
  # xpadneo binds to Moonshine's virtual Bluetooth Xbox One uhid controller
  # (0005:045E:0B20) and spoofs its PID to 0x028E (Xbox 360) while leaving
  # hidraw emitting 0x0B20 reports, breaking Steam Input / Proton gamepads
  # inside Moonshine streams (also noted in nixpkgs#606673). Kernel 7.3's
  # built-in hid-microsoft + Steam HIDAPI handle Bluetooth Xbox pads natively.
  hardware.xpadneo.enable = false;

  # ─── Desktop apps carried over from ivokun-htpc ───
  # Moonlight (game-stream client), Ryubing (the maintained Ryujinx fork —
  # nixpkgs replaced `ryujinx` with it) and DaVinci Resolve. Resolve's GPU
  # path on AMD is OpenCL, hence ROCm's OpenCL runtime.
  hardware.amdgpu.opencl.enable = true;

  # ─── Calibre content server (Kobo library) ───
  # Ported from the Arch calibre-content-server.service: serves the library
  # on the media disk at :8080, LAN-only. Runs as ivokun because the library
  # is ivokun-owned; RequiresMountsFor triggers the media-disk automount.
  services.calibre-server = {
    enable = true;
    user = "ivokun";
    group = "users";
    port = 8080;
    libraries = ["/mnt/entertainments/Calibre Library"];
  };
  systemd.services.calibre-server.unitConfig.RequiresMountsFor = ["/mnt/entertainments"];
  networking.firewall.interfaces."en+".allowedTCPPorts = [8080];

  # ─── LAN Mouse ───
  # The certificate and peer authorization remain private runtime state under
  # ~/.config/lan-mouse; restore them separately instead of putting the PEM in
  # the Nix store.
  environment.systemPackages = with pkgs; [
    lan-mouse
    moonlight-qt
    ryubing
    davinci-resolve
    # Pen (pen.dev) design canvas: the desktop app (pen-desktop) and the
    # headless CLI (pen) — see packages/pen.
    (callPackage ../../packages/pen {})
    (callPackage ../../packages/pen/cli.nix {})
  ];
  systemd.user.services.lan-mouse = {
    description = "LAN Mouse";
    after = ["graphical-session.target"];
    bindsTo = ["graphical-session.target"];
    wantedBy = ["graphical-session.target"];
    serviceConfig = {
      ExecStart = "${pkgs.lan-mouse}/bin/lan-mouse --capture-backend layer-shell daemon";
      Restart = "on-failure";
    };
  };

  # LAN Mouse listens on UDP 4242. Keep remote-control traffic off arbitrary
  # Wi-Fi networks; ume is wired in normal operation.
  networking.firewall.interfaces."en+".allowedUDPPorts = [4242];

  # ─── SSH authorization: declarative only ───
  # sshd ignores ~/.ssh/authorized_keys, so only keys in this repo log in.
  # keys/ume-restored.pub holds the five keys restored from the Arch home
  # (kept wholesale, 2026-10-17); the shared operator key comes from
  # modules/users.nix. Network exposure is unchanged: port 22 is open on
  # tailscale0 only. ume-scoped so sakura's home-dir keys keep working.
  services.openssh.authorizedKeysInHomedir = false;
  users.users.ivokun.openssh.authorizedKeys.keyFiles = [../../keys/ume-restored.pub];

  # ─── Keyboard ───
  services.xserver.xkb = {
    layout = "us";
    options = "compose:caps";
  };

  # ─── Kebun host surface (consumed by Home Manager via osConfig) ───
  kebun.host = {
    isLaptop = false;
    greeterLayout = "us";
    memoryActorId = "efe55bc9-fa10-4af0-b29b-217338fe7508";
    # This client is already enrolled; the token stays an operator-provisioned
    # runtime secret read by the daemon, never a Nix-store copy.
    memorySync = {
      enable = true;
      enrollmentConfirmed = true;
      irohEndpoint = "7be84c99006574d7a85127335301c32825b29e34fd62ccf59fa2234ffdbd2bec";
      tokenFile = "/home/ivokun/.local/share/kebun-memory-tokens/ume.token";
    };
    monitorsLua = ''
      -- Kebun monitor layout — ume's stacked pair, both 27" panels, matched
      -- by EDID description so a DP connector swap can't shuffle them.
      -- LG UltraFine 4K on top at 1.6x (logical 2400x1350), centered over
      -- the Lenovo P27Q-40 1440p below at 1x and 120 Hz (logical 2560x1440).
      -- Positions are logical pixels: x = (2560 - 2400) / 2, y = the LG's
      -- logical height.
      hl.monitor({ output = "", mode = "preferred", position = "auto", scale = 1 })
      hl.monitor({ output = "desc:LG Electronics LG ULTRAFINE 310NTRL2M142", mode = "3840x2160@60", position = "80x0", scale = 1.6 })
      hl.monitor({ output = "desc:Lenovo Group Limited P27Q-40 V90FTL8P", mode = "2560x1440@120", position = "0x1350", scale = 1 })
    '';
    # Same pair, top to bottom: live scale/toggle changes from the shell's
    # Display panel re-stack them (monitor-restack) instead of going "auto".
    monitorStack = [
      "desc:LG Electronics LG ULTRAFINE 310NTRL2M142"
      "desc:Lenovo Group Limited P27Q-40 V90FTL8P"
    ];
  };

  system.stateVersion = "25.05";
}
