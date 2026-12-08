# Plan: retire the vendored Omarchy, keep its functionality

Status: draft, 2026-12-08. Not authoritative; it becomes an ADR once a direction is chosen.

## Why

- Upstream moves fast and away from kebun. v4.6.0 (2026-12-05, 1785 commits after
  kebun's pin `8a787b6`) dropped the SDDM theme kebun's greeter is built from,
  replaced it with an Arch-boot-tied splash greeter, made the screensaver a
  `/usr/lib` binary, moved the webcam overlay to `ffplay`, and broke 3 of kebun's
  5 build-time patches. Every re-vendor is a migration, not a bump.
- Kebun uses a small slice of a large tree: of ~530 (now ~690) `bin/` verbs,
  about 40 distinct verbs are referenced by kebun code. The rest is Arch
  machinery (pacman, limine, mkinitcpio, plymouth, ufw, secure boot) that kebun
  trims, stubs or ignores.
- The pin also holds Hyprland at 0.56.2, because upstream's Lua defaults are
  loaded verbatim and 0.57 tightened `hl.bind` validation.

## What kebun gets from Omarchy today (inventory, 2026-12-08)

Call-site counts are `grep` hits outside `packages/omarchy/`.

| Area | What kebun consumes | Main consumers |
|---|---|---|
| Bar + panels | QuickShell `shell/` tree: workspaces, clock, indicators (DND, nightlight, recording, stay-awake), tray, keyboard layout, weather, elsewhen, system-update, tailscale, agents, bluetooth, network (iwd patch, ADR-0012), audio, monitor, power; user `~/.config/omarchy/shell.json` adds a custom `wireguard` command widget | `home/features/omarchy-shell.nix`, `omarchy-shell` (12) |
| Notifications | Shell is the notification daemon; `omarchy-notification-send` (41 call sites), dismiss/invoke/history/silencing binds | `packages/scripts/default.nix`, `hyprland.nix` |
| Launcher + menus | `omarchy-menu` route tree (7), dmenu mode `omarchy-menu-select` (10) / `omarchy-menu-input` (1), app grid/search, emoji picker, clipboard history (`omarchy-clipboard-open`) | kebun menu scripts, `webapps.nix`, `menu-omarchy` |
| Keybinding cheatsheet | `o.bind` helper + `omarchy-menu-keybindings` (renders `hyprctl binds` + Lua dofile) | `hyprland.nix` (SUPER+K) |
| Lock / idle / sleep | Lock plugin (PAM `omarchy-lock-password`), idle plugin (300 s lock from `shell.json`), `omarchy-system-lock`, `omarchy-toggle-idle`, `omarchy-system-sleep-monitor` + `-sleep-lock` (pre-suspend inhibitor) | `modules/aspects/desktop.nix`, `home/features/sleep-lock.nix` |
| OSD | `omarchy-osd` through `omarchy-audio-output-volume` (7), `omarchy-brightness-display` (6), `omarchy-audio-input-mute`, `omarchy-audio-output-switch` | media-key binds |
| Capture | `omarchy-capture-screenshot` (7) / `-region` (6) / `-text` (OCR) / `-qr` / `-screenrecording` (+webcam overlay, resize); `omasnap` editor; capture check in `modules/omarchy-capture-check.nix` | PRINT binds, capture menu |
| Nightlight | `omarchy-toggle-nightlight` (hyprsunset) | bind + indicator |
| Battery | `omarchy-notification-battery` | laptop bind |
| Tailscale | bar widget + `omarchy-tailscale-receive` user service (Taildrop to ~/Downloads) | `home/features/tailscale-receive.nix`, `modules/aspects/networking.nix` |
| Agent accounts | `omarchy-agent-account-home` registry behind the `claude` wrapper; agents panel (usage, account switching) | `packages/claude-account`, `home/common.nix` |
| Hyprland base | `$OMARCHY_PATH/default/hypr/{bootstrap,helpers,envs,looknfeel,input,windows,require_optional}.lua`, the `o.bind`/`o.launch` helpers, the capture submap | `home/features/hyprland.nix` |
| Theming | `theme.nix` renders `colors.toml`/`shell.toml` with upstream's template engine from `lib/palette.nix`; the `omarchy.ttf` icon font | `omarchy-shell.nix` |
| Greeter | `default/sddm/omarchy` QML theme (re-skinned, ADR-0011) + `default/sddm/hyprland.lua` greeter compositor config | `modules/aspects/desktop.nix` |
| Misc | `omarchy-launch-floating-terminal-with-presentation`, `omarchy-hyprland-monitor-scaling` (+ monitor-restack patch), browser launcher, `omarchy-toggle-bar` | menus, display panel |

## Options

**A. Fork and freeze ("kebun-shell").** Copy the needed parts of the tree as of
`8a787b6` into `packages/kebun-shell/`: `shell/` QML, the ~40 verbs and their
callees, the Lua defaults, and the SDDM theme. Rename the `omarchy-*` verbs,
delete the rest, apply kebun's patches in-tree instead of at build time, and
stop tracking upstream.
- \+ Keeps 100 % of the functionality and UX, lowest risk, and doable in small
  steps. Hyprland can be upgraded freely once the Lua defaults are kebun's own.
- − Kebun maintains ~140 QML files and a few dozen bash scripts written for
  Arch, with no upstream security fixes (several past bumps were driven by
  shell security fixes). MIT licensed, so a fork with attribution is fine.

**B. Replace with maintained Nix-native components.** Use a QuickShell desktop
shell that ships a NixOS/Home Manager module (candidates to evaluate in
phase 0: Noctalia, DankMaterialShell, Caelestia) for the bar, notifications,
launcher, lock, OSD and panels. Cover the rest with single-purpose tools:
hypridle/hyprlock or the shell's own lock, grim + slurp + satty/swappy,
gpu-screen-recorder, cliphist, hyprsunset, tesseract/zbar scripts.
- \+ Maintained upstream, packaged for Nix, much less code owned by kebun.
- − Visual and behavioural change, and the bespoke parts must be rebuilt: agents
  panel, elsewhen, network status for iwd, `omarchy-menu-select` dmenu
  semantics, the keybinding cheatsheet, and theme rendering.

**C. Hybrid (recommended).** Phase 1 is A, done minimally, to decouple from
upstream right away. After that, swap areas for B-style components one at a
time wherever a maintained component is clearly better. Each area sits behind
a stable kebun interface (`kebun-notify`, `kebun-menu-select`, `kebun-lock`,
`kebun-capture`, …), so call sites stop naming the implementation.

## Recommended plan (C)

### Phase 0: decide and prepare (no behaviour change)
1. Write an ADR choosing C (or A or B) and the first-wave replacements.
2. Add stable kebun verbs as thin shims over today's omarchy verbs:
   `kebun-notify`, `kebun-menu-select`, `kebun-menu-input`, `kebun-lock`,
   `kebun-osd-volume`, `kebun-osd-brightness`, `kebun-capture`. Migrate the
   ~100 call sites in `packages/scripts/default.nix`, `hyprland.nix` and
   `webapps.nix` to them. This is mechanical and testable with
   `nixos-rebuild build`.
3. Evaluate candidate shells on a spare TTY session against the inventory
   table above. Record the gaps.

### Phase 1: own the foundations (unblocks Hyprland upgrades)
4. **Hyprland Lua base.** Inline the upstream `default/hypr/*.lua` that kebun
   loads (helpers, envs, looknfeel, input, windows, bootstrap, `o.bind`) into
   `home/features/hyprland/` as kebun-owned Lua. Drop the `$OMARCHY_PATH`
   dofile. Then bump Hyprland to 0.57.x and fix validation errors
   (`created` → `created_early`, `misc` → `layers` options, duplicate keys).
5. **Greeter.** Copy the already re-skinned SDDM theme and the greeter
   `hyprland.lua` into `packages/sddm-theme-kebun/` so they stop depending on
   the omarchy tree (ADR-0011 behaviour unchanged). Test on the non-daily host
   first, with a TTY fallback login confirmed. The greeter is the lockout risk.
6. **Agent accounts.** Replace `omarchy-agent-account-home` with a small
   `claude-account` registry (`claude-account use|list|current`, mapping a
   name to `CLAUDE_CONFIG_DIR`), keeping the `claude` wrapper's contract.
   Optionally fold the Claude Desktop profiles (`claude-desktop-profiles.nix`)
   into the same registry.
7. **System services.** Move the sleep-lock monitor and the Taildrop receiver
   into `packages/scripts` (they are short bash scripts) and point the user
   units at them.

### Phase 2: swap shell areas (one per change, each revertible)
8. Notifications + OSD, then launcher/menus (keep `kebun-menu-select` dmenu
   semantics), then lock/idle (keep the pre-suspend inhibitor and the PAM
   service name or rename both together), then the bar and panels.
9. Bespoke widgets that a new shell lacks get small replacements, or are
   dropped deliberately and listed in the ADR: agents usage, elsewhen,
   tailscale, the wireguard command widget, iwd network status.
10. Keybinding cheatsheet: a kebun script that renders `hyprctl binds -j`
    descriptions into the menu. It keeps the "descriptions are load-bearing"
    rule from CLAUDE.md.
11. Theming: render the new components' configs straight from
    `lib/palette.nix` (no upstream template engine). Retire `theme.nix` and
    `omarchy.ttf`.

### Phase 3: delete
12. Remove `packages/omarchy/`, `OMARCHY_PATH`, `omarchy-capture-check.nix`,
    the `omarchy-*` verb names, and the `~/.local/state/omarchy` HM files.
    Update CLAUDE.md, the README graph and the parity backlog.

## Verification per change
- `nix build .#nixosConfigurations.{sakura,ume}.config.system.build.toplevel`
- After switch: `systemctl --failed`, `systemctl --user --failed`,
  `journalctl -b -p warning`; SUPER+K cheatsheet complete; lock, unlock and
  suspend-lock; notifications; volume/brightness OSD; PRINT / region / OCR /
  recording; greeter login from a cold boot (TTY fallback ready).

## Open questions for the operator
- Is the current look (bar layout, menu UX) something to preserve exactly,
  or is a different-looking maintained shell acceptable?
- Which bespoke widgets are must-keep (agents panel, elsewhen, weather,
  tailscale, system-update)?
- Greeter: keep SDDM, or move to greetd + a simpler greeter?
