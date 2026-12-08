# Amp desktop — the official Linux app, repackaged from Amp's .deb for NixOS.
# https://ampcode.com/docs/apps/linux
#
# Same strategy as packages/claude-desktop: unpack data.tar.xz and run the
# vendored Electron binary inside a buildFHSEnv bubblewrap root that supplies
# the FHS layout the deb expects. No patchelf; the deb's maintainer scripts
# (apt repo registration) are not executed. Amp ships only apt/dnf/AUR
# repositories — no AppImage or tarball — so updates flow through this repo.
#
# Updates: find the newest version in the repo's Packages index,
#   curl -sL https://static.ampcode.com/linux/dists/stable/main/binary-amd64/Packages \
#     | grep -E '^(Version|Filename|SHA256):'
# then bump `version` and the hash (convert the SHA256 with
#   nix hash convert --hash-algo sha256 --to sri <hex>).
{
  lib,
  stdenv,
  fetchurl,
  buildFHSEnv,
  symlinkJoin,
}: let
  pname = "amp-desktop";
  version = "0.1.29943721";

  unwrapped = stdenv.mkDerivation {
    pname = "${pname}-unwrapped";
    inherit version;

    src = fetchurl {
      url = "https://static.ampcode.com/linux/${version}/amp-desktop-${version}-amd64.deb";
      hash = "sha256-umtj7zUJdNjFsQZf2C1I40LUHXW8/ObGKNM09am7rSI=";
    };

    buildCommand = ''
      mkdir deb && cd deb
      ar x $src
      mkdir data
      tar -xJf data.tar.xz -C data

      mkdir -p $out/lib
      cp -r data/opt/amp $out/lib/amp
      # No setuid on the store; Chromium falls back to user namespaces.
      rm -f $out/lib/amp/chrome-sandbox

      mkdir -p $out/share/applications $out/share/icons
      cp -r data/usr/share/icons/hicolor $out/share/icons/ 2>/dev/null \
        || cp -r data/usr/share/icons/* $out/share/icons/
      # Exec points at /opt/amp/amp-desktop; the FHS wrapper's bin provides
      # `amp-desktop` on PATH instead.
      for f in data/usr/share/applications/*.desktop; do
        sed 's|/opt/amp/amp-desktop|amp-desktop|g' "$f" > $out/share/applications/$(basename "$f")
      done
    '';

    dontStrip = true;
    dontPatchELF = true;
  };

  fhs = buildFHSEnv {
    inherit pname version;

    # Mirrors the deb's Depends (gtk3, libnotify, nss, xss, xtst, xdg-utils,
    # atspi, uuid, libsecret) plus the usual Electron runtime set.
    targetPkgs = pkgs:
      with pkgs; [
        gtk3
        glib
        dbus
        at-spi2-atk
        at-spi2-core
        cairo
        pango
        gdk-pixbuf
        libx11
        libxcb
        libxcomposite
        libxcursor
        libxdamage
        libxext
        libxfixes
        libxi
        libxrandr
        libxrender
        libxscrnsaver
        libxtst
        libxkbcommon
        xkeyboard-config
        wayland
        mesa
        libgbm
        libdrm
        vulkan-loader
        libGL
        cups
        expat
        alsa-lib
        pipewire
        udev
        nss
        nspr
        libsecret
        libnotify
        libappindicator-gtk3
        libuuid
        zlib
        fontconfig
        freetype
        xdg-utils
        bluez
        # The built-in runner and agent shell out to these.
        git
        openssh
        procps
      ];

    profile = ''
      export ELECTRON_OZONE_PLATFORM_HINT=auto
    '';

    runScript = "${unwrapped}/lib/amp/amp-desktop --enable-wayland-ime --wayland-text-input-version=3";
  };
in
  symlinkJoin {
    name = "${pname}-${version}";
    paths = [
      fhs
      unwrapped
    ];

    meta = {
      description = "Amp, the frontier coding agent — desktop app";
      homepage = "https://ampcode.com";
      license = lib.licenses.unfree;
      sourceProvenance = with lib.sourceTypes; [binaryNativeCode];
      mainProgram = "amp-desktop";
      platforms = ["x86_64-linux"];
    };
  }
