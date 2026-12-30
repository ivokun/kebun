{
  lib,
  stdenv,
  fetchurl,
  fetchFromGitHub,
  autoPatchelfHook,
  makeWrapper,
  writeShellScriptBin,
  clang,
  wgpu-native,
  wayland,
  libxcb,
  libxkbcommon,
  freetype,
  harfbuzz,
  fontconfig,
  dbus,
}: let
  version = "0.0.26";

  src = fetchFromGitHub {
    owner = "anomalyco";
    repo = "blood";
    rev = "v${version}";
    hash = "sha256-HQdj0UvUekbx+k2jWiTTFpbZkV0RNyBfunzKDUxFvcw=";
  };

  wgpuClang = let
    defines = [
      "-DUI_LINUX_HAS_SHELL=1"
      "-DUI_LINUX_HAS_WGPU=1"
      "-DUI_LINUX_HAS_TEXT=1"
      "-DUI_LINUX_HAS_XRANDR=1"
    ];
    includeFlags = map (dir: "-I${dir}") [
      "${lib.getInclude wgpu-native}/include"
      "${lib.getInclude wayland}/include"
      "${lib.getInclude libxcb}/include"
      "${lib.getInclude libxkbcommon}/include"
      "${lib.getInclude freetype}/include/freetype2"
      "${lib.getInclude harfbuzz}/include/harfbuzz"
      "${lib.getInclude fontconfig}/include"
      "${lib.getInclude dbus}/include/dbus-1.0"
      "${lib.getLib dbus}/lib/dbus-1.0/include"
    ];
    libPkgs = [
      wgpu-native
      wayland
      libxcb
      libxkbcommon
      freetype
      harfbuzz
      fontconfig
      dbus
    ];
    linkFlags =
      (map (pkg: "-L${lib.getLib pkg}/lib") libPkgs)
      ++ (map (pkg: "-Wl,-rpath,${lib.getLib pkg}/lib") libPkgs);
    compileFlagsStr = lib.escapeShellArgs (defines ++ includeFlags);
    linkFlagsStr = lib.escapeShellArgs linkFlags;
  in
    writeShellScriptBin "wgpu-clang" ''
      is_compile_only=0
      is_probe=0
      is_info=0
      for arg in "$@"; do
        case "$arg" in
          -###) is_probe=1 ;;
          -c|-S|-E|-M|-MM|-fsyntax-only) is_compile_only=1 ;;
          -v|--version|-dumpmachine|-dumpversion|-print-*) is_info=1 ;;
        esac
      done
      if [ "$is_probe" -eq 1 ]; then
        exec ${clang}/bin/clang ${compileFlagsStr} ${linkFlagsStr} "$@"
      elif [ "$is_compile_only" -eq 1 ] || [ "$is_info" -eq 1 ]; then
        exec ${clang}/bin/clang ${compileFlagsStr} "$@"
      else
        exec ${clang}/bin/clang ${compileFlagsStr} ${linkFlagsStr} "$@"
      fi
    '';
in
  stdenv.mkDerivation {
    pname = "blood";
    inherit version;

    src = fetchurl {
      url = "https://github.com/anomalyco/blood/releases/download/v${version}/blood-${version}-linux-x86_64.tar.gz";
      sha256 = "48d8559540831112ae35d5699db990eec5176566eee8e3ac29505fd34e62c1e6";
    };

    sourceRoot = ".";

    nativeBuildInputs = [
      autoPatchelfHook
      makeWrapper
    ];

    buildInputs = [
      stdenv.cc.cc.lib
    ];

    dontConfigure = true;
    dontBuild = true;

    # Keep prebuilt std-store untouched by stripping/patching tools if it contains
    # embedded artifacts alongside the compiler binary.
    dontStrip = true;

    installPhase = ''
      runHook preInstall

      mkdir -p "$out/libexec/blood" "$out/bin"

      if [ -f blood ] && [ -d std-store ]; then
        cp -a blood "$out/libexec/blood/blood"
        cp -a std-store "$out/libexec/blood/std-store"
      elif [ -f bin/blood ] && [ -d bin/std-store ]; then
        cp -a bin/blood "$out/libexec/blood/blood"
        cp -a bin/std-store "$out/libexec/blood/std-store"
      elif [ -f bin/blood ] && [ -d std-store ]; then
        cp -a bin/blood "$out/libexec/blood/blood"
        cp -a std-store "$out/libexec/blood/std-store"
      else
        echo "Unexpected tarball layout:" >&2
        find . -maxdepth 3 >&2
        exit 1
      fi

      chmod +x "$out/libexec/blood/blood"

      makeWrapper "$out/libexec/blood/blood" "$out/bin/blood" \
        --set-default BLOOD_STD_STORE "$out/libexec/blood/std-store" \
        --set-default BLOOD_TOOLCHAIN "local"

      runHook postInstall
    '';

    passthru = {
      inherit src wgpuClang;
    };

    meta = with lib; {
      description = "Blood programming language compiler toolchain (prebuilt v${version})";
      homepage = "https://github.com/anomalyco/blood";
      license = licenses.mit;
      platforms = ["x86_64-linux"];
      mainProgram = "blood";
    };
  }
