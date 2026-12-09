# cronos — Implementation plan

## Current status

- [x] Confirmed sunxsaturn/cronos existed before the first commit, with main as its default branch.
- [x] Consolidated the approved specification and decisions through Q106; Q107 remains unanswered.
- [x] Added categorized package manifests, explicit official-repository policy, static safety checks and CI.
- [x] Executed GitHub Actions CI; the first package-source checker release passed run #5.
- [x] Added a read-only local pacman package-source checker and deterministic rejection tests.
- [x] Extended package-source validation to inspect pacman's complete transitive dependency closure in print-only mode, with deterministic tests for foreign dependency sources and resolver failure.
- [x] Added read-only Arch/hardware/storage preflight and a disk inventory; neither changes storage.
- [x] Added a Hyprshot region wrapper that saves PNG and copies identical bytes to the Wayland clipboard.
- [x] Added DMS 2.1 / Hyprland 0.57 Lua fragment templates, Kitty, Zsh and Starship starter configurations.
- [x] Added a safe, dry-run-first user config deployer with backups, rollback, symlink containment, and repeat-run tests.
- [x] Added DMS-native XDG autostart entries for Firefox, Spotify, Steam and Discord, with staggered launches and duplicate-process checks.
- [x] Added a version-gated DMS setup helper that attaches DMS to Hyprland's native session target without global desktop autostart.
- [x] Connected the Hyprland session target to xdg-desktop-autostart.target and validated all desktop entries.
- [x] Added a Swayimg 5.7 profile for fullscreen/original-size viewing, metadata, keyboard/mouse-wheel zoom, temporary rotation and slideshow controls; included mocked API and source-file safety tests.
- [x] Added screenshot workflow tests and Lua/shell static checks to CI.
- [ ] Validate all packages against freshly synchronized official Arch metadata on a fresh minimal Arch installation; the current read-only checker itself uses cached sync databases.
- [x] Implemented a dry-run-first, user-scoped configuration deployer with preservation, backup, rollback and path-containment tests.
- [ ] Implement the privileged package/system configuration transaction and integrate all tested components into the public installer.
- [ ] Complete the base Hyprland + DMS session and verify it on a clean physical Arch installation. DMS configuration/setup helpers are prepared; runtime validation remains outstanding.
- [ ] Add remaining application integrations in validated stages (Thunar, Papers/OCR, audio, wallpaper/Matugen, appearance, updates and snapshots).
- [ ] Run physical-machine validation after the user's fresh Arch installation.
- [ ] Tag and publish a v1 release only after all release gates pass.

## Stage 1 — Repository foundation

1. Maintain one authoritative specification and decision log.
2. Resolve every package against official Arch metadata, including dependency closure and repository source. The current read-only resolver checks the machine's existing local sync databases and uses pacman print mode for the complete transitive closure; fresh metadata validation on a clean Arch installation remains a release gate.
3. Fail CI on AUR helpers/repos, forbidden packages, duplicate desktop stacks, duplicate manifest entries and unsafe installer states.
4. Run shell linting, Lua syntax checks and repository tests on every push and pull request.
5. Keep the public installer fail-closed until it performs a tested, coherent installation.

## Stage 2 — Base desktop

- Detect minimal Arch, architecture, hardware, displays, existing configurations and storage with read-only preflight.
- Install Hyprland, DMS, portals, Polkit, SDDM, networking, AMD graphics, PipeWire/WirePlumber, Kitty and Zsh from permitted sources.
- Seed DMS-owned Lua fragments without overwriting existing user settings.
- Configure the no-idle-lock/no-screen-off/no-suspend policy and safe firewall.
- Validate a clean login/session before continuing.

## Stage 3 — Applications and daily workflows

- Install required applications and utilities.
- Configure Thunar and validate archive workflows graphically.
- Configure Swayimg and its tested version-compatible configuration.
- Configure Papers using native behavior plus Hyprland window grouping where needed.
- Implement the on-demand OCR copy workflow without AUR.
- Integrate application autostart/workspaces, Hyprshot, DMS clipboard and audio routing.

## Stage 4 — Personalization

- Matugen wallpaper generation and consumers.
- Papirus-Dark overlay generation and rollback.
- Font/cursor consistency, SDDM wallpaper snapshot, DMS panel, window appearance, animation and keybinding controls.
- Preserve local wallpaper files and active wallpaper across reboot.

## Stage 5 — Maintenance and safety

- Approval-based update checks/transactions, full upgrades only, snapshots, logs and notifications.
- Storage detection and a reviewed mount plan with no destructive operations.
- GameMode for supported games; no MangoHud.
- Configuration snapshots and restore procedures; no personal-file backup automation.

## Stage 6 — Validation and release

- Static policy checks, shell linting, Hyprland/DMS runtime config validation, unit/integration tests.
- Fresh minimal Arch install and repeat-run test.
- Validate UI workflows and all mandatory applications.
- Physical AMD hardware validation. A VM is not sufficient evidence.
- Publish instructions and a versioned release only after all acceptance criteria pass.

## Release discipline

A successful GitHub commit means repository content was committed. It does not prove installation, deployment, UI behavior or physical hardware validation. Record results and limitations explicitly.
