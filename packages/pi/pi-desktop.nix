{
  lib,
  stdenv,
  blood,
  pi,
  git,
  wl-clipboard,
  binutils,
  makeWrapper,
  coreutils,
  writeShellScriptBin,
  vulkan-loader,
  wayland,
  libxcb,
  libxkbcommon,
  freetype,
  harfbuzz,
  fontconfig,
  dbus,
  wgpu-native,
}: let
  managedPi = (import ./default.nix {pkgs = {inherit coreutils pi writeShellScriptBin;};}).pi;
  runtimeLibs = [
    vulkan-loader
    wgpu-native
    wayland
    libxcb
    libxkbcommon
    freetype
    harfbuzz
    fontconfig
    dbus
  ];
in
  stdenv.mkDerivation {
    pname = "pi-desktop";
    version = "0.1.0";

    src = ./desktop;

    nativeBuildInputs = [
      blood
      binutils
      makeWrapper
    ];

    buildInputs = runtimeLibs;

    dontConfigure = true;
    doCheck = true;

    # Assemble an offline Blood workspace pairing packages/pi/desktop with the
    # pinned blood.src/pkg/* packages.
    #
    # Blood v0.0.26's external-package FFI depfile confinement
    # (compiler/emit/native/probe/paths.blood: np_system_header_roots) only
    # whitelists FHS roots (/usr/include, /usr/lib, etc.), so resolving `ui` as
    # an external .Blood/.Git dependency fails on NixOS when glibc headers under
    # /nix/store/...-glibc-*-dev/include are probed. Using a local workspace
    # from the pinned blood.src tree compiles `ui` strictly offline without
    # bypassing confinement for untrusted deps.
    preBuild = ''
      export HOME="$TMPDIR/home"
      mkdir -p "$HOME" "$TMPDIR/cache" "$TMPDIR/ws"
      export XDG_CACHE_HOME="$TMPDIR/cache"
      export BLOOD_DB="$TMPDIR/blood.db"
      export BLOOD_PKG_CACHE="$TMPDIR/pkg-cache"
      export BLOOD_TOOLCHAIN=local
      export BLOOD_OFFLINE=1
      export BLOOD_CC="${blood.wgpuClang}/bin/wgpu-clang"

      cp -r . "$TMPDIR/ws/desktop"
      chmod -R u+w "$TMPDIR/ws/desktop"
      mkdir -p "$TMPDIR/ws/pkg"
      for p in abi color gpu motion ui verify; do
        cp -r "${blood.src}/pkg/$p" "$TMPDIR/ws/pkg/$p"
        chmod -R u+w "$TMPDIR/ws/pkg/$p"
      done

      cat > "$TMPDIR/ws/workspace.blood" <<'EOF'
      Workspace {
          members: [
              "desktop"
              "pkg/abi"
              "pkg/color"
              "pkg/gpu"
              "pkg/motion"
              "pkg/ui"
              "pkg/ui/app"
              "pkg/ui/authority"
              "pkg/ui/doc"
              "pkg/ui/handoff"
              "pkg/ui/render_plan"
              "pkg/ui/tokens"
              "pkg/verify"
          ]
      }
      EOF

      cd "$TMPDIR/ws"
    '';

    buildPhase = ''
      runHook preBuild

      blood build pi_desktop.main -o pi-desktop

      runHook postBuild
    '';

    checkPhase = ''
      runHook preCheck

      blood check desktop

      export PI_DESKTOP_PI_BIN="${managedPi}/bin/pi"
      blood test desktop/src/main_tests.blood desktop/src/rpc_framing_tests.blood desktop/src/rpc_client_tests.blood desktop/src/state_tests.blood desktop/src/diff_tests.blood desktop/src/sessions_tests.blood desktop/src/markdown_tests.blood

      echo "=== Checking DT_NEEDED entries on pi-desktop ==="
      readelf -d pi-desktop | tee readelf.txt
      for needed in libwgpu_native.so libwayland-client.so libharfbuzz.so libfreetype.so; do
        if ! grep -q "NEEDED.*$needed" readelf.txt; then
          echo "ERROR: pi-desktop is missing DT_NEEDED $needed (headless stubs compiled?)" >&2
          exit 1
        fi
      done

      runHook postCheck
    '';

    installPhase = ''
      runHook preInstall

      mkdir -p "$out/libexec/pi-desktop" "$out/bin" \
        "$out/share/applications" "$out/share/icons/hicolor/scalable/apps"
      cp pi-desktop "$out/libexec/pi-desktop/pi-desktop"
      makeWrapper "$out/libexec/pi-desktop/pi-desktop" "$out/bin/pi-desktop" \
        --set-default PI_DESKTOP_PI_BIN "${managedPi}/bin/pi" \
        --suffix PATH : "${lib.makeBinPath [git wl-clipboard]}" \
        --prefix LD_LIBRARY_PATH : "${lib.makeLibraryPath runtimeLibs}"

      cat > "$out/share/applications/pi-desktop.desktop" <<'EOF'
      [Desktop Entry]
      Name=Pi Desktop
      Comment=Native desktop GUI for the Pi coding agent
      Exec=pi-desktop
      Icon=pi-desktop
      Terminal=false
      Type=Application
      Categories=Development;IDE;
      StartupWMClass=Pi Desktop
      EOF

      cat > "$out/share/icons/hicolor/scalable/apps/pi-desktop.svg" <<'EOF'
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128" width="128" height="128">
        <rect x="6" y="6" width="116" height="116" rx="24" fill="#faf4ed" stroke="#56949f" stroke-width="6"/>
        <path d="M30 42 H98 V54 H80 V90 C80 94 84 96 89 96 H94 V106 H85 C73 106 66 99 66 87 V54 H50 V106 H36 V54 H30 Z" fill="#575279"/>
        <circle cx="88" cy="29" r="7" fill="#56949f"/>
      </svg>
      EOF

      runHook postInstall
    '';

    meta = with lib; {
      description = "Native desktop GUI for the Pi coding agent, written in Blood";
      platforms = ["x86_64-linux"];
      mainProgram = "pi-desktop";
    };
  }
