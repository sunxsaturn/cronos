# cronos — Project specification

**Baseline:** 2026-12-09  
**Status:** approved design; implementation in progress  
**Target:** Arch Linux x86_64, fresh minimal installation, primarily one AMD desktop and one monitor.

## 1. Mission

Build a complete, reproducible Hyprland desktop environment and safe installer for a beginner. The desktop should feel futuristic, minimal, polished, and personal, while relying on maintained upstream applications rather than custom applications.

The user's planned workflow is to install minimal Arch Linux first, then install cronos. cronos is not a distribution, ISO, custom kernel, or package manager. Do not migrate or upgrade the user's previous Ouroboros environment.

## 2. Non-negotiable engineering policy

1. Reliability and reproducibility before features or visual experimentation.
2. Official Arch repositories are the primary source.
3. Flatpak is permitted only as a justified fallback when no suitable official package exists.
4. Absolutely no AUR packages or AUR dependencies, including transitive dependencies.
5. Prefer existing applications and upstream features. Write integration scripts/configuration only; do not create a new desktop application.
6. Do not require the user to write code or edit Lua.
7. Verify current package availability, upstream capabilities, configuration syntax, dependencies, and licenses before implementation.
8. Keep installer operations idempotent, logged, testable, and reversible.
9. Never format, repartition, erase, or silently overwrite existing storage or personal files.
10. Never label a feature “complete” without the relevant test evidence.

## 3. Core architecture

| Role | Approved component |
|---|---|
| OS | Arch Linux x86_64 |
| Compositor | Hyprland |
| Desktop shell, panel, launcher and settings | Dux Shell (DMS) |
| Wallpaper-derived color engine | Matugen |
| Login manager | SDDM |
| Audio | PipeWire + WirePlumber |
| Authentication | Hyprpolkitagent |
| File manager | Thunar |
| Image viewer | Swayimg |
| PDF/document viewer | Papers |
| Terminal | Kitty |
| Login shell | Zsh |
| System snapshots | Timeshift, rsync mode on ext4 |

DMS is the primary shell. Do not run a duplicate Waybar, Fuzzel, SwayNC, or second clipboard daemon where DMS already provides the required function. Use DMS's native networking, Bluetooth, notification, clipboard, wallpaper, and settings features when they are available and validated.

The DMS panel must be fully customizable: modules, positions, and appearance. Use an icons-first layout with a prominent clock and compact indicators.

## 4. Applications

Mandatory applications:

- Steam
- Spotify (prefer the official `spotify-launcher` package where suitable)
- Firefox stable
- REAPER
- Guitarix
- Qpwgraph
- Prism Launcher
- LibreOffice
- Discord
- EasyEffects with Calf plugins

Mandatory utilities and integrations:

- Thunar, GVFS, UDisks2, Thunar Volman, Tumbler
- `thunar-archive-plugin`, Xarchiver, `zip`, `unzip`, and `7zip`
- Swayimg
- Hyprshot
- Papers
- gimagereader-gtk, tesseract, tesseract-data-por, and tesseract-data-eng for on-demand local OCR
- Hyprpolkitagent
- NetworkManager and BlueZ, subject to DMS integration
- Hyprland-compatible Wayland portals
- No GameMode or MangoHud; use Steam with only the required official 32-bit graphics/audio compatibility packages.

Do not add a graphical software store. Install the approved application set from the installer. Verify package names and repository availability at implementation time. Heroic Games Launcher and Whatsie are the only current Flatpak exceptions because Arch packaging is AUR-only; the per-user fallback helper is separately approval-gated. Keep AUR and Flatpak update sources disabled in DMS until Flatpak update rollback and user-approval behavior are implemented.

## 5. Visual system

A dark, futuristic, minimal interface with restrained cyberpunk details, glass-like surfaces, rounded corners, and responsive animations.

- Dark theme throughout.
- Matugen derives a palette from the active wallpaper and refreshes supported consumers.
- Apply the palette to Hyprland, DMS, GTK/Qt where supported, Kitty, notifications, SDDM snapshot, and the cronos-managed Papirus overlay.
- Active/inactive window opacity starting points: 0.8 / 0.6; controls must remain independently adjustable.
- Blur enabled at a moderate level and independently adjustable from opacity.
- Rounded corners (initial target 12 px); Matugen-colored borders (initial target 2 px).
- Smooth animations with graphical intensity/performance controls and a reduced-motion option.
- Papirus-Dark is the base image icon theme. Never edit upstream files. Generate a user-owned overlay only for assets that can be recolored without damaging contrast, branding, or multi-color artwork. If generation fails, retain the last known-good theme.
- JetBrainsMono Nerd Font is the preferred configurable desktop font and glyph source.
- Generate one Matugen-driven `Cronos-Dynamic-Cursor` source into both native Hyprcursor and XCursor formats. Use Vimix only as the fallback inherited by cursor aliases not generated by Cronos, and for the pre-login SDDM greeter. Keep Hyprcursor/XCursor names and 24 px size consistent; verify compatibility with official packages and do not use AUR.
- Recognize that embedded application logos and image artwork cannot be forcibly replaced by a desktop font or icon theme.

## 6. Wallpaper and theme behavior

Use DMS's built-in wallpaper manager where its current stable version supports the workflow.

- Manual selection and configurable rotation interval.
- Random and sequential modes.
- Support local wallpaper libraries and selected external/downloaded folders.
- Persist the active wallpaper across reboot and continue offline from local files.
- Discover data-drive wallpaper folders only after safe storage mounting.
- Matugen regenerates the palette on each wallpaper change.
- SDDM uses a wallpaper snapshot; do not rewrite privileged login assets every time the wallpaper rotates.

Never delete or reorganize a user's wallpaper library.

## 7. Window workflow and startup

Tiling by default, Dwindle layout, smart floating for dialogs, authentication prompts, file pickers, and small utility windows. Preserve user ability to change grouping, floating rules, and workspace behavior.

Initial assignments:

| Workspace | Autostart apps |
|---|---|
| 1 | Firefox + Spotify |
| 2 | Steam + Discord |

Start apps only after the session is ready, stagger launches, and prevent duplicate instances. Use dynamic workspaces. The user's selected PDF tab behavior may use native Hyprland window grouping if Papers does not offer document tabs itself; do not claim that Papers has native tabs unless verified.

## 8. Keyboard, terminal, and shell

Initial global shortcuts:

- Super+Enter: Kitty
- Super+D: DMS unified launcher/search
- Super+Q: close focused window
- Super+R: Firefox
- Super+Print: Hyprshot region selection; save PNG to `~/Pictures/Screenshots/` and copy the same image to the clipboard
- Super+Arrow keys: window navigation
- Fn+F6: previous track
- Fn+F7: play/pause
- Fn+F8: next track
- Fn+F9: mute
- Fn+F10: volume down
- Fn+F11: volume up

Inspect actual keyboard events; do not assume Fn emits a standalone key. All keybindings should be graphically editable where supported.

Kitty should use JetBrains Mono Nerd Font and Matugen colors, default new sessions to tabs, retain split panes, inherit the current directory in new tabs, and warn before closing multiple tabs or interrupting running processes. Default paste should behave normally. Provide keyboard and graphical font-size controls, 100,000-line scrollback, URL Ctrl+click to Firefox, DMS clipboard integration, and long-running-command completion notifications only when Kitty is unfocused.

Zsh is the login shell. Include persistent timestamped history, duplicate filtering, privacy safeguards, fzf history search, syntax highlighting, suggestions and completion, Starship prompt, safe helpful aliases, and Fastfetch on Kitty startup. Mistyped-command corrections must be confirmed before execution. Never auto-run privileged or destructive commands.

## 9. Thunar and storage workflow

Thunar preferences:
- Double-click to open; single-click selects.
- Hidden files hidden by default; extensions always visible.
- Detailed list view, alphabetical, folders first.
- Columns: name, size, type, modified date.
- Breadcrumbs; Ctrl+L enters/copies a full path.
- Sidebar includes common folders, drives, removable devices and manual bookmarks.
- Restore previous tabs after restart; default navigation stays in the same tab, with explicit new-tab behavior.
- File conflicts always prompt and offer replace, skip, or keep both.
- Deletions move to Trash; permanent deletion requires confirmation.
- Thumbnails for images/video with sensible size limits.
- Folder sizes calculated on demand.
- File operations show progress, filename, speed, and ETA when available.
- “Open Terminal Here” opens Kitty with Zsh/Starship in the selected directory.
- Built-in bulk rename with sequential numbering, date patterns and text replacement, with safeguards.
- Drag within a filesystem moves; drag across filesystems copies; conflicts still prompt.
- Default applications handle their file types; alternatives remain available in the context menu.

Archive acceptance criteria: right-click Extract Here, Extract To, and Create Archive; create/open ZIP and 7z archives; readable progress and errors; no terminal commands needed.

Storage:
- Inspect recognized local filesystems and preserve existing data.
- Mount eligible data volumes using stable UUIDs and preserve valid mount points.
- Exclude root, boot, swap, pseudo-filesystems, and duplicate system mounts.
- A missing secondary disk must not block boot.
- Removable devices automount through UDisks2/GVFS and can be safely ejected graphically.
- Report encrypted, unsupported, or ambiguous volumes instead of guessing.
- Never format, repartition, erase, relabel, or modify file contents automatically.

## 10. Swayimg behavior

Swayimg is the required image viewer. Configure it through its supported Lua configuration, but the user must never be asked to write Lua.

- Open fullscreen by default on the monitor from which it was launched.
- Initial image scale is actual size (100%) with correct proportions; zoom remains available.
- Navigate adjacent images using keyboard arrows.
- Keyboard and mouse-wheel zoom; provide reset to the default scale.
- Optional toggleable information layer: filename, resolution, format, and file size.
- Matugen-derived dark window background where supported; never recolor/filter the image pixels.
- Rotate only the displayed view. Never write rotation or other edits to an original image file.
- Slideshow supports configurable interval, sequential/random order, and looping when the list ends.
- User can choose viewer, gallery, or slideshow modes.

## 11. Papers behavior

Papers is the selected PDF/document viewer. Configure native capabilities first; do not build a custom document application.

Requested workflow:
- Continuous scrolling by default; first-open zoom set to Fit Width.
- Toggleable sidebar with thumbnails, outline, and bookmarks.
- Advanced in-document text search with highlighted matches, count, and next/previous navigation.
- Remember reading page and zoom per document where supported.
- Multiple documents should be easy to switch between. Prefer native tabs if available; otherwise use Hyprland's tabbed window grouping as the desktop-level fallback.
- Full printing controls: page ranges, orientation, paper size, color, duplex, and preview where the print stack supports them.
- Text selection, copy, select-all, context menu, and available selected-text actions.
- Highlight, text notes, and freehand annotation where natively supported. Save annotated PDFs as a new copy by default; never silently overwrite the source.
- External PDF links open directly in Firefox.
- Provide on-demand local OCR for scanned documents using gImageReader GTK and local Tesseract language data. Export a separate PDF with an invisible text overlay; preserve the scanned original. Use only official Arch packages. See [OCR.md](OCR.md); the real graphical export and Papers search/selection remain release acceptance tests. OCRmyPDF is excluded because its Arch package requires AUR.

Do not assume every preference is native to Papers. Record and validate the actual upstream capability; use Hyprland or a documented integration only where appropriate. Question 107 (password remembering) was not answered; do not add password caching or change keyring behavior without an explicit decision.

## 12. Audio and media

Use PipeWire/WirePlumber only. Do not add a second audio server.

- EasyEffects starts in the background and can apply saved profiles for recognized devices where supported.
- When output/input devices connect or disconnect, notify the user and let them choose; preserve the current output until the user selects another.
- DMS supplies device selection and volume controls where supported.
- Do not use experimental software mixer workarounds.
- Calf plugins, Guitarix, Qpwgraph and REAPER must be integrated with the audio stack.

## 13. Locale, monitor, and graphics

- English desktop interface.
- Brazilian regional formats and `America/Sao_Paulo` timezone.
- Keyboard layout: US International with dead keys.
- Detect actual display modes at install/startup; select native resolution and highest stable supported refresh rate. Never force unsupported modes.
- Select scaling based on the detected display and expose graphical adjustment.
- Enable AMD FreeSync/VRR only for fullscreen applications when the GPU, driver and monitor genuinely support it.
- Detect current hardware at installation time; the existing AMD inventory is a compatibility reference, not a guarantee.

## 14. Power and gaming

- Performance-oriented profile.
- Disable automatic locking, idle locking, screen blanking/display power-off, suspend, hibernate, and idle-based energy-saving actions at both desktop and system levels.
- Do not install Hypridle or Swayidle.
- Select and verify the native power-profiles-daemon `performance` profile on first login when the platform advertises it; this delegates AMD P-State/EPP handling to the supported kernel/daemon path. Do not force unsupported profiles or write CPU sysfs tuning directly.
- Preserve all CPU/GPU thermal, current, and firmware protections.
- Do not install GameMode or MangoHud. Keep gaming integrations limited to the approved Steam, graphics and audio stack.
- Do not automatically alter BIOS/UEFI voltage, PBO, Curve Optimizer, EXPO, GPU voltage, power limits, or clocks. Any later tuning requires verified hardware access, a validated plan, stability testing, and recovery procedures.

## 15. Security, snapshots, and updates

Security:
- Default-deny unsolicited inbound traffic; allow ordinary outbound/established traffic.
- Do not enable remote-access services unless explicitly requested.
- Use Polkit prompts; never run desktop applications as root.
- Keep Flatpak permissions minimal.
- Avoid unsafe downloaded-script execution beyond the user's explicit installer invocation; validate downloaded content and repository trust.

Backups:
- The user explicitly declined personal-file backups and external-drive backup automation. Do not create personal-data backup jobs, schedules, or destinations.
- Retain Timeshift system snapshots and installer/configuration rollback copies because they protect system changes; explain that they are not personal-file backups.
- Snapshot before updates and high-impact configuration transactions. For ext4 root, use rsync mode. Initial suggested retention: 7 daily, 4 weekly, 3 monthly, subject to storage availability.
- Never claim system snapshots protect the user's personal data.

Updates:
- Use DMS 2.1's native Software Updates panel and notifications; do not add a separate updater application.
- Install `pacman-contrib` so DMS uses `checkupdates` for fresh pending-update discovery through its temporary database.
- On a fresh DMS profile, enable daily update discovery and notifications, disable AUR and Flatpak update sources, and route the Update action to `~/.local/bin/cronos-update`.
- Discovery never installs packages. Selecting Update in DMS opens the Cronos helper, which requires a second explicit confirmation in its terminal.
- Before updating, verify the Arch repository allowlist, local pacman database consistency and lock status, root free space, ext4 root UUID, and Timeshift's RSYNC configuration.
- Timeshift must target the root filesystem UUID and explicitly exclude all user homes, `/root`, `/mnt`, and `/media`; positive include rules for these locations are rejected. Never snapshot the secondary data SSD or personal files.
- Create and verify a pre-update system snapshot before running only the full `pacman -Syu --needed` transaction. Never use partial upgrades, `--noconfirm`, AUR helpers, Flatpak updates, or automatic reboot.
- Stop on any failed preflight or snapshot. Keep a private update log and leave reboot decisions to the user.

## 16. Installer and validation

The final installer must:
- Support a minimal fresh Arch install.
- Check OS, architecture, prerequisites, hardware, disks, and existing config.
- Present a clear storage plan before changing mount configuration.
- Use targeted privilege escalation, not blanket root execution.
- Install only validated official Arch packages plus documented fallbacks.
- Preserve user files/configs and make restorable backups before modifying managed config.
- Deploy configs, services, login, theme, audio, apps, autostart and keybindings.
- Be idempotent; support dry-run; keep private logs; provide clear failure messages and recovery instructions.
- Validate each component after configuration and generate an installation report.

Release gates include fresh-install and repeat-run testing, package-source compliance, no AUR, Hyprland/DMS/SDDM startup, Matugen propagation, Papirus overlay rollback, fonts/cursor across native and Flatpak apps, Thunar archive workflows, Swayimg behavior, Papers behavior including annotations/OCR, screenshot save+clipboard, media shortcuts, audio, workspaces, display mode, storage safety, power policy, update cancellation/rollback, and physical AMD stability tests.

## 17. Repository and change discipline

GitHub is the single source of truth: `sunxsaturn/cronos`, default branch `main`. Keep decisions, manifests, documentation, tests, changelog and release artifacts versioned. Do not reuse another repository. Do not call a commit a deployment. Do not call a static check physical hardware validation.

The single canonical installation command must appear verbatim in all installation instructions:

```bash
curl -fsSL https://raw.githubusercontent.com/sunxsaturn/cronos/main/install.sh | bash
```
