{
  bun,
  installShellFiles,
  lib,
  makeBinaryWrapper,
  nodejs,
  ripgrep,
  stdenv,
  stdenvNoCC,
  variant ? "acp",
  versionCheckHook,
  wayland,
  writableTmpDirAsHomeHook,
}: let
  # Pluggable source toggle so switching back to upstream OpenCode once
  # anomalyco/opencode#68406 merges is a one-line change (`variant ? "upstream"`
  # here, or passing `{ variant = "upstream"; }` in lib/opencode-overlay.nix).
  variants = {
    upstream = {
      version = "2.6.7";
      url = "https://github.com/anomalyco/opencode/archive/refs/tags/v2.6.7.tar.gz";
      srcSha256 = "sha256-pkiPyOek0zTL6rzXarDC2mvJOozJckXx/H6IpHxELoc=";
      nodeModulesHash = "sha256-sEpEq1jjM71fbwWG5+zAj7if8V97k7hrPAZiTOAGBcA=";
      acpEnabled = false;
    };
    # Tracks anomalyco/opencode#68406 (ACP turn backend + Google Antigravity
    # `agy acp` provider). Requires agy >= 1.6.3 for managed profile isolation.
    acp = {
      version = "2.6.7-acp.1";
      url = "https://github.com/40960/opencode/archive/refs/tags/v2.6.7-acp.1.tar.gz";
      srcSha256 = "sha256-xjxoByhoRBJVtd2kPmtJuj268FSeU49KueATt3Fu7vg=";
      nodeModulesHash = "sha256-sfPuQYugnTV73AdAWAnN5ldIEBGQyKxYaQBQPxbuOG4=";
      acpEnabled = true;
    };
  };
  selected =
    variants.${variant}
    or (throw "Unknown opencode-v2 variant '${variant}' (expected one of: ${builtins.concatStringsSep ", " (builtins.attrNames variants)})");
  version = selected.version;
  # Fetched at evaluation time, not with fetchFromGitHub: opencode-desktop.nix
  # imports upstream's nix/desktop.nix from this tree, which would otherwise be
  # import-from-derivation. The hash is the same one `nix flake prefetch
  # github:anomalyco/opencode/v<version>` prints.
  src = builtins.fetchTarball {
    url = selected.url;
    sha256 = selected.srcSha256;
  };

  # V2 is not packaged by the pinned nixpkgs revision. Keep upstream's Bun
  # dependency closure as a fixed-output derivation so registry resolution is
  # hash-pinned and happens only during a Nix build.
  nodeModules = stdenvNoCC.mkDerivation {
    pname = "opencode-node-modules";
    inherit version src;

    impureEnvVars =
      lib.fetchers.proxyImpureEnvVars
      ++ [
        "GIT_PROXY_COMMAND"
        "SOCKS_SERVER"
      ];
    nativeBuildInputs = [bun];
    dontConfigure = true;

    buildPhase = ''
      runHook preBuild

      export BUN_INSTALL_CACHE_DIR=$(mktemp -d)
      # The root workspace is included so Bun resolves the same peer contexts
      # as a normal install (upstream's nix/node_modules.nix does the same).
      bun install \
        --cpu=x64 \
        --os=linux \
        --filter './' \
        --filter './packages/cli' \
        --frozen-lockfile \
        --ignore-scripts \
        --no-progress
      bun --bun ./nix/scripts/canonicalize-node-modules.ts
      bun --bun ./nix/scripts/normalize-bun-binaries.ts

      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall

      mkdir -p $out
      find . -type d -name node_modules -exec cp -R --parents {} $out \;

      runHook postInstall
    '';

    dontFixup = true;
    outputHashAlgo = "sha256";
    outputHashMode = "recursive";
    # Recomputed with the pinned Nix/Bun toolchain. Upstream's published
    # nix/hashes.json x86_64-linux value does not always match (v2.4.1's did,
    # v2.2.6's, v2.4.5's, v2.5.1's and v2.6.7's did not), so recompute rather than copy
    # on every bump.
    outputHash = selected.nodeModulesHash;
  };
in
  stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "opencode";
    inherit version src;
    node_modules = nodeModules;

    nativeBuildInputs = [
      bun
      installShellFiles
      makeBinaryWrapper
      nodejs
      writableTmpDirAsHomeHook
    ];

    # Upstream v2.6.7 pins Bun 1.4.4, which is the pinned nixpkgs Bun, so the
    # version gate passes as-is. Keep the substitution so a local Bun drift
    # warns instead of aborting the build.
    postPatch = ''
      substituteInPlace packages/script/src/index.ts \
        --replace-fail 'throw new Error(`This script requires bun@''${expectedBunVersionRange}' \
                       'console.warn(`Warning: This script requires bun@''${expectedBunVersionRange}'
    '';

    configurePhase = ''
      runHook preConfigure

      cp -R ${finalAttrs.node_modules}/. .
      patchShebangs node_modules
      patchShebangs packages/*/node_modules

      runHook postConfigure
    '';

    # The bundled model list is upstream's packages/core/src/models-dev/
    # snapshot.txt at this tag. To bake in a newer one, set
    # OPENCODE_MODELS_SNAPSHOT (V2 ignores V1's MODELS_DEV_API_JSON).
    env.OPENCODE_DISABLE_MODELS_FETCH = true;
    env.OPENCODE_VERSION = version;
    env.OPENCODE_CHANNEL = "prod";
    env.NODE_OPTIONS = "--max-old-space-size=4096";

    buildPhase = ''
      runHook preBuild

      cd packages/cli
      # Since v2.4.5 the release build downloads ripgrep from GitHub to embed
      # it; the sandbox has no network. Skip the embed like upstream's own
      # nix/opencode.nix: the CLI then resolves `rg` from PATH first, which
      # the wrapper below pins to nixpkgs' ripgrep.
      #
      # --skip-web-ui, also like upstream: since v2.6 the `opencode serve` web
      # UI is a Rust/WebAssembly bundle with no Nix derivation yet.
      bun --bun ./script/build.ts --single --skip-install --skip-ripgrep --skip-web-ui

      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall

      install -Dm755 dist/cli-*/bin/opencode $out/bin/opencode

      # Bun's single-file build bundles @parcel/watcher's JavaScript wrapper
      # but not its native binding. Keep the pinned binding from nodeModules
      # beside the executable and use upstream's explicit override rather than
      # silently degrading recursive directory watches at runtime.
      watcherNode=$(find ${finalAttrs.node_modules} -type f \
        -path '*/@parcel/watcher-linux-x64-glibc/watcher.node' -print -quit)
      test -n "$watcherNode" || {
        echo "parcel watcher addon missing from node_modules" >&2
        exit 1
      }
      install -Dm644 "$watcherNode" $out/lib/opencode/watcher.node

      wrapProgram $out/bin/opencode \
        --prefix PATH : ${lib.makeBinPath [ripgrep]} \
        --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath [wayland stdenv.cc.cc.lib]} \
        --set-default OPENCODE_PARCEL_WATCHER_PATH $out/lib/opencode/watcher.node \
        --set OPENCODE_DISABLE_AUTOUPDATE 1
      ln -s opencode $out/bin/opencode2

      runHook postInstall
    '';

    # v2 dropped the `completion` subcommand; --completions is the global flag.
    # Stage to files first because installShellCompletion's substitution step
    # rejects anything that is not a regular file.
    postInstall = ''
      $out/bin/opencode --completions bash > opencode.bash
      $out/bin/opencode --completions zsh > _opencode
      $out/bin/opencode --completions fish > opencode.fish

      installShellCompletion --cmd opencode \
        --bash opencode.bash \
        --fish opencode.fish \
        --zsh _opencode

      # OPENCODE_CLI_NAME is a build-time define, so the opencode2 copies are
      # renamed rather than regenerated, matching upstream's nix/opencode.nix.
      substitute opencode.bash opencode2.bash --replace-fail opencode opencode2
      substitute _opencode _opencode2 --replace-fail opencode opencode2
      substitute opencode.fish opencode2.fish --replace-fail opencode opencode2

      installShellCompletion --cmd opencode2 \
        --bash opencode2.bash \
        --fish opencode2.fish \
        --zsh _opencode2
    '';

    nativeInstallCheckInputs = [
      versionCheckHook
      writableTmpDirAsHomeHook
    ];
    doInstallCheck = true;
    versionCheckKeepEnvironment = ["HOME" "OPENCODE_DISABLE_MODELS_FETCH"];
    versionCheckProgramArg = "--version";

    passthru = {
      inherit (finalAttrs) env;
      inherit variant;
      inherit (selected) acpEnabled;
    };

    meta = {
      description = "Open source coding agent";
      homepage = "https://opencode.ai";
      license = lib.licenses.mit;
      mainProgram = "opencode";
      platforms = ["x86_64-linux"];
    };
  })
