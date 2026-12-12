# Cronos — native DMS feature integration

**Target:** Dux Shell (DMS) 2.1.2 from Arch Linux Extra, with Hyprland 0.57 or newer.

Cronos uses DMS as its desktop shell and system-control surface. It does not replace DMS features with duplicate Waybar, SwayNC, Fuzzel, a separate clipboard-history daemon, or wlogout.

## First-run DMS profile

On a genuinely fresh DMS profile, Cronos creates `~/.config/dms/settings.json` before running `dms setup`. The generated profile uses DMS's own built-in widgets:

- Bottom full-width DMS bar.
- Far-left native Power Menu button, followed by the application launcher and workspace switcher.
- Center clock and DMS Island activity surface.
- Media, weather, running applications, keyboard/Caps Lock, network speed, CPU, memory, CPU/GPU temperatures, disk, VPN, idle-inhibitor, system tray, privacy, clipboard, notepad, color picker, update, notifications, battery, and Control Center widgets.
- DMS automatic overflow remains available to keep the bar usable on smaller screens.

The profile is created only when `settings.json` does not exist. A pre-existing file is preserved byte-for-byte; Cronos never merges defaults over a user's configured DMS profile. The seed uses atomic creation and mode 0600, and rejects symlinks or paths outside HOME.

## Wallpaper-derived theme and system integration

The fresh DMS profile starts in DMS's **Dynamic** theme category. DMS is the single wallpaper-color engine and uses Matugen's 2025 palette spec, Tonal Spot scheme, dominant source color, no fixed seed override, and startup regeneration. Both DMS's built-in Matugen templates and Cronos's user template hook are enabled.

DMS-supported theme generation is enabled for GTK, Hyprland, Qt5/Qt6 and Qt engine themes, Firefox, Kitty, Vesktop/Vencord and Equibop. DMS therefore applies its live palette to its own bar, Power Menu, Control Center, notifications, dashboards, popups and widgets, and regenerates compatible application templates after wallpaper changes. Applications without a supported DMS template keep their own theme; Cronos does not claim universal recoloring.

DMS's native icon-theme integration selects Cronos-Papirus-Dark in both color modes. The user-owned overlay inherits the official Papirus-Dark icon set and changes only the two generic folder icons; branded and multicolour application artwork is preserved. Cronos generates `Cronos-Dynamic-Cursor` from the Matugen palette for both native Hyprcursor and legacy XCursor clients at 24 px, using Vimix as the fallback for cursor shapes it does not provide. DMS's regular, monospace and display text roles use the same installed JetBrainsMono Nerd Font as GTK and Kitty; DMS continues to use its bundled Material Symbols font for its own interface glyphs.

The desktop remains dark: GTK starts with Adw GTK3 Dark, DMS follows the desktop color-scheme portal, and DMS's terminal integration is instructed to remain dark. DMS manages the live accent; the fixed blue fallback files are only for first boot or when Matugen is unavailable. Its Matugen hook also atomically refreshes `/var/tmp/cronos-sddm-palette.json` with only the validated accent/surface/text/outline colors (mode `0644`). The root-owned sticky `/var/tmp` allows the desktop user to replace only this file and lets the separate SDDM greeter read it; it survives reboot. The greeter validates the colors and uses its built-in accessible fallback when the file is missing or malformed. The login-screen wallpaper remains a separate manual snapshot, and the pre-login cursor retains Vimix because the greeter runs outside the desktop user's session.

## Native DMS capabilities

| DMS capability | Cronos integration |
|---|---|
| Bar, widget catalog, clock, workspace switcher, running apps and system tray | Native DMS bar, configured on first run; editable in DMS Settings |
| Power menu and manual lock | Native DMS Power Menu bar widget, Control Center power tile, and manual shortcuts |
| Launcher and search | DMS launcher/Spotlight; no duplicate launcher |
| Control Center | Native network, VPN, Bluetooth, audio input/output, volume, brightness, printer, screen sharing, battery, Do Not Disturb and idle-inhibitor surfaces where hardware/services support them |
| Clipboard | DMS clipboard history; `wtype` installed for supported paste integration; `wl-clipboard` remains the screenshot bridge |
| Notifications and OSD | DMS Notification Center and native OSD |
| Media | DMS MPRIS controls, media dashboard, lyrics providers and audio visualizer (`cava`) |
| Wallpapers and theming | DMS wallpaper manager and Matugen; supported transitions, per-monitor controls and video wallpaper multimedia backend |
| System monitoring | DMS CPU, memory, disk, temperature, process and network widgets/dashboard |
| Privacy | DMS microphone/camera/screen-sharing indicators when the underlying portal/device reports activity |
| Display and input | DMS monitor, brightness, keyboard layout, Caps Lock and compositor settings |
| Personalization | DMS theme, density, fonts, icons, animation/reduced-motion, bar/dock/island and desktop-widget settings |
| Plugins and extensions | Native DMS plugin manager and supported plugin types remain available in DMS Settings |

Official Arch companion packages installed for DMS integrations are `cava`, `cups-pk-helper`, `i2c-tools`, `power-profiles-daemon`, `qt6-multimedia`, `qt6-multimedia-ffmpeg`, and `wtype`. External-monitor DDC/CI, printer, battery, VPN, camera and microphone integrations remain conditional on hardware, service availability and user permissions.

## Power and safety policy

The DMS Power Menu is available for deliberate user actions: lock, log out, suspend, hibernate, reboot, firmware reboot and shutdown, according to DMS and system capabilities. These are never triggered automatically by inactivity.

Cronos keeps all AC/battery idle-lock, monitor-off, post-lock monitor-off and suspend timeouts at zero, disables automatic DPMS fade and lock-before-suspend, and does not install or run Hypridle/Swayidle. Manual lock and manual power-menu actions remain available. On a fresh profile, the first-run helper selects and verifies the native `performance` power-profiles-daemon profile when the platform advertises it; otherwise it leaves the existing power policy unchanged. DMS's Control Center remains the graphical control, and a later user choice is never overwritten. When the platform uses AMD P-State/EPP, the native daemon owns that transition; Cronos does not write CPU sysfs values, change voltage/clock limits, or disable thermal protections.

The Control Center's idle-inhibitor toggle is a user-invoked DMS feature; it does not create an automatic idle policy. The firewall, system update confirmation, Timeshift scope and official-repository rules remain Cronos-managed safeguards.

## Mouse focus behavior

Cronos enables Hyprland's `input.follow_mouse = 1` by default, so moving the pointer over a window focuses it and keyboard input follows that window. This overrides DMS's embedded upstream default of `0`. The setting is written in the DMS-owned `~/.config/hypr/dms/input.lua` include and is visible in **DMS Settings → Input → Mouse & touchpad → Mouse → Focus follows mouse**. DMS can change it graphically. The installer also verifies that the active `~/.config/hypr/hyprland.lua` imports `require("dms.input")` exactly once; if the include is missing, Cronos adds it so the DMS input settings actually override Hyprland's earlier `follow_mouse = 0` default. Cronos applies the default only once and records a private marker, so a later choice to turn it off is not overwritten by future installer runs.

## Keyboard shortcuts

The standard shortcuts remain editable in DMS's graphical keybinding settings. Cronos explicitly unbinds conflicting stock actions before assigning the requested keys: **Super+D** opens DMS's application-only launcher, **Super+E** opens Thunar, and **Super+R** opens Firefox. DMS documents the launcher as an application-launcher modal; the `launcher` and legacy `spotlight` targets are aliases. **Super+Return** opens a normal isolated Kitty window; **Super+T** is intentionally left unbound. Kitty uses Hyprland's per-window `tile = true` rule with `pseudo = false`, so each terminal fills its assigned Dwindle tile instead of retaining an undersized pseudotile; fullscreen and maximize requests are suppressed. Hyprland 0.57 removed the old global Dwindle `pseudotile` option, so Cronos does not set it. Super+Print captures a selected region, saves it under Pictures/Screenshots and copies the same PNG to the clipboard. Ctrl+Alt shortcuts open Firefox, notifications, Settings, wallpaper and process monitor; media keys use DMS MPRIS/audio IPC with 5% volume steps. The upgrade migration preserves unrelated personal shortcuts and makes the requested D/E/R assignments idempotent. See `config/hypr/dms/binds-user.lua`.

## Plugin policy

The DMS plugin framework is enabled and accessible. Cronos does not silently download arbitrary third-party plugins: plugin code executes inside the desktop session and must be reviewed for compatibility, maintenance and trust before inclusion in the default installation. DMS built-in modules and upstream packaged features are preferred. There is no AUR fallback.

## References

- DMS upstream: https://github.com/duxlabs-dev/dux-shell
- DMS 2.1 release notes: https://github.com/duxlabs-dev/dux-shell/releases/tag/v2.1.0
- DMS 2.1.2 source tag: https://github.com/duxlabs-dev/dux-shell/tree/v2.1.2
- DMS installation and settings: https://duxlabs.dev/docs/dms/installation/
- DMS keybindings and IPC: https://duxlabs.dev/docs/dms/keybinds-ipc
- Arch Linux DMS package and optional dependencies: https://archlinux.org/packages/extra/x86_64/dux-shell/
