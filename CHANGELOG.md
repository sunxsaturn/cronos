# Changelog

All notable cronos changes will be documented here.

## Unreleased

- Initialized the public repository foundation and recorded the approved specification.
- Added a read-only official-package source checker and deterministic fail-closed tests.
- Added ShellCheck, Bash syntax, package policy and screenshot workflow tests to CI.
- Added read-only Arch/hardware/storage preflight and disk inventory.
- Added DMS 2.1 / Hyprland 0.57 Lua configuration fragments for shortcuts, input, layout and workspace/window rules.
- Added Kitty, Zsh and Starship starter configurations.
- Added a Hyprshot region wrapper that saves a PNG and copies the same image bytes to the Wayland clipboard.
- Added a dry-run-first, user-only configuration deployer with preservation of non-empty files, backups, rollback and symlink containment tests.
- Added DMS-native XDG autostart entries for Firefox, Spotify, Steam and Discord, with staggered launches, process checks, and a graphical toggle path.
- Added a guarded DMS session setup helper and tests for the Hyprland 0.57+ version requirement.
- Added a Swayimg 5.7 profile and Lua tests for fullscreen, 100% scale, image navigation, metadata, wheel/keyboard zoom, rotation and slideshow playback without source-file write actions.
- Added Swayimg deployment to the user configuration deployer.
- Extended the read-only package checker to validate the full transitive dependency closure in pacman print-only mode, and added tests for unapproved dependency sources and resolution failures. The check uses cached sync databases; fresh-Arch validation remains outstanding.
- Recorded the DMS 2.1 stable feature boundary, including clipboard persistence defaults and idle-management safeguards; documented the official Vimix XCursor fallback strategy and deferred cross-toolkit runtime checks.
- Installer remains disabled until fresh-install, repeat-run, storage-safety and physical-hardware gates pass.
