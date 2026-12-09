# cronos — Implementation plan

## Current status

- [x] Confirmed `sunxsaturn/cronos` exists and is empty, with `main` as its default branch.
- [x] Read the 872-line master implementation prompt and the v1 specification from the user's Library.
- [x] Consolidated user choices through Q106.
- [x] Recorded upstream compatibility boundaries and unresolved Papers/OCR integration points.
- [ ] Complete repository foundation (manifests, policy tests, CI and installer design).
- [ ] Implement the guarded minimal-Arch preflight and package-source resolver.
- [ ] Implement the base Hyprland + DMS session.
- [ ] Add application/configuration integrations in validated stages.
- [ ] Run automated tests, then physical-machine validation after the user's fresh Arch installation.
- [ ] Tag and publish a v1 release only after all release gates pass.

## Stage 1 — Repository foundation

1. Maintain one authoritative specification and decision log.
2. Add manifests with package names, source, optionality, and rationale; resolve package names against live official Arch metadata.
3. Add automated policy checks that fail on AUR helpers/repos, forbidden packages, duplicate desktop stacks, and destructive storage commands.
4. Add shell linting and config validation workflows.
5. Keep the public installer fail-closed until it performs a tested, coherent installation.

## Stage 2 — Base desktop

- Detect minimal Arch, architecture, current hardware, displays, storage, and package database state.
- Install Hyprland, DMS, portals, Polkit, SDDM, networking, AMD graphics, PipeWire/WirePlumber, Kitty and Zsh from permitted sources.
- Configure the no-idle-lock/no-screen-off/no-suspend policy and safe firewall.
- Validate a clean login/session before continuing.

## Stage 3 — Applications and daily workflows

- Install required applications and utilities.
- Configure Thunar and validate all archive operations graphically.
- Configure Swayimg and its tested version-compatible Lua settings.
- Configure Papers using native behavior plus Hyprland window grouping where needed.
- Implement the on-demand OCR copy workflow without AUR.
- Implement Hyprshot save+clipboard behavior, DMS clipboard, audio routing and app/workspace startup.

## Stage 4 — Personalization

- Matugen wallpaper generation and consumers.
- Papirus-Dark overlay generation and rollback.
- Font/cursor consistency, SDDM wallpaper snapshot, DMS panel, window appearance, animation and keybinding controls.
- Preserve local wallpaper files and active wallpaper across reboot.

## Stage 5 — Maintenance and safety

- Approval-based update checks/transactions, full upgrades only, snapshots, logs and notifications.
- Storage detection/mount plan with no destructive operations.
- GameMode for supported games; no MangoHud.
- Configuration snapshots and restore procedures; no personal-file backup automation.

## Stage 6 — Validation and release

- Static policy tests, shell linting, Hyprland/DMS config validation, unit/integration tests.
- Fresh minimal Arch install and repeat-run test.
- Validate UI workflows and all mandatory applications.
- Physical AMD hardware validation. A VM is not sufficient evidence.
- Publish installation instructions and a versioned release only after passing the acceptance criteria.

## Release discipline

A successful GitHub commit means repository content was committed. It does not prove installation, deployment, UI behavior, or physical hardware validation. Record results and limitations explicitly.
