# Changelog

## 2026-12-11

- Ensured every eligible fixed local data filesystem is configured for an automatic boot mount. Existing data-drive entries under /mnt now have noauto/automount options removed and gain nofail plus a finite device timeout when missing; user filesystem options and explicit device timeouts are preserved. Regression coverage verifies legacy fstab entries are repaired idempotently.

- Fixed repeat Kitty launches opening fullscreen: Cronos now enforces Kitty's normal tiled state and suppresses fullscreen/maximize events from the Cronos-owned DMS user module, because DMS regenerates its graphical window-rules file. The launcher also requests `--start-as=normal`; the exact prior owner-machine binding is upgraded only after a private backup.

- The Kitty state guard now lives in `binds-user.lua`, not DMS-generated `windowrules.lua`, so DMS GUI regeneration cannot discard the rule.

- Added the exact Git-provenance blob for the previously installed owner-machine acceptance helper to the backup-first session migrator, with regression coverage for its byte-for-byte backup before upgrade.

- Hardened owner-machine CI: ordinary pushes to `main` now run the complete automated test suite (all 43 `tests/test-*.sh` scripts), rather than a hand-picked subset. Live installer-state migration and desktop repair/acceptance now require a manual `workflow_dispatch` opt-in that defaults to disabled; workflow jobs are restricted to `main`.
- Fixed first-login recovery for comments-only DMS input modules: Cronos now restores its active managed input table, preserves existing comments, creates a rollback backup, and remains idempotent. Added regression coverage; owner-machine CI run #907 passed the complete automated suite and syntax checks. The current live-session repair remains an explicit manual opt-in.
- Owner-machine CI run [#879](https://github.com/sunxsaturn/cronos/actions/runs/48896491522) passed Bash/Python syntax checks and all 43 automated regression-test scripts on commit `11f1e44`. Lua 5.4 and ShellCheck were skipped because those optional tools are not installed on the runner; one sudo-only fixture also reported its documented skip.
- Corrected self-hosted runner documentation to reflect the successful owner-machine run #878 and to describe the persistent runner's security boundary and the explicit live-maintenance option.
- The project remains pre-release pending clean minimal-Arch installation, repeat-install, full graphical workflow, and physical hardware acceptance.


- Owner-machine CI run #526 passed all 44 workflow steps on the physical Arch runner. This validates the final docs/test-plan alignment, the Heroic/Whatsie Flathub fallback flow and the full existing suite; no application packages or host system configuration were changed.
- Owner-machine CI run #523 passed all 42 workflow steps on the physical Arch runner, including the new Heroic/Whatsie per-user Flathub fallback tests and native pacman manifest separation. The test plan now explicitly excludes GameMode and MangoHud. No packages or host system configuration were changed.
- Added the two explicitly approved Flathub fallbacks missing from the original application manifest: Heroic Games Launcher and Whatsie. Added a separate dry-run-first, per-user installer that preserves mismatched remotes, verifies the official Flathub URL, keeps GPG verification enabled, requires explicit approval and skips already-installed apps. Native Arch package resolution excludes Flathub IDs.

- Owner-machine CI run #487 passed on the physical Arch runner after adding unattended-apply approval gates. Privileged/configuration helpers reject `--yes` unless the top-level installer has already obtained explicit approval; production paths/tools are fixed and isolated test overrides remain confined to test mode. The run also passed the dynamic storage and Thunar/Volman regression tests plus the complete existing suite; no packages or host configuration were changed.
- Owner-machine CI run #452 passed all workflow steps on the registered physical Arch runner; the dynamic-storage and Thunar Volman changes passed their regression tests, and the live storage preview preserved the mounted data SSD without changing host state.
- Replaced the former single-SSD storage allowlist with a dry-run-first dynamic local-volume planner. It uses UUID-based stable mountpoints, preserves existing mounts, excludes removable/unsupported/ambiguous devices, and applies only with explicit root approval and a backed-up atomic fstab update. Fresh-install multi-disk validation remains pending.
- Configured Thunar Volman to automatically mount inserted removable drives/media without auto-opening windows, and added the Thunar daemon to session autostart. Mocked Xfconf rollback now covers both Thunar channels; physical device insertion/ejection still requires graphical acceptance.

All notable cronos changes will be documented here.

## Unreleased

- Added the guarded staged installer orchestrator with one approval, full package upgrade, base services, safe storage/firewall setup, SDDM theme, DMS user session, per-user Flathub fallbacks, resumable stage markers and final SDDM enablement. The public `install.sh` is enabled as a development/pre-release installer; fresh minimal-Arch installation and physical graphical acceptance remain release gates.

- Removed the arbitrary 100-wallpaper prerequisite: first-run DMS setup now links every supported image in the approved local collection, so the existing 48-image library is ready for graphical rotation testing. Source files are never copied, moved, or modified.

- Initialized the public repository foundation and recorded the approved specification.
- Added a read-only official-package source checker and deterministic fail-closed tests.
- Added read-only Arch/hardware/storage preflight and disk inventory.
- Added DMS 2.1 / Hyprland 0.57 Lua configuration fragments for shortcuts, input, layout and workspace/window rules.
- Added Kitty, Zsh and Starship starter configurations.
- Added a Hyprshot region wrapper that saves a PNG and copies the same image bytes to the Wayland clipboard.
- Added a dry-run-first, user-only configuration deployer with preservation of non-empty files, backups, rollback and symlink-containment tests.
- Added DMS-native XDG autostart entries for Firefox, Spotify, Steam and Discord, with staggered launches, process checks and a graphical toggle path.
- Added a guarded DMS session setup helper and tests for the Hyprland 0.57+ version requirement.
- Added a Swayimg 5.7 profile and Lua tests for fullscreen, 100% scale, image navigation, metadata, zoom, temporary view rotation and slideshow controls without source-file write actions.
- Added reversible Thunar preference configuration with dry-run preview, explicit apply, private backups, rollback, path containment and idempotency tests.
- Added DMS-native wallpaper color integration: dark GTK/Adw and Papirus defaults, GTK-backed Qt theme settings, live Kitty Matugen includes and ANSI-based Starship prompt colors.
- Added a one-time DMS first-run power/screen safety service: AC/battery idle timeouts remain disabled, automatic lock/DPMS/suspend defaults are applied through DMS IPC, and existing DMS profiles are preserved.
- Extended the read-only package checker to validate the full transitive dependency closure in pacman print-only mode; fresh-Arch validation remains outstanding.
- Configured GitHub Actions to run exclusively on the owner's physical Arch Linux machine. GitHub-hosted runners and pull-request triggers are disabled; CI performs no package installation.
- Added a read-only CI check resolving all required package manifests and their transitive dependencies from the physical host's cached official Arch repositories; no database refresh or installation is performed.
- Installer remains disabled until fresh-install, repeat-run, storage-safety and physical-hardware gates pass.

- Added Easy Effects background-mode autostart with duplicate-process protection and a DMS graphical enable/disable control.

- Added read-only wallpaper-library discovery on the physical Arch runner; it checks the secondary volume is mounted, confirms its expected UUID, and counts only plausible wallpaper/background directories without changing the disk or DMS state.

- Historical initial wallpaper seeding required 100 source images; that threshold was removed on 2026-12-11. Current setup links every supported local image into the DMS catalogue and leaves originals untouched.

- Historical initial storage setup used an explicit allowlist for one ext4 data SSD; it was superseded by the dynamic UUID-based local-volume planner recorded in the 2026-12-11 entry.

- Owner-machine CI run #143 passed end-to-end after the storage helper fixture corrections; added a read-only live data-disk mount preview to subsequent owner-machine CI runs.

- Confirmed the physical SSD already has the approved UUID/mountpoint and a compatible nofail fstab entry. The storage helper now preserves extra safe options such as `noatime` and `x-systemd.device-timeout=10s` instead of forcing an unnecessary rewrite.
- Added the official-Arch gImageReader GTK + Tesseract workflow for on-demand Portuguese/English OCR, with a separate searchable PDF export that uses an invisible text overlay. The source document is preserved; graphical acceptance remains pending.
- Extended owner-machine CI to resolve hardware-conditional graphics packages, including the AMD graphics stack, from official Arch metadata without refreshing databases or installing packages.
- Fixed the first-wallpaper session path when the source image uses an uppercase extension; the generated catalogue normalizes extensions to lowercase, and a mixed-case regression test now covers the match.
- Added XF86 media controls for previous/play/next, PipeWire mute, and clamped 5% volume adjustment through DMS-managed shortcuts; CI now checks the bindings while physical Fn-row event validation remains a release gate.

- Switched media, mute and volume shortcuts to DMS 2.1's documented native MPRIS/audio IPC, avoiding a parallel direct control path and keeping device controls integrated with the shell.

- Removed the redundant `playerctl` dependency after switching media keys to DMS's native MPRIS IPC.

- Switched media playback, mute and 5% volume shortcuts to DMS 2.1's documented native MPRIS/audio IPC; removed the redundant `playerctl` dependency.
- Added non-root fresh Arch metadata validation: official core/extra/multilib repository database archives are downloaded over HTTPS into disposable temporary pacman DB/cache paths and resolved without changing the host's pacman state or installing packages.

- Connected DMS 2.1's native update panel to Cronos approval policy: daily `checkupdates` discovery, AUR/Flatpak sources disabled, explicit confirmation, root-only Timeshift RSYNC snapshot, private log, and full `pacman -Syu --needed`. Physical-runner regression tests cover cancellation and failure safeguards.

- Added a dry-run-first Timeshift initializer that targets only the ext4 root UUID, disables scheduled snapshots, excludes home and mounted data, preserves existing configurations, and requires explicit root confirmation to create a new config. Added mocked regression tests and owner-machine CI coverage; real snapshot/restore remains a release gate.

- Added a DMS application launcher for Timeshift initialization. DMS session setup deploys the root-confirmed helper and desktop entry without automatically changing system configuration; launcher validation is included in physical-runner CI.

- Added the original Cronos Qt6 SDDM greeter, a non-destructive root-only theme installer, and a DMS launcher for manually refreshing a private login-wallpaper snapshot. The snapshot helper restricts sources to the user's home or approved SSD UUID and preserves original images; owner-machine regression tests cover the safety boundaries. Real greeter preview/login remains a release gate.

- Added required official packages for Python helper execution, sudo-controlled approvals, Qt6 SVG fallback rendering, and Qt6 WebP wallpaper snapshots; policy checks now enforce these manifest entries. Owner-machine CI run #231 passed the complete workflow, including SDDM tests and QML lint.

- Added an isolated-namespace success-path test for Timeshift initialization and reserved `--apply --yes` for a previously approved main-installer transaction; normal DMS setup continues to require the user's exact confirmation.

- Added DMS/Matugen-driven Cronos-Papirus-Dark folder icon accents: the user-owned theme inherits upstream Papirus-Dark, overrides only generic folder icons, excludes yellow/orange/brown hue families, and preserves existing icons and Matugen settings. Added owner-runner regression coverage for palette generation, config safety and DMS deployment; graphical GTK/Qt acceptance remains open.

- Applied the approved official Vimix XCursor theme at 24 px in Hyprland/session environment and GTK defaults. The system intentionally leaves `HYPRCURSOR_THEME` unset because the Arch Vimix package is XCursor-only; runtime cross-toolkit validation remains open.

- Added an official nftables default-deny firewall table and a guarded setup helper that refuses to replace existing managers/rulesets, validates nftables and systemd configuration, and rolls back only Cronos-owned files on activation failure. Added isolated mocked regression tests and an owner-only CI step; live networking validation remains a fresh-install gate.

- Added a guarded official-Arch package bootstrap: AMD/ext4 host checks, fresh official package/dependency resolution, safe multilib enablement with a private pacman.conf backup, one explicitly approved full system upgrade/install transaction, and a completion marker for repeat runs. Added mocked regression coverage; the public installer remains gated by exact-commit CI and runtime preflight as a development/pre-release installer; complete fresh-install and graphical acceptance remain release gates.

- Added a guarded NetworkManager/Bluetooth service setup transaction with existing-manager conflict detection, exact service-state preservation and rollback after partial failure. SDDM remains a separately validated final login-stage operation; owner-machine CI covers mocked setup, idempotency and rollback.

- Enabled the one-time DMS power/screen safety helper under `hyprland-session.target` after DMS session integration, and added regression coverage that confirms the helper is activated only with the compositor session.

- Added explicit DHCPv4/v6 client-reply exceptions to the default-deny firewall so NetworkManager can obtain address leases; no application ports are opened. Updated the firewall regression test to allow only these exact inbound UDP tuples.

- Integrated the approved Thunar preferences into first DMS session setup; it uses the existing Xfconf helper, private backups and rollback, and never overwrites unrelated user configuration.

- Added a guarded Zsh login-shell helper and isolated tests. It changes only the intended regular desktop account after approval, requires `/usr/bin/zsh` in `/etc/shells`, and restores the previous shell if verification fails; next-login confirmation remains a fresh-install gate.

- Added the official `xfconf` package to the required desktop manifest because the first DMS session applies the approved Thunar defaults through `xfconf-query`.
