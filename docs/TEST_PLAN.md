# cronos — Test plan and release gates

This file separates automated checks from physical-machine validation.

The owner-machine workflow is repository-only on ordinary pushes to `main`. It runs Bash/Python syntax checks and `scripts/accept-cronos.sh --automated`, which executes the policy checker and the complete `tests/test-*.sh` suite. Live state migration and graphical-session maintenance are a separate manual-dispatch opt-in and default to disabled. Pull-request code is never run on the persistent desktop runner.

## Automated repository checks

- Verify the public installer refuses non-interactive execution, resolves an immutable commit SHA, requires the latest successful owner-machine CI run for that exact SHA, validates the archive before extraction, and invokes the staged orchestrator through the controlling TTY. Its only pre-install privileged action may be an explicitly approved official-only full-upgrade bootstrap for missing tar/Python; the documented outer wrapper handles missing curl as well. Verify automatic confirmation of the fixed installation plan, revision-bound resume, the verified pre-desktop Timeshift checkpoint before service/desktop stages, failure-stop behavior, SDDM-last ordering, and repeat-run idempotency.
- Verify that every repository test runs before service, storage, firewall, SDDM or desktop configuration; post-install acceptance verifies the actual package/service/config state; and first-login graphical acceptance is automatically attached to `hyprland-session.target`.
- Verify a failed graphical acceptance never creates the final completion marker; verify invalid/symlinked marker paths are refused.

- Bash syntax validation for every shell script.
- Current official Arch repository database downloads into an isolated temporary pacman database, followed by direct package and dependency-closure resolution; no root privileges, host database refresh or package installation.
- ShellCheck with no ignored warnings unless a justified, documented exception exists. The automated helper runs it when `shellcheck` is installed; current CI does not install optional lint tools, so a reported skip must remain visible and must not be represented as a ShellCheck pass. Lua 5.4 runtime syntax/config checks have the same availability limitation.
- Manifest field validation, package uniqueness and official-repository allowlist.
- Forbidden AUR helpers, AUR/development package references, MangoHud, Hypridle, Swayidle and duplicate desktop-stack packages are rejected.
- Public bootstrap regression tests cover exact-commit CI refusal/success, immutable source download, archive validation, same-SHA recovery after main advances, and install.sh's missing tar/Python bootstrap. The exact README curl transport wrapper is also executed in a PTY fixture with curl/tar/Python initially absent, verifying official-only sources, automatic confirmations and continuation into the installer. These mocked tests do not substitute for a fresh-Arch installation test.
- Check the required public installation command remains unchanged.
- Validate generated Hyprland/DMS/Matugen/SDDM configuration with the exact stable package versions in the target Arch environment.
- Mock Timeshift setup and verify read-only preview, root UUID targeting, ext4-only policy, disabled schedules, personal/external-data exclusions, non-overwrite behavior, symlink rejection and root-only apply gate. Verify the pre-desktop snapshot helper rejects unsafe scope, creates/verifies a new RSYNC restore point, and stops when snapshot creation fails.
- Test Papirus overlay fallback, allowed hue bands, yellow/orange/brown rejection, user-added file preservation, unmarked theme refusal, symlink safety, Matugen config backup/collision handling, and idempotent DMS setup.
- Test the nftables firewall preview and apply guards; confirm existing firewall managers/rulesets are preserved, syntax/systemd failures stop before installation, new Cronos files are rolled back on activation failure, and no inbound ports are opened.
- Test the guarded Arch package bootstrap: AMD/ext4 support checks, official repository allowlist, manifest required/conditional selection, full-upgrade-only flags, automatic package-manager confirmation, official multilib activation and backup, private completion marker, repeat-run behavior and failure without a false success marker. Simulate a genuinely minimal host without Python and verify `core/python` is installed first through a full Syu transaction; separately test the public bootstrap when tar/Python are absent.
- Test storage inheritance of read-only flags from parent disks and prove child partitions remain excluded from writeable boot-mount plans.
- Test base-service dry-run, alternate network manager conflict refusal, masked-unit refusal, idempotent apply, approved NetworkManager/Bluetooth activation, and rollback to exact pre-transaction service states after partial failure.
- Verify Matugen regenerates `Cronos-Dynamic-Cursor` in both Hyprcursor and XCursor formats; confirm `HYPRCURSOR_THEME`, `XCURSOR_THEME`, GTK and DMS use the same theme at 24 px, with Vimix inherited only for unsupported cursor shapes. Test symlink/hard-link/unmanaged-theme refusals and palette-refresh rollback.
- Verify DMS session setup safely seeds a private first-run bottom-bar profile with the native Power Menu, centered clock, Island and built-in widgets; preserves any pre-existing DMS settings byte-for-byte; rejects symlinked settings; and installs native DMS IPC shortcuts.
- Verify the DMS Power Menu, Control Center, Dash, clipboard, notifications, process monitor, media/lyrics/visualizer, wallpaper/video backend, system widgets and plugin manager in a real graphical first-login session. Confirm hardware-conditional widgets are shown only where supported and power actions remain manual.
- Validate SDDM theme dry-run and preservation of existing theme/configuration choices; test the root-only install gate, masked password/session selector QML, fallback background, Matugen palette validation at `/var/tmp/cronos-sddm-palette.json` (including missing/malformed fallback and read-only greeter access), and wallpaper snapshot ownership/path/UUID/image safeguards.

## Fresh-install validation

Run on a fresh minimal Arch installation. Record machine inventory, package versions, command output, screenshots of key graphical workflows, and test results.

1. Minimal Arch detection and supported architecture checks.
2. Package source resolution: official repositories only, no AUR.
3. Run the public one-command installer; test explicit cancellation, repeat run, failure behavior, recovery and resume on the fresh minimal installation.
4. Storage inventory; confirm no formatting, partitioning, erase or personal-file changes.
5. Hyprland startup, DMS shell, SDDM login, Polkit, portal behavior.
   Preview the Cronos theme with `sddm-greeter-qt6 --test-mode`; validate the DMS wallpaper snapshot launcher and verify the original image remains byte-identical.
6. NetworkManager, BlueZ, PipeWire and WirePlumber; verify DHCP/DNS, Wi-Fi/Ethernet, IPv6, Bluetooth discovery/pairing and VPN connectivity.
7. Native application launch and workspace assignments.
    Confirm Zsh is the login shell for the desktop user via `getent passwd`; verify the active session is not forcibly restarted and that a new login starts Zsh with Starship, history and completion enabled.
8. Thunar archive extraction/creation for ZIP and 7z, conflicts, Trash and safe eject.
9. Swayimg fullscreen, original 100% scaling, neighbor navigation, keyboard/mouse zoom, view-only rotation, slideshow interval/order/loop and information overlay.
10. Papers search, navigation, annotations saved as a new copy, printing, selected text, PDF links and saved reading position.
11. OCR: open a scanned PDF in gImageReader, choose hOCR/PDF mode and the appropriate Tesseract language(s), export with PDF with invisible text overlay to a new filename, verify Find and text selection/copy in Papers, and confirm the source PDF remains byte-identical.
12. Hyprshot region selector saves PNG and copies the same image to the clipboard.
13. DMS clipboard persistence/privacy, notifications and shortcut editor.
14. Audio profiles, device connect/disconnect prompts, media keys and application audio.
15. Matugen palette propagation, Papirus user-level overlay, cursor and font consistency.
    Confirm the wallpaper-derived Papirus folder accent refreshes in Thunar/GTK/Qt without recoloring application artwork or editing the upstream icon package.
16. DMS update discovery and notifications (daily); AUR and automatic Flatpak update sources disabled; explicit approval; no-update and decline paths; unsafe Timeshift target/exclusion rejection; pacman-lock and wrong-root refusal; failed snapshot abort; successful snapshot before full `pacman -Syu --needed`; no automatic reboot.
    Before enabling updates, validate the generated Timeshift configuration against the actual root UUID, confirm `/home`, `/root`, `/mnt`, and `/media` exclusions, and exercise a real snapshot/restore on the fresh installation.
    Open the DMS launcher, confirm the helper requests authentication and exact approval, and verify cancellation and an existing unsafe config leave files unchanged.
17. No idle lock/screen blanking/monitor power-off/suspend/hibernate.
18. Timeshift restore and configuration rollback tested without touching personal file backups.
19. Confirm GameMode and MangoHud are absent from manifests, installed package selection, autostart and game launch integrations.
20. Heroic and Whatsie: install only from the approved per-user Flathub manifest; validate DMS launcher discovery, Heroic's built-in Wine/Proton manager, narrow Steam-library access when needed, and Whatsie's Wayland portal permissions/notifications. Do not enable AUR/Flatpak automatic updates or grant broad filesystem/camera/microphone permissions by default.
21. Flatpak fallback permissions: verify only the two approved IDs are installed per-user, Flathub's GPG key is trusted, mismatched remotes are refused, and repeat runs do not reinstall apps.
22. Firewall networking acceptance: DHCPv4/v6, DNS, IPv6 neighbour/router discovery, VPNs and normal outbound traffic; verify DHCPv4/v6, DNS and IPv6 router discovery work while no unsolicited application ports are exposed.
23. Actual AMD hardware benchmark/stability/thermal validation.

## Physical hardware gate

A VM can help with syntax or broad functional tests but cannot be the only compatibility evidence. Validate on the actual supported AMD hardware after the user performs the fresh Arch installation.

## Evidence format

For each test record:
- Date and environment.
- Exact package versions / repository.
- Test steps and expected result.
- Observed result and evidence.
- Pass, fail, or blocked.
- Repair commit, if applicable.

A GitHub commit or successful installer exit code is not proof of desktop functionality or hardware stability.


## Automated update-transaction checks

The self-hosted Arch CI runner executes the update helper only against mock pacman, checkupdates, sudo, Timeshift, filesystem and disk tools. The tests cover no-update exit, explicit decline, Timeshift exclusion and destination safeguards, pacman lock refusal, failed snapshot abort, and snapshot-before-full-upgrade ordering. CI does not install or upgrade packages and does not create a real snapshot. A fresh-install graphical test and a real update remain release gates.
- Test DMS session integration and safety defaults: version checks, user-path containment, preservation of existing profile, first-run queueing, service enablement under the Hyprland session target, and no system-wide user service.

