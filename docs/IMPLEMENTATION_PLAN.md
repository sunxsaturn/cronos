# cronos — Implementation plan

## Current status

- [x] Confirmed sunxsaturn/cronos existed before the first commit, with main as its default branch.
- [x] Consolidated the approved specification and decisions through Q106; Q107 remains unanswered.
- [x] Added categorized package manifests, explicit official-repository policy, static safety checks and CI.
- [x] Executed GitHub Actions CI; the first package-source checker release passed run #5.
- [x] Added a read-only local pacman package-source checker and deterministic rejection tests.
- [x] Extended package-source validation to inspect pacman's complete transitive dependency closure in print-only mode, with deterministic tests for foreign dependency sources and resolver failure.
- [x] Added read-only Arch/hardware/storage preflight and a disk inventory; neither changes system configuration or storage.
- [x] Replaced the single-drive allowlist with dynamic `lsblk` discovery of eligible fixed local data filesystems. The Python helper proposes stable UUID-based paths under `/mnt/cronos`, preserves existing UUID/PARTUUID/label mounts and mount options, excludes root/boot/swap/pseudo/unsupported/removable/read-only/ambiguous devices (including read-only flags inherited from parent disks), and requires root plus explicit approval for atomic fstab apply. A missing secondary volume is non-fatal (`nofail`); no format, partition, label, or file-content operations exist.
- [x] Added Heroic Games Launcher and Whatsie as the only documented Flathub fallbacks, with the official Arch Flatpak runtime, a separate per-user dry-run-first installer, remote URL/GPG trust protections, idempotent app installation and policy/CI tests. The native pacman resolver explicitly excludes Flathub application IDs; graphical launch and update behavior remain acceptance items.
- [x] Passed owner-machine CI run #526 on 2026-12-10 (physical Arch runner only): all 44 workflow steps succeeded, including Bash/Python syntax, repository policy, fresh official package metadata, native/Flathub manifest separation, guarded per-user Heroic/Whatsie Flathub installation tests, dynamic storage tests and read-only live storage inventory, DMS/user-config deployment, SDDM, Timeshift, firewall, Matugen/Papirus, Thunar/Thunar Volman, Lua, ShellCheck and desktop-entry validation. No packages were installed and no host storage/system configuration was changed.
- [x] Closed the unattended-apply gap across package, login-shell, base-service, firewall, SDDM, Timeshift, storage and user-config helpers: `--yes` is rejected unless a top-level installer transaction has already recorded explicit user approval. Production system paths/tools are fixed; isolated test overrides are only enabled in test fixtures. CI run #487 passed the new approval-gate regression checks.
- [x] Added a Hyprshot region wrapper that saves a PNG and copies identical bytes to the Wayland clipboard.
- [x] Added DMS-native media playback, mute, and 5%-step volume shortcuts using the documented DMS 2.1 MPRIS and audio IPC, removing the redundant playerctl dependency; the physical keyboard's Fn-row keysyms and live audio response still require runtime validation.
- [ ] Verify the physical Fn-row keysyms with `wev` and test volume/mute behavior with the active PipeWire output on the fresh Arch desktop.
- [x] Added DMS 2.1 / Hyprland 0.57 Lua fragments, Kitty, Zsh and Starship starter configurations.
- [x] Added a guarded Zsh login-shell helper: only the invoking desktop account (`SUDO_USER`) can be changed, `/usr/bin/zsh` must already be present in `/etc/shells`, system accounts are rejected, and failed verification restores the prior shell. Mocked tests cover dry-run, authorization and rollback; next-login behavior remains a fresh-install check.
- [x] Added a safe, dry-run-first user config deployer with backups, rollback, symlink containment and repeat-run tests.
- [x] Added DMS-native XDG autostart entries for Firefox, Spotify, Steam, Discord and background-mode Easy Effects, with staggered launches and duplicate-process checks.
- [x] Added a version-gated DMS setup helper and the Hyprland session target integration.
- [x] Integrated reversible Thunar defaults into first DMS session setup and configured Thunar Volman to automount removable drives/media without auto-opening or autorunning content; the Thunar daemon is deployed in XDG autostart and both Xfconf channels share the private backup/rollback flow.
- [x] Added a Swayimg 5.7 profile and Lua tests for fullscreen/original-size viewing, navigation, metadata, zoom, temporary rotation and slideshow controls without source-file write actions.
- [x] Added Thunar/Thunar Volman configuration with dry-run, explicit apply, HOME containment, cross-channel private backup, rollback and idempotency tests; deployment tests also verify the removable-volume autostart entry.
- [x] Added DMS-native Matugen theming defaults for GTK/Qt, DMS Papirus icon selection, Kitty live theme includes and ANSI-driven Starship prompt colors.
- [x] Added a user-owned Cronos-Papirus-Dark overlay that inherits official Papirus-Dark and replaces only generic folder icons. A DMS/Matugen custom template and post-hook constrain accents to red/green/blue/purple, preserve existing overlays and user icons, and have mocked regression coverage; visual GTK/Qt acceptance remains open.
- [x] Added a Matugen-generated Cronos-Dynamic-Cursor theme for both native Hyprcursor and legacy XCursor clients at 24 px, with the official Vimix cursor package supplying shapes the generated theme does not provide; cross-toolkit visual validation remains open.
- [x] Added a dedicated nftables default-deny firewall table and systemd unit, plus a dry-run-first, root-confirmed installer helper. It refuses existing firewall managers and non-empty rulesets, validates both nftables and systemd inputs, and rolls back only its own files if activation fails. Applying it on a real fresh installation and validating DHCP/DNS/IPv6/VPN remain acceptance gates.
- [x] Added immutable source acquisition and resume safety: the public installer resolves the main-branch SHA, requires a successful owner-machine CI run for that exact SHA, downloads by commit SHA, validates archive members and binds all stage markers to the source revision. Recovery automatically reuses the stored SHA after main advances.
- [x] Added automatic root-only Timeshift setup and a verified pre-desktop-configuration restore point with scheduled snapshots disabled and personal/external data excluded.
- [x] Added a guarded official-Arch package bootstrap transaction: AMD/ext4 preflight, required/conditional manifest selection, fresh official metadata/dependency validation, safe official multilib enablement with a private pacman.conf backup, one explicit full `pacman -Syu --needed` transaction, completion marker and repeat-run guard. It does not remove packages, use `--noconfirm`, or trigger a reboot; the public one-command entry point is enabled as a pre-release installer with explicit TTY approval, while fresh-install validation remains pending.
- [x] Added automatic, three-layer acceptance: run the full deterministic code/test suite before system configuration; verify installed OS/hardware/packages/services/storage/firewall/SDDM after the final install stage; and run a first-Hyprland-login session service that checks live Hyprland/DMS/audio/idle/keybinding/Thunar state. The final completion marker is created only after graphical acceptance passes. The physical clean-install and visual/peripheral gates remain open.
- [x] Added a guarded base-service transaction for NetworkManager and Bluetooth. It refuses active/enabled alternative network managers and unsupported/masked units, permits iwd as a NetworkManager backend, changes only necessary service states, and restores exact prior enabled/active state if a later action fails. SDDM remains a separate final login-stage operation.
- [x] Added a separate final-stage SDDM enablement helper. It requires the Cronos theme to be installed/selected, refuses another display manager and custom default targets, enables SDDM for the next boot and selects `graphical.target` without starting/restarting the greeter or interrupting the current session.
- [x] Added a user-owned Cronos-Papirus-Dark overlay that inherits official Papirus-Dark and replaces only generic folder icons. A DMS/Matugen custom template and post-hook constrain accents to red/green/blue/purple, preserve existing overlays and user icons, and have mocked regression coverage; visual GTK/Qt acceptance remains open.
- [x] Added first-run DMS power safety defaults using supported IPC, with one-time application, verification, and preservation of existing user profiles.
- [x] Enabled the first-run DMS safety helper specifically under `hyprland-session.target` after DMS session registration; it is no longer merely deployed without an activation link.
- [x] Changed CI so every job runs exclusively on the owner's physical Arch machine; GitHub-hosted runners and pull-request triggers are disabled.
- [x] Added Bash syntax, repository safety, package-source, screenshot, deployer, DMS-session and Thunar tests to the owner-machine workflow.
- [x] Confirmed the owner-machine-only CI workflow passes on the registered Arch host, including Bash syntax, ShellCheck, Lua, desktop-entry, Thunar and theme configuration checks. No GitHub-hosted jobs ran.
- [x] Ran the read-only required-package and full dependency-closure check against the physical Arch runner's cached official sync databases; the owner-machine CI passed without refreshing or changing pacman state.
- [x] Validate required and hardware-conditional packages against fresh official `core`, `extra`, and `multilib` repository databases on the physical Arch runner. The check uses HTTPS downloads into disposable pacman DB/cache paths and performs read-only package/dependency resolution; it does not refresh the live database or install packages.
- [ ] Execute the new package bootstrap against a clean minimal Arch installation; verify multilib configuration, real full-upgrade/package resolution, failure recovery and the completion marker.
- [ ] Validate the complete installation on a fresh minimal Arch installation with its own current package metadata.
- [x] Confirmed on the physical Arch runner that the approved SSD is mounted at `/mnt/SSD SATA` with UUID `17245c0f-83b2-4f51-ae23-fedac9c1c7c0` and a compatible existing fstab entry (`defaults,nofail,x-systemd.device-timeout=10s,noatime`); dynamic discovery preserves those options and does not change fstab.
- [x] Extended the dynamic storage tests to cover fixed SATA, whole-disk filesystems, LVM logical volumes, NTFS3 UID/GID mounts, inherited removable/read-only flags, occupied/non-empty mountpoints, missing disks, failed mounts, systemd reload rollback, idempotence and the explicit installer-approval gate. Owner-machine run #452 passed these tests.
- [x] Configured Thunar Volman for removable-drive/media automount while disabling autobrowse, autoopen and autorun. Deployed `thunar --daemon` through the XDG autostart installer and passed cross-channel backup/rollback and deployment tests in owner-machine run #452.
- [ ] Validate dynamic multi-disk discovery and boot mounting on a fresh minimal Arch installation. The privileged apply path has not been run on the current desktop; CI uses mocked devices and the owner-machine preview is read-only.
- [x] Composed the package, base-service, SDDM, dynamic storage, DMS/Thunar/Matugen and per-user Flathub components into a guarded staged installer orchestrator. It requests one explicit approval, logs progress, resumes completed stages after failure, enables SDDM last, and never reboots; CI tests the approval/order/failure/resume/repeat behavior.
- [ ] Validate the staged installer end-to-end on a fresh minimal Arch installation. Automatic test, system, and first-login acceptance are implemented; real package installation, physical device behavior and visual UI acceptance remain unverified until a fresh Arch run.
- [ ] Validate base services on fresh Arch hardware: Ethernet/Wi-Fi DHCP, DNS, IPv6, Bluetooth discovery/pairing and VPN behavior; confirm existing network managers were not modified.
- [ ] Complete the base Hyprland + DMS session on a clean physical Arch installation and record runtime evidence.
- [ ] Complete Thunar's actual graphical acceptance checks for ZIP/7z extract, extract-to and archive creation. Script tests do not prove context-menu operation.
- [ ] Validate the first-login Thunar preference application visually, and confirm ZIP/7z context-menu extraction and archive creation in the graphical file manager.
- [x] Added a read-only inventory of the expected local wallpaper volume; it refuses to inspect the path unless the data volume is mounted, confirms the expected disk UUID, and reports only counts for plausible wallpaper directories.
- [x] Updated the first-run DMS wallpaper initializer to build its private catalogue from every supported image in the approved local library, using symlinks only; the existing 48-image library is supported without an arbitrary 100-image threshold, and source files/existing DMS profiles remain untouched.
- [ ] Verify DMS wallpaper rotation and Matugen refresh/persistence in the graphical session with the complete local wallpaper catalogue.
- [ ] Verify no idle lock, monitor blanking/power-off, or suspend in the real DMS/Hyprland session after first-run defaults apply.
- [x] Added the official-Arch gImageReader GTK + Tesseract workflow for on-demand local OCR, Portuguese/English language data, and an invisible-text-overlay searchable-copy procedure; OCRmyPDF/AUR remains excluded.
- [ ] Complete the graphical OCR acceptance test: export a distinct searchable PDF, verify search/text selection in Papers, and confirm the source PDF is byte-identical afterwards.
- [ ] Complete audio-device behavior and verify Easy Effects profile persistence/background processing; finish remaining appearance and maintenance integrations.
- [ ] Validate GTK/Qt/Kitty theme propagation and Papirus icon consistency across native/Flatpak/XWayland apps in the physical session.
- [ ] Validate Vimix pointer appearance and the 24 px size in Hyprland, GTK, Qt, Electron/Chromium and XWayland; retain XCursor fallback until a matching Vimix Hyprcursor package is officially available.
- [ ] Validate wallpaper-triggered Matugen palette changes and Cronos-Papirus-Dark folder rendering in Thunar, GTK4, Qt and XWayland applications; confirm application logos and upstream Papirus assets remain unchanged.
- [ ] Validate the nftables policy on a fresh minimal install with ordinary networking, DHCP, DNS, IPv6 and VPN; enable only when no existing firewall manager/ruleset is present and after explicit approval.
- [ ] Complete fresh-install, repeat-run, storage-safety, and physical AMD hardware validation.
- [ ] Tag and publish a v1 release only after all release gates pass.

## Stage 1 — Repository foundation

1. Maintain one authoritative specification and decision log.
2. Resolve every package against official Arch metadata, including dependency closure and repository source. The read-only resolver checks either the host's cached sync databases or isolated temporary databases populated from current official repository metadata. Fresh minimal-install validation remains a separate release gate.
3. Fail CI on AUR helpers/repos, forbidden packages, duplicate manifests, duplicate desktop stacks and unsafe installer states.
4. Run syntax checks and deterministic tests on the owner's physical Arch machine only. Do not route untrusted pull requests to the persistent runner.
5. Keep public installation explicitly approval-gated and labeled pre-release until fresh-Arch, repeat-run, and graphical validation supports a v1 release.

## Stage 2 — Base desktop

- Detect minimal Arch, architecture, hardware, displays, existing configurations and storage with read-only preflight.
- Install Hyprland, DMS, portals, Polkit, SDDM, networking, AMD graphics, PipeWire/WirePlumber, Kitty and Zsh from permitted sources.
- Seed DMS-owned Lua fragments without overwriting existing user settings.
- Configure the no-idle-lock/no-screen-off/no-suspend policy and safe firewall.
- Validate a clean login/session before continuing.

## Stage 3 — Applications and daily workflows

- Install required applications and utilities.
- Configure Thunar preferences and validate archive workflows graphically.
- Configure Swayimg and its tested version-compatible configuration.
- Configure Papers using native behavior plus Hyprland window grouping where needed.
- [x] Implement and document the on-demand local OCR copy workflow with official Arch gImageReader/Tesseract packages; retain the graphical acceptance test as a release gate.
- Integrate application autostart/workspaces, Hyprshot, DMS clipboard and audio routing.

## Stage 4 — Personalization

- Matugen wallpaper generation and consumers.
- [x] Papirus-Dark folder overlay generation and rollback; only the two generic folder icons are overridden.
- Font/cursor consistency, SDDM wallpaper snapshot, DMS panel, window appearance, animation and keybinding controls.
- Preserve local wallpaper files and active wallpaper across reboot.

## Stage 5 — Maintenance and safety

- [x] Integrate DMS-native daily update discovery/notifications with AUR and Flatpak sources disabled; `cronos-update` requires explicit approval, checks repository/lock/root/Timeshift safety, creates a root-only system snapshot, and runs only full `pacman -Syu --needed`. Physical-runner CI covers approval, cancellation, snapshot failure, package-lock and unsupported-root guards.
- [x] Added a dry-run-first Timeshift initializer for ext4 root-only RSYNC configuration: root UUID destination, scheduled snapshots disabled, explicit exclusions for personal and mounted data, safe refusal of existing incompatible files, and exact root-only approval for creation. Automated tests now also exercise a confirmed apply inside an isolated user namespace when supported; real-device initialization and snapshot/restore remain release gates.
- [x] Exposed the Timeshift initializer through a DMS application launcher and a root-confirmed desktop wrapper; session setup deploys the helper without modifying `/etc` or enabling snapshots.
- [x] Added an original Qt6 SDDM greeter theme with masked password input, session/layout selectors, translucent styling, live clock and a bundled SVG fallback; the guarded installer preserves existing theme selections and creates only a new drop-in.
- [x] Added a DMS launcher that snapshots the current wallpaper into a root-owned SDDM asset only after explicit confirmation; it validates image contents, source ownership, home/approved SSD path containment, and the SSD UUID. Source wallpapers remain untouched.
- [x] Declared Python, sudo, Qt6 SVG and Qt6 image-format plugins as required official packages because the installer helpers, SDDM fallback and selected wallpaper formats rely on them.
- [x] Owner-machine CI run #231 passed all required automated tests; Qt6 QML lint, Lua validation and ShellCheck were explicitly skipped because those tools/components were not installed. No package installation or system configuration mutation occurred.
- [x] Owner-machine CI run #270 passed all 34 workflow steps, including official package/dependency resolution, DMS session deployment, Timeshift safety, SDDM theme/wallpaper, Papirus overlay, Matugen config, theme integration and Thunar regression tests. QML lint, Lua and ShellCheck were explicitly skipped because optional tools/components were unavailable. No package installation or system configuration mutation occurred.
- [ ] Validate Timeshift initialization and a real update on a fresh minimal Arch installation; verify the snapshot target is the root UUID and never perform a real upgrade without explicit approval.
- [ ] Validate the DMS Timeshift launcher graphically, including sudo authentication, explicit confirmation, and cancellation without modifying existing configuration.
- [ ] Preview the SDDM theme with `sddm-greeter-qt6 --test-mode`, verify the current wallpaper snapshot, test session/layout selection and complete a real login on the fresh Arch system.
- [ ] Validate the final SDDM enablement transaction on fresh Arch hardware; confirm `graphical.target` on next boot, the greeter launches with the chosen session/layout, and the current session was not interrupted.
- Storage detection and a reviewed mount plan with no destructive operations.
- No GameMode or MangoHud; retain Steam and required official graphics/audio compatibility.
- Configuration snapshots and restore procedures; no personal-file backup automation.

## Stage 6 — Validation and release

- Static policy checks, syntax/lint checks where host tools are available, Hyprland/DMS runtime config validation, and unit/integration tests.
- Fresh minimal Arch install and repeat-run test.
- Validate UI workflows and all mandatory applications.
- Physical AMD hardware validation. A VM is not sufficient evidence.
- Publish instructions and a versioned release only after all acceptance criteria pass.

## Release discipline

A successful GitHub commit means repository content was committed. It does not prove installation, deployment, UI behavior or physical hardware validation. Record results and limitations explicitly.
