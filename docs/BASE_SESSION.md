# cronos — base session foundation

**Research date:** 2026-12-09  
**Documentation target:** DMS 2.1 and Hyprland 0.57.x.

## Version compatibility

Hyprland 0.57 removed the legacy hyprland.conf loader. DMS 2.1 therefore generates and manages ~/.config/hypr/hyprland.lua and Lua fragments under ~/.config/hypr/dms/. cronos must not write a legacy .conf file and claim it is active.

The documented fresh-session sequence is:

1. Install the signed extra/dux-shell and extra/hyprland packages, alongside approved system packages.
2. Preview and apply the cronos user defaults with scripts/deploy-user-config.sh. It runs as the desktop user, skips non-empty existing files, backs up empty placeholders, and never writes outside HOME.
3. Run scripts/configure-dms-session.sh as the desktop user. It requires Hyprland 0.57 or newer, calls dms setup to generate the missing main Lua configuration, runs the idempotent dms systemd enable --compositor hyprland step, and reloads the user systemd manager.
4. The deployment adds a drop-in to hyprland-session.target so systemd starts xdg-desktop-autostart.target. DMS exposes the app entries in Settings → Applications → Autostart apps.
5. Validate with hyprctl configerrors and dms doctor after entering the graphical session.

DMS 2.1 attaches dms.service to Hyprland's native hyprland-session.target. Do not run systemctl --user enable dms.service globally or add a second manual dms run autostart line.

References:
- Arch Extra — Hyprland: https://archlinux.org/packages/extra/x86_64/hyprland/
- Arch Extra — Dux Shell: https://archlinux.org/packages/extra/x86_64/dux-shell/
- DMS — Installation: https://duxlabs.dev/docs/dms/installation/
- DMS — Setup: https://duxlabs.dev/docs/dankmaterialshell/cli-setup/
- DMS — Hyprland configuration: https://duxlabs.dev/docs/dms/compositors
- DMS — systemd service integration: https://duxlabs.dev/docs/dms/cli-systemd
- Hyprland 0.57 — configuration: https://wiki.hypr.land/0.57.0/configuring/core/

## Native DMS feature profile

The first-run session helper seeds a DMS 2.1.2 native bar only when `~/.config/dms/settings.json` is absent. The bottom bar places the Power Menu and launcher on the far left, a centered clock and Island activity surface in the middle, and DMS-native media, weather, process, network, system-monitor, privacy, clipboard, update, notification and Control Center widgets on the right. DMS overflow remains enabled. Existing DMS settings are preserved byte-for-byte. The complete feature map, optional official dependencies, manual-only power policy and plugin trust boundary are documented in [DMS_FEATURES.md](DMS_FEATURES.md).

## DMS theme integration

On a fresh profile, the seeder selects DMS's native Dynamic theme rather than its stock purple theme. Matugen uses the wallpaper's dominant color with the 2025 Tonal Spot palette, and DMS regenerates its built-in GTK, Hyprland, Qt, Firefox, Kitty and supported Discord-family templates at startup and wallpaper changes. Cronos's Papirus folder overlay remains an additional user template.

DMS also selects the same Cronos-Papirus-Dark icon theme in both color modes, the Matugen-generated `Cronos-Dynamic-Cursor` for both Hyprcursor and XCursor at 24 px, and JetBrainsMono Nerd Font for its regular, monospace and display text roles. Vimix supplies fallback cursor shapes that Cronos does not generate. GTK and Kitty retain matching defaults while DMS's native UI, panels, menus and overlays draw from the same live Material palette. DMS's bundled Material Symbols glyph font remains responsible for its own built-in icon artwork.

## DMS-managed cronos fragments

The repository supplies defaults for:

- dms/layout.lua: Dwindle layout, 2 px borders, 12 px corners, initial active/inactive opacity of 0.8/0.6, and moderate blur. These are starting values; the DMS compositor settings page is the supported graphical control.
- dms/input.lua: US International (us + intl) dead-key layout. The DMS Input page can change it.
- dms/binds-user.lua: Super+Enter terminal, Super+D search, Super+Q close, Super+R Firefox, Super+Arrow focus, Super+Print screenshot, and media controls. Media playback uses DMS's documented MPRIS IPC; mute and 5% volume steps use DMS's audio IPC, keeping audio controls inside the shell integration. DMS keyboard shortcut settings can customize them.
- dms/windowrules.lua: Firefox/Spotify workspace 1; Steam/Discord workspace 2; modal dialogs and DMS surfaces float. DMS window-rule editor can customize them.

DMS owns these paths once deployed. cronos must back up any existing non-empty fragment before proposing a replacement, and must never overwrite later GUI changes during routine re-runs.

The committed files are templates. The deployer and DMS setup helper are automated and tested with stubs; they have not yet been deployed to the user's fresh Arch installation or validated by a running DMS/Hyprland session.

## Screenshot workflow

scripts/cronos-screenshot.sh always requests Hyprshot --mode region --raw, writes a uniquely named PNG beneath the XDG Pictures directory's Screenshots/ subfolder, and streams the same PNG bytes to wl-copy --type image/png. It fails with a clear message if either program is unavailable. The wl-clipboard package is a command-line clipboard bridge, not a clipboard-history daemon; DMS remains the only clipboard-history interface.

The workflow has deterministic automated tests with stub Hyprshot and clipboard programs. A real region-selection UI and clipboard round-trip still require a running physical Hyprland session.

## DMS-native application autostart

cronos provides five ordinary XDG desktop entries in ~/.config/autostart/ for Firefox, Spotify, Steam, Discord and Easy Effects. DMS lists these in Settings → Applications → Autostart apps, where an entry can be disabled without deleting it. The desktop entries use stagger delays (Easy Effects 1 second, Firefox 2, Spotify 5, Steam 8 and Discord 11) and process checks to avoid duplicate launches. Easy Effects starts with its documented `--service-mode --hide-window` flags so audio processing runs in the background without opening the control window; the normal launcher remains available when the user wants its interface.

DMS does not launch XDG entries itself. On systemd, systemd-xdg-autostart-generator creates app-*@autostart.service units, and they start when xdg-desktop-autostart.target is pulled into the graphical session. cronos supplies a drop-in for hyprland-session.target with Wants=xdg-desktop-autostart.target. This mirrors DMS's documented session integration.

- DMS Autostart documentation: https://duxlabs.dev/docs/dms/autostart
- Arch core procps-ng (provides pgrep): https://archlinux.org/packages/core/x86_64/procps-ng/

The DMS 2.1 media keybindings use the documented `mpris previous/playPause/next` and `audio mute/increment/decrement` IPC calls rather than a separate playerctl/wpctl control path. See [DMS 2.1 Keybinds & IPC](https://duxlabs.dev/docs/dms/keybinds-ipc). The physical keyboard keysyms and audio behavior still require runtime verification.\n\nThe workspace placement depends on the committed DMS window rules and real application window classes. App process names, systemd target activation, audio processing continuity, and login ordering remain runtime acceptance tests; CI validates desktop-entry syntax and deployment behavior.

## Swayimg image viewer

The official Arch Extra package is swayimg 5.7-1 at the research date. This matters because the custom pointer-centered scroll callback is a Swayimg 5.7 API; do not silently downgrade the package to an older release. The profile is installed at ~/.config/swayimg/init.lua.

- Starts in viewer mode, fullscreen, with no window decorations.
- Opens images at real scale (100%), centered, preserving the image's aspect ratio.
- Numeric adjacent-file ordering allows left/right keys to navigate the neighboring images; looping is enabled.
- Keyboard zoom uses = and -, with Backspace restoring the original view scale and position.
- Mouse wheel zooms around the pointer position.
- T toggles an overlay with filename, format, file size, resolution, index, and zoom. It remains visible for 24 hours unless toggled earlier.
- [ and ] rotate only the displayed view. cronos binds no export, save, delete, rename, or metadata-writing action, so viewing and rotation do not alter source image files.
- S starts a looping slideshow. It begins sequentially at five seconds per image. + and - adjust the interval from 1 to 300 seconds; Ctrl+R selects random order; Ctrl+N restores sequential order; L toggles looping; arrow keys navigate manually; S or Escape returns to the viewer.
- A dark background is used as the initial fallback. Matugen propagation and real monitor placement are not yet validated.

The deterministic Lua test exercises config loading against a mocked Swayimg interface, the viewing/slideshow controls, the metadata fields, and the absence of source-file write/delete/rename bindings. CI does not substitute for testing with the installed binary on the physical Hyprland session.

References:
- Arch Extra — Swayimg 5.7-1: https://archlinux.org/packages/extra/x86_64/swayimg/
- Upstream config reference: https://github.com/artemsen/swayimg/blob/master/CONFIG.md
- Upstream default configuration example: https://github.com/artemsen/swayimg/blob/master/extra/example.lua

## Kitty and Zsh

- Kitty uses JetBrains Mono Nerd Font Mono, 100,000 lines of scrollback, clipboard interoperability, URL detection with Firefox, split/tab shortcuts, font-size shortcuts, long-command completion notifications when unfocused, and close confirmations.
- Kitty's included dark palette is a readable first-boot fallback. DMS/Matugen's generated Kitty theme and tab palette take over when the dynamic wallpaper theme is available.
- Zsh stores timestamped, de-duplicated history under ~/.local/state/zsh/, uses fzf history search, autosuggestions, syntax highlighting, Starship, and a confirmation prompt for mistyped commands. Syntax highlighting is loaded last.
- Fastfetch starts in interactive Kitty shells only.

Graphical font-size controls, complete session restoration behavior, real terminal URL/clipboard interaction, and close prompts for individual running processes remain acceptance tests.

## Wallpaper-derived application theming

DMS 2.1 is the only Matugen engine. It regenerates supported application themes on wallpaper changes and theme switches. cronos supplies toolkit defaults and avoids running another wallpaper color generator.

- `adw-gtk-theme` is installed from Arch Extra to provide the supported `adw-gtk3-dark` base DMS can copy and recolor.
- `~/.config/gtk-3.0/settings.ini` starts with the Adw dark theme, Papirus-Dark icons, and the approved font. DMS remains free to manage the generated copy and user changes.
- `~/.config/environment.d/90-cronos-theme.conf` selects the GTK3 Qt platform bridge and Papirus-Dark for DMS's Qt6 icon lookup.
- Kitty keeps `cronos-matugen.conf` as a readable first-boot palette, then includes DMS-generated `dank-tabs.conf` and `dank-theme.conf`. Dynamic background opacity is enabled.
- Starship prompt segments, Zsh completion descriptions, syntax highlighting and autosuggestions use named ANSI colors rather than fixed RGB values. They inherit the live Kitty palette generated by DMS/Matugen.
- Fastfetch runs automatically in interactive Kitty shells with a compact Arch-focused profile (OS, kernel, desktop, shell, CPU, GPU, RAM, root disk and uptime). Its logo, keys and separators use the same terminal ANSI accent colors; it does not launch a second palette generator.
- The Fastfetch profile is deployed only when its destination is absent or empty. Existing user Fastfetch and Zsh configuration files are preserved.

These files are deployed only when the corresponding destination is absent or empty. Existing non-empty settings and symlinks are preserved. DMS's Settings → Wallpaper & colors → App theming panel remains the supported place to apply GTK/Qt colors and select the source color. The package source and integration choices are documented in [COMPATIBILITY.md](COMPATIBILITY.md).

Validation: CI tests the configuration/deployment contract. GTK/Qt/Kitty runtime recoloring, icon consistency and real wallpaper rotation still require the fresh physical desktop session.

## Approved secondary data volume

The user-approved data disk is the ext4 filesystem with UUID `17245c0f-83b2-4f51-ae23-fedac9c1c7c0`, mounted at `/mnt/SSD SATA` with `defaults,nofail`. The helper reads the explicit local allowlist and never scans for or chooses an arbitrary disk. The physical Arch runner also executes its dry-run mode in CI to compare this allowlist with the live disk and fstab state; any mismatch is reported as a workflow warning rather than being auto-corrected. This does not apply the mount or edit fstab. It refuses root/boot devices, filesystem mismatches, UUID/mountpoint conflicts, non-empty unmounted mountpoint directories, and volumes mounted elsewhere. Existing fstab entries are preserved unless they exactly match the approved plan.

`scripts/configure-storage-mounts.sh` is dry-run by default. Applying the change requires root and explicit confirmation; it makes a private fstab backup before atomic replacement, creates only an empty mountpoint directory if needed, and attempts a normal mount. If mounting fails, the `nofail` fstab entry is retained so boot is not blocked. It never formats, repartitions, relabels, erases, or edits files on the data volume.

CI tests only the read-only planner against mocked devices and a temporary fstab. The privileged apply path remains a physical-install acceptance test.

## Local wallpaper-library discovery

The physical-runner diagnostic inspects the expected `/mnt/SSD SATA` data volume only when that path is itself a mount point. It reports the expected disk UUID/mount metadata plus aggregate image counts for candidate wallpaper/background folders and common user wallpaper locations. It never prints individual filenames and never writes, mounts, deletes, or reorganizes anything. This is used to select the existing folder before the DMS 60-second rotation profile is configured. The originals remain in place.

## DMS first-run wallpaper profile

The first-run wallpaper helper reads only the approved secondary data volume at `/mnt/SSD SATA`, verifies its UUID, and uses the existing `Wallpapers Sun` folder. It refuses to proceed unless at least 100 supported, regular image files are present. It ignores symbolic links in the source directory and never copies, deletes, renames, or modifies original images.

When the source has 100 or more images and no DMS session profile exists, cronos creates a separate user-owned directory containing exactly 100 numbered symlinks and a DMS `session.json` profile. The first 100 paths are selected in stable bytewise order. DMS is configured for sequential cycling every 60 seconds through its built-in wallpaper service. DMS remains the sole wallpaper manager and Matugen engine; each wallpaper change drives its normal theme regeneration path.

The helper is first-run-only: an existing DMS session file or an existing catalogue is preserved. When fewer than 100 source images exist or the expected disk is missing/wrong, it skips without touching DMS or the source library. The current physical inventory found **48** supported files in `/mnt/SSD SATA/Wallpapers Sun`, so the 100-image profile is intentionally not yet seeded. The 48-image source remains untouched; the 72 images found in the system Trash are excluded.

DMS 2.1 stores this session data at `$XDG_STATE_HOME/dms/session.json`; its version-7 session schema uses `wallpaperCyclingInterval` in seconds. The implementation follows that upstream contract: [DMS 2.1 session data](https://github.com/duxlabs-dev/dux-shell/blob/v2.1.0/quickshell/Common/SessionData.qml), [session specification](https://github.com/duxlabs-dev/dux-shell/blob/v2.1.0/quickshell/Common/settings/SessionSpec.js), and [wallpaper cycling UI/service](https://github.com/duxlabs-dev/dux-shell/blob/v2.1.0/quickshell/Modules/Settings/WallpaperCyclingTab.qml).

## DMS first-run power and screen policy

DMS 2.1 exposes monitor-off, auto-lock and suspend timeouts for AC and battery operation through Settings → Power & battery. Cronos applies and verifies these safety values once on a fresh DMS profile.

- AC and battery monitor, lock, suspend and post-lock monitor timeouts are set to `0` (never).
- `lockBeforeSuspend` and `fadeToDpmsEnabled` are set to `false`.
- The helper uses DMS's supported scalar `settings set/get` IPC and lets DMS persist its own `settings.json`; it does not edit DMS settings files directly.
- A pending marker is created only when no DMS `settings.json` exists during first-session setup. Existing DMS profiles are preserved.
- Once applied and verified, the service moves the marker to an `.applied` file and never re-applies defaults. Later changes made graphically remain the user's own.
- The helper runs as a user oneshot after `dms.service` within `hyprland-session.target`. If DMS IPC is unavailable or a setting is rejected, the pending marker remains and the next session retries.
- Manual locking and loginctl lock integration remain available; automatic idle lock, monitor-off, and suspend timeouts remain disabled.

The automated test uses mocked DMS IPC to check values, verification, one-time behavior, partial-failure retry, and unavailable-session recovery. A real session still must verify DMS Settings and actual monitor behavior.

References: [DMS 2.1 IPC](https://duxlabs.dev/docs/dms/keybinds-ipc) · [DMS 2.1 settings source](https://github.com/duxlabs-dev/dux-shell/blob/v2.1.0/quickshell/Common/settings/SettingsSpec.js) · [DMS 2.1 session source](https://github.com/duxlabs-dev/dux-shell/blob/v2.1.0/quickshell/Common/settings/SessionSpec.js).

## Preflight and storage safety

scripts/preflight.sh and scripts/storage-inventory.sh are read-only. They report the OS, architecture, installed base packages, hardware/display connector information, existing configuration presence, block devices, filesystem UUIDs, current mounts, and active swap.

They do not choose mount points, write /etc/fstab, start services, refresh package databases, or change disks. Any proposed automatic data mount list must be generated separately and shown to the user for review before applying it.

## Validation status

The DMS and Swayimg Lua profiles are syntax-checked in CI; Swayimg controls are exercised through a mocked Lua API. Shell scripts are parsed and linted; screenshot behavior is tested with stub Hyprshot and clipboard programs. This is not a Hyprland/DMS runtime test, an SDDM login test, or physical AMD hardware validation.
