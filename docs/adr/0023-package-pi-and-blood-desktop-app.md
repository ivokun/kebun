# ADR-0023: Package Pi and Build a Native Pi Desktop App in Blood

- Status: Accepted
- Date: 2026-12-30
- Deciders: Ivokun
- Tags: pi, blood, desktop, gui, nix, wayland, wgpu

## Context

Kebun runs OpenCode V2 (`packages/opencode/`, ADR-0016) as its primary coding
agent alongside an Electron/native desktop GUI. We want to evaluate and adopt
**Pi** (`earendil-works/pi`) as a clean migration option without removing
OpenCode, and provide a native Linux Wayland/Vulkan desktop frontend matching
kebun's Rose Pine Dawn palette (`lib/palette.nix`) and supply-chain discipline:

- Every runtime executable is pinned in Nix and wrapped against ambient GitHub
  tokens and unmanaged self-updates.
- Builds run strictly offline inside the Nix sandbox.
- Mutable user state (`~/.pi/`) stays outside Home Manager ownership.

**Blood** (`anomalyco/blood` `v0.0.26`) provides `pkg/ui` (Wayland/XCB +
`wgpu-native` v29 + HarfBuzz/FreeType/Fontconfig), `std.sys.spawn_io`
(`IoChild`) for full-duplex subprocess stdio, `std.tasks.PoolTasks` +
`std.sync.Channel`, and headless `ui.FakeShell` testing — all matching ume's
pinned `nixpkgs` (`clang` 21.1.8, `wgpu-native` 29.0.1.1, `nodejs_22` 22.23.5).

## Decision

1. **Pi CLI packaging (`packages/pi/pi.nix` + `packages/pi/default.nix`).**
   - Fetch `earendil-works/pi` `v1.12.0` via `builtins.fetchTarball` (zero IFD,
     matching `packages/opencode/opencode-v2.nix`) and call upstream's
     `${src}/nix/package.nix` directly (`installCheckPhase` preserved).
   - Wrap execution with `packages/pi/default.nix`: pin to `${pkgs.pi}/bin/pi`,
     strip `GITHUB_TOKEN`, `GH_TOKEN`, `GITHUB_PERSONAL_ACCESS_TOKEN`,
     `GITHUB_ENTERPRISE_TOKEN`, `GH_ENTERPRISE_TOKEN`, and
     `PI_SELF_UPDATE_COMMAND`, set `PI_SKIP_VERSION_CHECK=1` (the real flag in
     Pi v1.12.0), and block `pi update` (bare, `self`, `pi`, `--force`, `-f`)
     and `pi upgrade` while allowing `pi update <source>` for user extensions.

2. **Blood v0.0.26 toolchain (`packages/blood/default.nix`).**
   - Package the prebuilt `blood-0.0.26-linux-x86_64.tar.gz` (SHA-256 pinned),
     keeping `blood` and `std-store/` together under `$out/libexec/blood/`
     with `autoPatchelfHook`. Wrap `$out/bin/blood` with default
     `BLOOD_STD_STORE` and `BLOOD_TOOLCHAIN=local`.
   - Expose `passthru.src` (`github:anomalyco/blood/v0.0.26`) for offline
     `pkg/*` builds.
   - Expose `passthru.wgpuClang` (named `wgpu-clang`, no `.sh` suffix so Blood
     recognizes it as Clang) wrapping `pkgs.clang` with
     `-DUI_LINUX_HAS_SHELL=1 -DUI_LINUX_HAS_WGPU=1 -DUI_LINUX_HAS_TEXT=1 -DUI_LINUX_HAS_XRANDR=1`
     and explicit `-I` / `-L` / `-Wl,-rpath` paths for `wgpu-native`, `wayland`,
     `libxcb`, `libxkbcommon`, `freetype`, `harfbuzz`, `fontconfig`, and `dbus`.
     Omit link flags on `-v`/`--version`/`-c` probes while preserving `-L` and
     `-Wl,-rpath` on `-###` linker probes and links.

3. **Offline workspace workaround for Blood's FHS confinement.**
   - Blood v0.0.26's external-package FFI depfile verifier
     (`compiler/emit/native/probe/paths.blood`: `np_system_header_roots`)
     whitelists only FHS header roots (`/usr/include`, `/usr/lib`, etc.) and
     rejects NixOS headers under `/nix/store/...-glibc-*-dev/include`.
   - `packages/pi/pi-desktop.nix` therefore builds inside an isolated offline
     Blood workspace in `$TMPDIR/ws` copying real directories (Blood rejects
     symlinked package dirs) from `blood.src/pkg/{abi,color,gpu,motion,ui,verify}`
     alongside `packages/pi/desktop`.

4. **Pi Desktop Blood app (`packages/pi/desktop/` + `packages/pi/pi-desktop.nix`).**
   - `rpc_types.blood`, `rpc_framing.blood`, and `rpc_client.blood` implement
     strict LF-only JSONL framing (preserving UTF-8 `U+2028`/`U+2029`), typed
     commands/responses/events/extension UI records, bounded stderr ring
     diagnostics, and a `PoolTasks` `IoChild` worker with orderly stdin-EOF →
     `wait_within` → `abort()` shutdown.
   - `state.blood`, `theme.blood`, `diff.blood`, `modals.blood`, and
     `views.blood` keep `AppState` + `reduce` 100% pure (no `RpcClient` inside)
     for headless `ui.FakeShell` + `ui.OutlineText` testing: Rose Pine Dawn
     default (verbatim `lib/palette.nix` hexes) + Dark toggle, split sidebar +
     transcript + composer, streaming delta reconstruction (`willRetry` →
     `agent_settled`), `AbortRun` (`clear_queue` + `abort` + composer restore),
     bidirectional Extension UI modal queue and fire-and-forget toasts/statuses/
     widgets/title/editor text, Model and Thinking pickers, unified/tool Diff
     Review drawer (`git diff --no-color` run outside pure `reduce`), and
     session stats + `compact`.
   - Wrapper sets `--set-default PI_DESKTOP_PI_BIN` to the managed `pi` wrapper,
     appends `git` to `PATH`, adds runtime `LD_LIBRARY_PATH`, and ships a
     `.desktop` entry and Rose Pine Dawn SVG icon.
   - `checkPhase` runs `blood check desktop`, `blood test` (unit, framing,
     diff, state, headless UI, and live `pi --mode rpc --no-session` roundtrip),
     and asserts `DT_NEEDED` for `libwgpu_native.so`, `libwayland-client.so`,
     `libharfbuzz.so`, and `libfreetype.so`.

5. **Overlay, Home Manager boundary, and flake checks.**
   - `lib/pi-overlay.nix` exposes `blood`, `pi`, and `pi-desktop` and is
     applied to **both** NixOS (`modules/aspects.nix`) and nested Home Manager
     (`home/features/pi.nix`).
   - `home/features/pi.nix` (imported by `modules/users.nix`) installs the
     managed `pi` wrapper and `pkgs.pi-desktop`, prepends managed `pi` to
     `home.sessionPath`, sets `PI_SKIP_VERSION_CHECK = "1"`, leaves `~/.pi/`
     unmanaged, and leaves OpenCode intact so both coexist.
   - `modules/pi.nix` exposes `flake.packages.x86_64-linux.{blood,pi,pi-desktop}`
     and `flake.checks.x86_64-linux.pi-desktop`.

## Consequences

### Positive

- Full native Linux Wayland/Vulkan coding-agent GUI built 100% offline with a
  2.3 MiB release binary and ~10s clean rebuilds.
- Same supply-chain boundary as OpenCode: pinned packages, stripped ambient
  GitHub tokens, blocked unmanaged self-updates, and isolated `~/.pi/` state.
- Pure Elm-style reducer + `ui.FakeShell` tests + live Pi RPC roundtrip run in
  every `nix build .#pi-desktop` check.

### Negative

- Blood `v0.0.26` is pre-alpha with no backwards-compatibility guarantee; bumps
  require updating the prebuilt tarball hash, `blood.src` hash, and running
  `blood check`/`blood test` (using `blood rewrite` as needed).
- Upstream `pkg/ui` on Linux currently lacks Wayland IME (`text-input-v3`),
  screen reader support (AT-SPI bridge incomplete), and horizontal scrolling.
- Blood `v0.0.26` external-package FFI confinement rejects NixOS `/nix/store`
  glibc headers, requiring the local copied workspace until upstream adds
  configurable system header roots.
- Blood `std.sys` lacks a pure-Blood `pipe()`/`eventfd()`, so `Runner` polls
  `RpcClient.drain_into` via `sh.every("rpc", 16ms)` instead of an FD wake.

### Neutral

- OpenCode V2 and `opencode-desktop` remain installed and configured unchanged.
- `std.os.args()` in Blood omits `argv[0]`; `parse_cli_args` iterates from `0`.
- `pi-desktop` runtime `git diff` invokes `git` from its wrapped `PATH`.

## References

- `packages/blood/default.nix`
- `packages/pi/{pi.nix,default.nix,pi-desktop.nix,desktop/}`
- `lib/pi-overlay.nix`, `modules/pi.nix`, `home/features/pi.nix`
- ADR-0014: workstation trust boundaries
- ADR-0016: OpenCode V2 migration (packaging/wrapper pattern)
- ADR-0019: local-first memory checks (`modules/opencode-memory.nix` pattern)

## M5 Live Hardening & UI Redesign

Post-M4 live testing surfaced three functional defects and guided an
OpenCode-inspired Rose Pine Dawn redesign:

- **Idle RPC survival & live recovery (`rpc_client.blood`, `state.blood`, `main.blood`).**
  `IoChild.read_stdout_within` fails with `IoKind.TimedOut` on every 10 ms idle
  poll slice; treating all errors as stream end previously closed stdin and
  exited Pi immediately with code 0. The worker now ignores `TimedOut`,
  `WouldBlock`, and `EINTR` (`IoKind.Other { code: std.os.EINTR }`), checks
  `try_wait()` before treating EOF as exit, and acts as a supervisor loop
  supporting `RpcCommand.Restart` (`Msg.RestartPi`) while preserving `cwd` and
  active session path. Verified by a 200 ms live-Pi idle-survival regression
  test in `rpc_client_tests.blood`.
- **Footer cost formatting (`state.blood`).** Extracted `format_stats` and
  `format_tokens_compact` building the literal `$` via `0x24u8` (avoiding
  Blood's `$$` escape bug).
- **Real Pi JSONL session metadata & resumption (`sessions.blood`).** Reads a
  bounded 192 KiB head + 64 KiB tail sample from each `.jsonl` file (real
  sessions include a ~46 KiB system message before the first user prompt),
  extracts `id`, `cwd`, `project`, `title` (latest `session_info.name`, else
  first user message, else `New session`), and compact timestamp, sorts
  newest-first, skips empty `system` entries and attaches `toolResult` payloads
  onto matching tool cards on `get_messages`, and reloads only on non-cancelled
  `switch_session`.
- **OpenCode-inspired UI polish (`theme.blood`, `markdown.blood`, `views.blood`, `modals.blood`).**
  Warm surface tokens (`sidebar_bg`, `card_bg`, `divider`, `hover`, `active`,
  `code_bg`, `user_bubble_bg`, `diff_add_bg`, `diff_del_bg`, `accent_bg`,
  `accent_text`), 1pt hairline dividers, collapsible sidebar + breadcrumb
  header, centered 800pt reading column, right-aligned user bubble, card-free
  Markdown assistant messages, compact single-line tool rows, welcome empty
  state with 2×2 starter cards, floating rounded composer card with segmented
  `Steer | Follow-up` control and `↑`/`■` morphing action button, quiet footer,
  elevated Model/Thinking/Extension UI modals, and right-anchored slide-over
  Diff Review drawer with file filter tabs.

## M6 OpenCode Desktop v2.6 (Rune) Parity

After M5 stabilized live RPC and session persistence, M6 brought Pi Desktop's
visual design, workspace layout, and keyboard navigation into parity with
OpenCode Desktop v2.6 (Rune):

- **Default theme & selectable Rose Pine (`theme.blood`).** Exact OpenCode
  v2.6 Light/Dark tokens from `apps/desktop/assets/theme.json` are now the
  default (`ThemePack.OpenCode`), with **Rose Pine Dawn/Main** retained as a
  selectable alternate (`ThemePack.RosePine`) in Settings › Appearance alongside
  `ColorScheme` (`System`/`Light`/`Dark`), zoom scale (`90%`/`100%`/`110%`/`125%`),
  and OpenCode's 9 deterministic letter-avatar swatch pairs and typography scale.
- **Global shell & session tabs (`views.blood`, `modals.blood`).** 40pt global
  top bar with horizontal session tabs (avatar chip, UTF-8 safe truncated title,
  Working/Blocked status dot, `×`, `+`), collapsible 248pt Home sidebar on
  `bg_deep`, Search Sessions palette (`Ctrl+P`), and rounded-10 inset `bg_base`
  workspace cards.
- **Session header, Find bar, Markdown & tool panels (`views.blood`, `markdown.blood`).**
  Session header with avatar, title, `…` overflow menu, and right-pane split
  toggle; inline Find bar (`Ctrl+F`) with match count, prev/next navigation, and
  2pt accent highlight bar; OpenCode `14/22.4` Markdown with bordered fenced code
  blocks and `wl-copy` Copy buttons (`wl-clipboard` added to wrapper `PATH`);
  `Checks`-style grouped tool panel (2+ tool calls), single-line compact rows
  otherwise, and reply Copy button.
- **Right tabbed Review pane (`diff.blood`, `review_pane.blood`).** Side-by-side
  `± Files Changed N ×` card with filterable file tree, `A`/`M`/`D` status
  chips, Split and Unified diff views with `FACE_TABULAR_MONO` line numbers, 2pt
  colored gutter bars, tinted row backgrounds, and `⇕ N unmodified lines` hunk
  separators.
- **Floating composer & Settings (`views.blood`, `settings_view.blood`, `modals.blood`).**
  Floating composer card with `/` built-in slash command popup and `@`
  workspace-file mention popup (populated best-effort from `git ls-files`),
  `provider / model`, thinking, and `Steer | Follow-up` chips, plus a `30×30`
  `↑`/`■` action button. Full Settings screen (`Ctrl+,`) wires live color
  scheme, theme pack, zoom, reduce motion (mapped to `WindowSpec.motion`),
  timeline width (`Focused`/`Comfortable`/`Wide`), diff view mode, shortcuts
  reference, and models/providers. Modal sizes follow OpenCode's `dialog.rs`
  constants: Normal (`480×368`) and Large (`680×600`).

### Keyboard Shortcuts

Blood maps Linux `Ctrl` to `ui.Mods { cmd: true }` (matching
`pkg/ui/window/core.blood`):

| Shortcut | Action |
|---|---|
| `Enter` (composer focused) | Submit prompt or built-in slash command (`.SubmitPrompt`) |
| `Esc` | Dismiss topmost modal/menu/find bar, else abort run (`.AbortRun`) |
| `Ctrl+N` | New session (`.NewSession`) |
| `Ctrl+K` | Toggle Model Picker (`.ToggleModelPicker`) |
| `Ctrl+B` | Toggle sidebar (`.ToggleSidebar`) |
| `Ctrl+F` | Open Find in session bar (`.OpenFindBar`) |
| `Ctrl+P` | Open Search Sessions palette (`.OpenSearchSessions`) |
| `Ctrl+D` | Toggle right Review pane (`.ToggleRightPane`) |
| `Ctrl+,` | Open / toggle Settings (`.ToggleSettings`) |

### Verified Blood `v0.0.26` `pkg/ui` Limitations

- `SharedDocument` / `v.editor` / `Scene.edit_document` are not wired into
  `ui.app.Runner`; the composer uses a borderless single-line `v.field` with
  `v.on_key(Enter, {}, .SubmitPrompt)`.
- `View.text` is single-style per node (no wrapping mixed-span rich-text flow);
  Markdown prose paragraphs flatten inline markers cleanly so long lines wrap
  without clipping, while headings, code blocks, code chips, bold-only lines,
  lists, and blockquotes receive dedicated styles.
- Neither `v.scroll` nor `ui.app.Runner` exposes programmatic scroll-to-bottom
  (`scroll_to` exists only on `ui.VList` / `v.list`).
- Linux Wayland IME (`text-input-v3`) and AT-SPI screen reader support remain
  unimplemented upstream.
- An embedded Terminal PTY tab in the right pane is deferred because
  `pkg/ui/terminal` pulls in `http`/`image`/`pty`/`vt`, C FFI
  (`pty.c`/`kitty_transfer.c`), and raw `HostEvent` plumbing outside `Runner`.
- `overlay: true, blocks_input: true` scrims intercept outer root `v.key(...)`
  bindings, so every overlay modal declares its own `Escape` handler.

## Notes

- Date proposed: 2026-12-30
- Date accepted: 2026-12-30
- Proposed by: Neon / Helium (Luvus team)
- Accepted by: Ivokun
