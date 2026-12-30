# Pi Desktop in Blood — Feasibility & Architecture Plan

- **Date:** 2026-12-30
- **Status:** Draft (pre-M0 spike)
- **Target repo:** `kebun` (NixOS flake for `ume` and `sakura`)
- **Goal:** Design, build, package, and wire a native desktop GUI for the **Pi** coding agent (`earendil-works/pi`) written in **Blood** (`anomalyco/blood`, `pkg/ui`), following kebun's OpenCode Desktop packaging and Home Manager ownership patterns so the user can migrate from OpenCode to Pi cleanly.

---

## 1. Verified Upstream & Host Baseline

Checked against `ume`'s pinned `nixpkgs` (`nixos-unstable`) and live upstream tags:

| Dependency | Upstream target | Pinned nixpkgs on `ume` | Fit |
|---|---|---|---|
| Blood toolchain | `anomalyco/blood` `v0.0.26` (`blood-0.0.26-linux-x86_64.tar.gz`, 144 MB, SHA-256 `48d85595...`) | Not in nixpkgs | Package prebuilt binary + `std-store` + pinned `v0.0.26` source tree for offline `pkg/*` |
| C compiler (`BLOOD_CC`) | Clang >= 19 (`-std=c23`) | `clang` **21.1.8** | Ready |
| GPU renderer | `wgpu-native` v29 | `wgpu-native` **29.0.1.1** | Exact match |
| Linux window/text libs | Wayland, XCB, xkbcommon, FreeType, HarfBuzz, Fontconfig, DBus, Vulkan | `wayland` 1.26.0, `libxcb` 1.17.0, `libxkbcommon` 1.13.2, `freetype` 2.14.3, `harfbuzz` 14.5.1, `fontconfig` 2.18.3, `dbus` 1.16.4, `vulkan-loader` 1.4.363.0 | All present |
| Pi coding agent | `earendil-works/pi` `v1.12.0` (`nix/package.nix`, `importNpmLock`, offline workspace build, Node >= 22.19) | `nodejs_22` **22.23.5** | Ready; upstream `nix/package.nix` already handles offline build + `installCheckPhase` |

### Key Technical Capabilities Verified in Blood `v0.0.26`

1. **Subprocess stdio pipes (`std.sys.IoChild`):** `std.sys.spawn_io(cmd, std.sys.SpawnOptions.piped())` provides `write_all`, `write_some`, `close_stdin`, `read_stdout_some`, `read_stdout_within(timeout_ns)`, `read_stderr_within`, `try_wait`, `wait_within`, `abort`, and `close`. No custom C FFI is needed to spawn and drive `pi --mode rpc`.
2. **Native event-loop FD wakes (`ui.app.Runner` + `Shell.fd`):** `ui.app.Runner` supports `sh.fd(fd, Msg.RpcReadable)` (backed by `Window.watch_fd`) plus `sh.every(...)`. A background `std.tasks.PoolTasks` worker can continuously read `pi`'s stdout pipe, push parsed events into `std.sync.Channel<RpcEvent>`, and poke a wakeup pipe fd so the UI wakes immediately on streaming deltas with zero busy-spin.
3. **Headless testing:** `pkg/ui` supports both unit-level `ui.FakeShell` + `ui.OutlineText` (`w.step_with` / `w.input_with`) and compiled Linux `--headless-render out.png --frames 2` rendering checks.
4. **Linux header/link mechanism (`pkg/ui/package.blood` + `pkg/ui/linux/ui_linux.h`):** Blood clears `CPATH` and `C_INCLUDE_PATH` when compiling native C sources and relies on `__has_include(...)` to emit `.blood.deplibs` entries (`optional=wayland-client`, `optional=wgpu_native`, etc.). Without explicit `-I`/`-L` flags via a `BLOOD_CC` wrapper (named without `.sh`, e.g., `wgpu-clang`), `pkg/ui` silently compiles fail-closed headless stubs (`ui.run` returns `2`). Passing `-DUI_LINUX_HAS_SHELL=1 -DUI_LINUX_HAS_WGPU=1 -DUI_LINUX_HAS_TEXT=1 -DUI_LINUX_HAS_XRANDR=1` turns any missing header into a hard build error.

---

## 2. Components & Repository Layout

Mirroring kebun's `packages/opencode/`, `lib/opencode-overlay.nix`, `modules/opencode-memory.nix`, and `home/features/opencode.nix`:

### 2.1 Blood Toolchain (`packages/blood/`)
- `packages/blood/default.nix`:
  - Fetches `blood-0.0.26-linux-x86_64.tar.gz` (verified against upstream `SHA256SUMS.txt`).
  - Installs `blood` + `std-store/` together under `$out/libexec/blood/`, patches ELF interpreter/RPATH (`autoPatchelfHook` + `stdenv.cc.cc.lib`).
  - Fetches `anomalyco/blood` `v0.0.26` source tarball (`passthru.src`) so Nix derivations can resolve first-party `pkg/*` (`ui`, `ui.app`, `motion`, `diff`, etc.) 100% offline inside the Nix sandbox.
  - Builds a Nix-aware `wgpu-clang` wrapper (`passthru.wgpuClang`, no `.sh` suffix) around `pkgs.clang` 21 that injects:
    - `-DUI_LINUX_HAS_SHELL=1 -DUI_LINUX_HAS_WGPU=1 -DUI_LINUX_HAS_TEXT=1 -DUI_LINUX_HAS_XRANDR=1`
    - `-I` paths for `wgpu-native`, `wayland`, `libxcb`, `libxkbcommon`, `freetype` (`/freetype2`), `harfbuzz`, `fontconfig`, `dbus`
    - `-L` and `-Wl,-rpath` paths (preserved on `-###` linker probes so Blood's `ld.lld` probe does not drop them)
  - Exposes `$out/bin/blood` wrapped with `BLOOD_STD_STORE=$out/libexec/blood/std-store` and `BLOOD_TOOLCHAIN=local`.

### 2.2 Pi CLI Packaging (`packages/pi/pi.nix`, `packages/pi/default.nix`, `lib/pi-overlay.nix`)
- `packages/pi/pi.nix`:
  - Fetches `earendil-works/pi` `v1.12.0` via `builtins.fetchTarball` (avoiding IFD, matching `packages/opencode/opencode-v2.nix`) and calls upstream's `${src}/nix/package.nix` directly (`callPackage "${src}/nix/package.nix" { source = src; }`).
  - Keeps upstream's `installCheckPhase` (verifies `pi --version`, native TUI/clipboard `.node` addons, and `@silvia-odwyer/photon-node`).
- `packages/pi/default.nix`:
  - Managed `pi` wrapper (matching `packages/opencode/default.nix`): pins execution to `${pkgs.pi}/bin/pi`, disables unmanaged self-updates, strips ambient GitHub token variables (`GITHUB_TOKEN`, `GH_TOKEN`, etc.) before tools/extensions run.
- `lib/pi-overlay.nix`:
  - Exposes `pkgs.blood`, `pkgs.pi`, and `pkgs.pi-desktop`.
  - Applied to **both** NixOS (`modules/aspects.nix`) and nested Home Manager (`home/features/pi.nix`) so HM never drifts or falls back.

### 2.3 Blood Desktop App (`packages/pi/desktop/` + `packages/pi/pi-desktop.nix`)
In-tree Blood project under `packages/pi/desktop/` compiled offline by `packages/pi/pi-desktop.nix`:

```
packages/pi/desktop/
├── package.blood          # Manifest (deps on ui, ui.app, motion, diff via local/offline Blood v0.0.26 tree)
├── src/
│   ├── main.blood         # Entrypoint, CLI flags (--cwd, --session, --pi-bin, --headless-render), Runner loop
│   ├── rpc_types.blood    # Typed commands, responses, session events, extension_ui_request/response
│   ├── rpc_framing.blood  # Strict LF-only JSONL splitter (never splits U+2028/U+2029) & JSON encoder/decoder
│   ├── rpc_client.blood   # IoChild process manager + PoolTasks reader/writer + wakeup pipe fd
│   ├── state.blood        # Pure Elm-style AppState + reduce(mut state, msg) (fully unit-testable)
│   ├── diff.blood         # Diff parser/formatter for edit/write tool calls & workspace diff inspection
│   ├── theme.blood        # Rose Pine Dawn (default, matching lib/palette.nix) + Dark theme tokens
│   ├── views.blood        # Top-level split layout (sidebar, transcript, diff drawer, composer, status footer)
│   └── modals.blood       # Extension UI dialogs (confirm/select/input/editor) & model/thinking picker
└── tests/
    ├── rpc_framing_tests.blood
    ├── state_tests.blood
    └── ui_tests.blood     # Headless ui.FakeShell + ui.OutlineText interaction tests
```

#### Runtime & Protocol Architecture
- **Sidecar model:** `pi-desktop` wrapper sets `PI_DESKTOP_PI_BIN=${managedPi}/bin/pi` (matching OpenCode Desktop's store-pinned sidecar; no self-updater).
- **Framing:** Strict byte-level LF (`0x0A`) framing with optional preceding CR (`0x0D`) strip, honoring `rpc.md` continuously on stdout while keeping stderr in a bounded diagnostics ring buffer (never parsed as protocol JSON).
- **Run lifecycle:**
  - Tracks `isStreaming`, `activeRun`, and `agent_settled` (distinguishing `agent_end` from `agent_settled` so retries/compaction/queued steering stay visibly active).
  - Reconstructs streaming messages from delta-only `message_update` (`text_delta`, `thinking_delta`, `toolcall_delta` keyed by `contentIndex`), replacing blocks with authoritative `text_end`/`thinking_end`/`toolcall_end` and the full message on `message_end`.
  - During streaming, composer sends `prompt` with `streamingBehavior: "steer"` (default) or `"followUp"` (selectable toggle), and `Esc` sends `clear_queue` followed by `abort` and restores cleared queue text to the composer.
- **Bidirectional Extension UI (`rpc-extension-ui.md`):**
  - Blocking dialogs (`confirm`, `select`, `input`, `editor`) push onto a modal queue and emit `extension_ui_response` with matching `id` (`confirmed`, `value`, or `cancelled: true`).
  - Fire-and-forget (`notify`, `setStatus`, `setWidget`, `setTitle`, `set_editor_text`) update toast notifications, footer status badges, composer widgets, window title, and composer buffer.
- **Shutdown:** Closing the window triggers orderly shutdown: close Pi's stdin, wait briefly for clean exit, then `abort()` only on timeout.

#### Nix Derivation (`packages/pi/pi-desktop.nix`)
- Offline build in Nix sandbox:
  - Uses `blood`, `blood.wgpuClang`, and pinned `blood.src` (`v0.0.26`).
  - Runs with `HOME=$TMPDIR`, `BLOOD_DB=$TMPDIR/blood.db`, `BLOOD_TOOLCHAIN=local`, `BLOOD_OFFLINE=1`, `BLOOD_CC=${blood.wgpuClang}/bin/wgpu-clang`.
  - Produces `$out/libexec/pi-desktop/pi-desktop` and wraps `$out/bin/pi-desktop` with `PI_DESKTOP_PI_BIN`, `LD_LIBRARY_PATH` including `vulkan-loader` and runtime X/Wayland/font libraries as needed, and a `.desktop` entry (`Pi Desktop`) + SVG icon.
- `checks.x86_64-linux.pi-desktop` (via `modules/pi.nix`, mirroring `modules/opencode-memory.nix`):
  - Runs `blood check` + `blood test` (framing, state, headless UI tests).
  - Verifies `readelf -d` on the compiled binary lists `libwgpu_native.so`, `libwayland-client.so`, `libharfbuzz.so`, and `libfreetype.so` (proving Linux desktop renderer linked, not headless stubs).
  - Runs an isolated RPC smoke test spawning the real store `pi --mode rpc --no-session` (e.g., `get_state` / `get_available_models` + orderly EOF shutdown) without requiring network/API keys.

### 2.4 Home Manager, Flake Outputs & ADR
- `modules/pi.nix` (imported in `modules/default.nix`): exposes `flake.packages.x86_64-linux.{blood,pi,pi-desktop}` and `flake.checks.x86_64-linux.pi-desktop`.
- `modules/aspects.nix`: adds `(import ../lib/pi-overlay.nix)` to `nixpkgs.overlays`.
- `home/features/pi.nix` (imported in `modules/users.nix`):
  - Applies `(import ../../lib/pi-overlay.nix)` to nested HM.
  - Installs managed `pi` wrapper and `pkgs.pi-desktop`, prepends managed `pi` to `home.sessionPath`.
  - Does **not** HM-manage mutable runtime state under `~/.pi/` (sessions, OAuth/API credentials, caches, installed packages); only manages explicitly declarative files if introduced later.
  - Keeps OpenCode untouched so both coexist during migration.
- `docs/adr/0023-pi-desktop-in-blood.md`: records decisions, trust boundaries, Blood pre-alpha pin/upgrade workflow, and verification results.

---

## 3. Risks & Mitigations

| Risk | Severity | Mitigation |
|---|---|---|
| **Offline `pkg/ui` dependency resolution in Nix sandbox** (`source: .Blood` normally clones GitHub) | High | Test in **M0** first: either point `BLOOD_PKG_OFFICIAL_REPO` at a local bare/initialized git clone of `blood.src` tagged `v0.0.26` inside `$TMPDIR`, or wire workspace `.Path` deps directly into a copy of `blood.src/pkg/*`. Prefer whichever works cleanly with `--offline --frozen` and `allow_callbacks: ["blood_ui_live_relayout_cb"]` (note: `pkg/ui/README.md` says `allow_callbacks` is accepted only on `.Blood` and `.Git` deps — so `BLOOD_PKG_OFFICIAL_REPO` pointing at a local git repo of `blood.src` tagged `v0.0.26` is the primary candidate to validate in M0!). |
| **Blood clears `CPATH`/`C_INCLUDE_PATH` & silent headless-stub fallback** | High | Pass `-DUI_LINUX_HAS_SHELL=1 -DUI_LINUX_HAS_WGPU=1 -DUI_LINUX_HAS_TEXT=1 -DUI_LINUX_HAS_XRANDR=1` in `wgpu-clang` so missing headers fail the build; assert `DT_NEEDED` libs via `readelf -d` in the check derivation. |
| **Read-only `/nix/store` `std-store` & `$HOME=/homeless-shelter`** | Medium | Validate in M0 whether `BLOOD_STD_STORE=/nix/store/.../std-store` works read-only alongside `--db $TMPDIR/blood.db` and `HOME=$TMPDIR`; if `blood` writes beside `std-store`, copy `std-store` into `$TMPDIR` during `buildPhase`. |
| **Pre-alpha Blood (`v0.0.26`, no back-compat)** | Medium | Pin exact tarball SHA-256 and matching `v0.0.26` source tree; keep app code modular and well-tested (`blood test`) so future bumps (`blood rewrite`) are mechanical. |
| **Linux `pkg/ui` platform limitations** | Low–Med | Upstream `pkg/ui` on Linux currently lacks Wayland IME (`text-input-v3` disabled/incomplete), screen reader, horizontal scroll, and `ui.desktop` (returns `Unsupported`). Design around vertical scrolling, built-in `ui.field`/`ui.editor`, keyboard shortcuts, and `wl-copy`/`wl-paste` via `std.sys.Process` if clipboard helpers are needed. |
| **`wgpu-native` v29 Vulkan runtime & memory footprint** | Low | `wgpu-native` v29 reserves 128 MiB GPU / 64 MiB host blocks by default (fine on `ume` RX 9060 XT & `sakura` Renoir); ensure `vulkan-loader` and `mesa`/driver ICD discovery work in runtime wrapper (`LD_LIBRARY_PATH` / RPATH). |
| **Pi upstream `nix/package.nix` vs pinned nixpkgs** | Low | Verify `nix build .#pi` in M1; override `nodejs_22` or hash pins only if pinned nixpkgs diverges. |

---

## 4. Milestones

### M0 — Feasibility Spike: Blood Toolchain + `pkg/ui` Window under `nix build` (Gate)
- Package `packages/blood/default.nix` (`v0.0.26` binary + `std-store` + pinned `v0.0.26` source + `wgpu-clang` wrapper).
- Create minimal `packages/pi/desktop/` hello-window app (`ui.app.run` / `ui.app.Runner` with Rose Pine Dawn background + button + `ui.FakeShell` test).
- Package `packages/pi/pi-desktop.nix` and wire temporary/early `modules/pi.nix` flake outputs (`packages.x86_64-linux.{blood,pi-desktop}`).
- **Gate:** `nix build .#blood` and `nix build .#pi-desktop` succeed inside the Nix sandbox on `ume`; `readelf -d` confirms `libwgpu_native.so`, `libwayland-client.so`, `libharfbuzz.so`, `libfreetype.so` are linked; `blood test` passes headless UI tests. **If blocked (e.g., offline `pkg/ui` resolution or Clang/wgpu-native incompatibility), stop and report.**

### M1 — Pi Packaging + Blood RPC Client Core
- Package `packages/pi/pi.nix` (`earendil-works/pi` `v1.12.0`), `packages/pi/default.nix` (hardened managed wrapper), and `lib/pi-overlay.nix`. Verify `nix build .#pi` passes `installCheckPhase`.
- Implement `rpc_types.blood`, `rpc_framing.blood` (strict LF JSONL), and `rpc_client.blood` (`IoChild` + `PoolTasks` worker + wakeup pipe fd + orderly stdin-EOF shutdown).
- Add unit tests (chunked reads, CRLF/U+2028/U+2029 preservation, response correlation, event parsing) and an isolated smoke test against real `pi --mode rpc --no-session`.

### M2 — Session & Chat UI
- Implement `theme.blood` (Rose Pine Dawn default from `lib/palette.nix` + Dark toggle), `state.blood`, and `views.blood` over `ui.app.Runner` + `Shell.fd` wakeup.
- Features:
  - Working-directory & session header/sidebar (`get_state`, `get_messages`, `new_session`, `switch_session`, `set_session_name`).
  - Streaming conversation view: user bubbles, assistant markdown/text streaming (`text_delta`), collapsible thinking blocks (`thinking_delta`), tool-call cards (`tool_execution_start`/`update`/`end` with status/duration/error highlight), bash streaming (`bash_execution_update`).
  - Composer: prompt submission, during-streaming `steer` / `followUp` selector, `Esc` (`clear_queue` + `abort` + restore text), error/compaction/retry banners.
- Headless `ui.FakeShell` tests covering prompt send, streaming delta assembly, and abort.

### M3 — Approvals, Diff Review, Model & Thinking Picker
- Implement `modals.blood` for bidirectional `extension_ui_request` dialogs (`confirm`, `select`, `input`, `editor`) and fire-and-forget UI events (`notify`, `setStatus`, `setWidget`, `setTitle`, `set_editor_text`).
- Implement `diff.blood` + diff viewer panel/drawer for file-modifying tool calls (`edit`/`write` args/results) and workspace `git diff` preview with syntax-toned +/- highlighting.
- Implement interactive Model Picker (`get_available_models`, `set_model`, search/filter) and Thinking Level selector (`get_available_thinking_levels`, `set_thinking_level`), plus session stats (`get_session_stats`: tokens, cost, context %) and manual `compact` button.
- Headless UI + unit tests for modal approval responses, diff rendering, and model switching.

### M4 — Kebun Wiring, Checks, ADR & Docs
- Wire `lib/pi-overlay.nix` into `modules/aspects.nix` and `home/features/pi.nix`; import `home/features/pi.nix` in `modules/users.nix`.
- Add desktop entry (`share/applications/pi-desktop.desktop`) and SVG icon; bundle managed `pi` sidecar path into `pi-desktop` wrapper.
- Finalize `checks.x86_64-linux.pi-desktop` in `modules/pi.nix` (unit + headless UI + ELF linkage + real `pi --mode rpc` smoke).
- Write `docs/adr/0023-pi-desktop-in-blood.md` and update `CLAUDE.md`.
- Run `nix fmt`, `nix build .#checks.x86_64-linux.pi-desktop`, and verify both `nix build .#nixosConfigurations.ume.config.system.build.toplevel` and `nix build .#nixosConfigurations.sakura.config.system.build.toplevel` (no `switch`, no `git commit`).
