{
  lib,
  pkgs,
  ...
}: let
  opencodeDir = ../opencode;
  opencodePkgs = import ../../packages/opencode {inherit pkgs;};
  managedOpencode = opencodePkgs.opencode;
  mcpServers = opencodePkgs.mcp-servers;
  whisperopencodePush = opencodePkgs.whisperopencodePush;
  sourceConfig = builtins.fromJSON (builtins.readFile (opencodeDir + "/opencode.json"));
  sourceServers = sourceConfig.mcp.servers;
  memoryPolicy = opencodeDir + "/prompts/memory-policy.md";
  browsePolicy = opencodeDir + "/prompts/browse-policy.md";
  # Shared instruction files referenced workspace-relatively in the source
  # JSON; rendered to their immutable store paths below.
  sharedInstructions = {
    "./prompts/memory-policy.md" = memoryPolicy;
    "./prompts/browse-policy.md" = browsePolicy;
  };

  githubTokenVariables = [
    "GITHUB_TOKEN"
    "GH_TOKEN"
    "GITHUB_PERSONAL_ACCESS_TOKEN"
    "GITHUB_ENTERPRISE_TOKEN"
    "GH_ENTERPRISE_TOKEN"
  ];
  expectedLocalMcpNames = lib.sort builtins.lessThan [
    "browse"
    "excalidraw"
    "github"
    "gitnexus"
    "memory"
    "nixos"
    "obsidian-multivault"
    "pencil"
  ];
  localMcpNames = lib.sort builtins.lessThan (builtins.attrNames (
    lib.filterAttrs (_name: server: server.type == "local") sourceServers
  ));
  sanitizedCommand = variables: executable: arguments:
    ["${pkgs.coreutils}/bin/env"]
    ++ lib.concatMap (variable: ["-u" variable]) variables
    ++ [executable]
    ++ arguments;

  # Keep the readable source config free of machine-specific store paths, then
  # render every local MCP command with absolute Nix-store executables. This
  # prevents an earlier PATH entry from substituting a different `env`, MCP
  # server, or GitNexus binary at runtime.
  acpEnabled = pkgs.opencode.passthru.acpEnabled or false;
  renderedConfig = assert lib.assertMsg (localMcpNames == expectedLocalMcpNames)
  "Every local OpenCode MCP server must receive an absolute command in home/features/opencode.nix";
    sourceConfig
    // lib.optionalAttrs acpEnabled {
      # Enable the ACP fork's Antigravity provider flags automatically when
      # pkgs.opencode is built with `variant = "acp"`, leaving the readable
      # source JSON free of fork-only settings for an easy switch to upstream.
      experimental =
        (sourceConfig.experimental or {})
        // {
          antigravity = true;
          acp_external_sessions = true;
          acp_generate_text = true;
          acp_mid_turn_steer = true;
          acp_tool_batch_split = true;
        };
    }
    // {
      # A relative instructions entry is workspace-relative in V2. Resolve
      # these shared policies to their immutable absolute store paths instead.
      instructions = map (instruction:
        if sharedInstructions ? ${instruction}
        then "${sharedInstructions.${instruction}}"
        else instruction)
      (sourceConfig.instructions or []);
      mcp =
        sourceConfig.mcp
        // {
          servers =
            sourceServers
            // {
              excalidraw =
                sourceServers.excalidraw
                // {
                  command = [
                    "${opencodePkgs.opencode-excalidraw-mcp}/bin/opencode-excalidraw-mcp"
                    "--stdio"
                  ];
                };
              github =
                sourceServers.github
                // {
                  command = ["${opencodePkgs.opencode-github-mcp}/bin/opencode-github-mcp"];
                };
              memory =
                sourceServers.memory
                // {
                  command = sanitizedCommand githubTokenVariables "${opencodePkgs.memory}/bin/kebun-memory" [
                    "mcp-stdio"
                    "--socket"
                    "{env:XDG_RUNTIME_DIR}/kebun-memory/memory.sock"
                  ];
                };
              nixos =
                sourceServers.nixos
                // {
                  command = sanitizedCommand (["PYTHONPATH"] ++ githubTokenVariables) "${mcpServers}/bin/mcp-nixos" [];
                };
              # The relay `browse mcp` spawns on demand inherits this
              # environment; it starts from its own allowlisted env, so the
              # token scrub is belt-and-braces. Auto-update stays off in the
              # source JSON's `environment` block.
              browse =
                sourceServers.browse
                // {
                  command = sanitizedCommand githubTokenVariables "${opencodePkgs.browse}/bin/browse" ["mcp"];
                };
              pencil =
                sourceServers.pencil
                // {
                  command = sanitizedCommand githubTokenVariables "${opencodePkgs.opencode-pencil-mcp}/bin/opencode-pencil-mcp" ["--app" "desktop"];
                };
              gitnexus =
                sourceServers.gitnexus
                // {
                  command = sanitizedCommand githubTokenVariables "${opencodePkgs.gitnexus}/bin/gitnexus" ["mcp"];
                };
              # Remote runtime dependency: ssh connects to another machine, so
              # the target's node and its /nix/store/... executable are external
              # state, not part of this host's closure. That store path can
              # disappear when orbit001 is upgraded or garbage-collected.
              obsidian-multivault =
                sourceServers."obsidian-multivault"
                // {
                  command = sanitizedCommand githubTokenVariables "${pkgs.openssh}/bin/ssh" (builtins.tail sourceServers."obsidian-multivault".command);
                };
            };
        };
    };
in {
  # Nested Home Manager has its own package set; apply the same OpenCode
  # V2 package as the host so the managed wrapper and config cannot drift.
  nixpkgs.overlays = [(import ../../lib/opencode-overlay.nix)];

  # ─── Opencode configuration ───
  # Deploys opencode agent configs, prompts, skills, plugins, and MCP servers
  # to ~/.config/opencode/ via home-manager.
  #
  # The managed wrapper pins OpenCode to pkgs.opencode (currently 2.6.7),
  # disables self-updates, and
  # strips ambient GitHub credentials before plugins or tools run. Its exact
  # store bin is prepended to PATH so ~/.opencode/bin or mise cannot shadow it.
  #
  # Every local MCP server runs from an absolute Nix-store executable — no
  # PATH lookup and no npx/uvx
  # downloads at launch (packages/opencode/default.nix: pinned nixpkgs and
  # release backports via the mcp-servers link farm, npm-tarball builds for
  # GitNexus). Pencil's store-backed launcher needs the Pen app running
  # separately; its embedded MCP server is not part of the Nix closure.
  # The github MCP is the official local server; its
  # token is fetched per launch from the gh keyring by the
  # opencode-github-mcp wrapper and explicitly injected only into that
  # server's `env -i` environment. This prevents ambient inheritance, not
  # independent keyring access by another process running as the same user.
  #
  # No plugin is fetched from the npm registry at startup: native V2 plugins
  # come from ~/.config/opencode/plugins/ — env-protection.js is a repo file
  # layered with the config's hard dotenv-read policy, shell-timeout.js
  # raises the shell tool's omitted-timeout default from 2 to 10 minutes,
  # memory-recall.js adds a memory digest to each session, and
  # whisperopencode-push.js is the Nix-built, bundled plugin file.
  # Run `opencode reload` after managed config, agent, skill, or MCP changes;
  # use `opencode service restart` only when reload cannot recover the service.

  home.packages = [
    # Needed to provision and inspect the keyring credential consumed by the
    # absolute gh path inside opencode-github-mcp.
    pkgs.gh
    managedOpencode
    # The native Rust/Rune GUI; bundles the vendored CLI as its sidecar
    # service. Its updater disables itself when run from the Nix store.
    pkgs.opencode-desktop
    opencodePkgs.opencode-excalidraw-mcp
    opencodePkgs.opencode-github-mcp
    opencodePkgs.opencode-pencil-mcp
    # `browse pair` / `browse status` from a shell. Pair instead of running
    # `browse install`, which would try to rewrite these HM-owned configs.
    opencodePkgs.browse
    opencodePkgs.gitnexus
    opencodePkgs.mcp-servers
  ];

  home.sessionPath = ["${managedOpencode}/bin"];
  home.sessionVariables.OPENCODE_DISABLE_AUTOUPDATE = "1";

  xdg.configFile = {
    # Main configuration. MCP commands are rendered with absolute store paths
    # from the readable source JSON above.
    "opencode/opencode.json".text = builtins.toJSON renderedConfig;

    # Plugins (auto-loaded by OpenCode from ~/.config/opencode/plugins/)
    "opencode/plugins/env-protection.js".source = opencodeDir + "/plugins/env-protection.js";
    "opencode/plugins/memory-recall.js".source = opencodeDir + "/plugins/memory-recall.js";
    "opencode/plugins/shell-timeout.js".source = opencodeDir + "/plugins/shell-timeout.js";
    "opencode/plugins/whisperopencode-push.js".source = "${whisperopencodePush}/whisperopencode-push.js";

    # MCP server — excalidraw: the prebuilt dist stays in the Nix store;
    # the wrapper resolves it from there (nothing is deployed under
    # ~/.config/opencode/mcp/).

    # Prompts
    "opencode/prompts/memory-policy.md".source = memoryPolicy;
    "opencode/prompts/browse-policy.md".source = browsePolicy;
    "opencode/prompts/ai_engineer.txt".source = opencodeDir + "/prompts/ai_engineer.txt";
    "opencode/prompts/backend.txt".source = opencodeDir + "/prompts/backend.txt";
    "opencode/prompts/bug_hunter.txt".source = opencodeDir + "/prompts/bug_hunter.txt";
    "opencode/prompts/code_reviewer.txt".source = opencodeDir + "/prompts/code_reviewer.txt";
    "opencode/prompts/devops.txt".source = opencodeDir + "/prompts/devops.txt";
    "opencode/prompts/docs_writer.txt".source = opencodeDir + "/prompts/docs_writer.txt";
    "opencode/prompts/effectts.md".source = opencodeDir + "/prompts/effectts.md";
    "opencode/prompts/explore.txt".source = opencodeDir + "/prompts/explore.txt";
    "opencode/prompts/frontend.txt".source = opencodeDir + "/prompts/frontend.txt";
    "opencode/prompts/git.md".source = opencodeDir + "/prompts/git.md";
    "opencode/prompts/git.txt".source = opencodeDir + "/prompts/git.txt";
    "opencode/prompts/librarian.txt".source = opencodeDir + "/prompts/librarian.txt";
    # meta7 design coordinator, vendored verbatim from
    # https://gist.github.com/r17x/fb5d68381fa4cc4630b42740f72a1225
    # (meta7.prompt blob bf757762308676e008c2d55922839ac0735f1f61, fetched 2026-11-14).
    # Used by the `meta7` primary agent; run it from ~/Documents/dev/meta7.
    "opencode/prompts/meta7.prompt".source = opencodeDir + "/prompts/meta7.prompt";
    "opencode/prompts/oracle.txt".source = opencodeDir + "/prompts/oracle.txt";
    "opencode/prompts/performance.txt".source = opencodeDir + "/prompts/performance.txt";
    "opencode/prompts/refactor.txt".source = opencodeDir + "/prompts/refactor.txt";
    "opencode/prompts/security.txt".source = opencodeDir + "/prompts/security.txt";
    "opencode/prompts/test_writer.txt".source = opencodeDir + "/prompts/test_writer.txt";

    # Skills
    # Linked per directory (recursive) so each SKILL.md resolves inside its
    # own store directory. A per-file source resolves to
    # /nix/store/<hash>-hm_SKILL.md, and OpenCode then watches the parent of
    # that real path — all of /nix/store — which times out every startup.
    "opencode/skills/gitnexus-cli" = {
      source = opencodeDir + "/skills/gitnexus-cli";
      recursive = true;
    };
    "opencode/skills/gitnexus-debugging" = {
      source = opencodeDir + "/skills/gitnexus-debugging";
      recursive = true;
    };
    "opencode/skills/gitnexus-exploring" = {
      source = opencodeDir + "/skills/gitnexus-exploring";
      recursive = true;
    };
    "opencode/skills/gitnexus-guide" = {
      source = opencodeDir + "/skills/gitnexus-guide";
      recursive = true;
    };
    "opencode/skills/gitnexus-impact-analysis" = {
      source = opencodeDir + "/skills/gitnexus-impact-analysis";
      recursive = true;
    };
    "opencode/skills/gitnexus-refactoring" = {
      source = opencodeDir + "/skills/gitnexus-refactoring";
      recursive = true;
    };
  };
}
