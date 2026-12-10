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

Cronos keeps all AC/battery idle-lock, monitor-off, post-lock monitor-off and suspend timeouts at zero, disables automatic DPMS fade and lock-before-suspend, and does not install or run Hypridle/Swayidle. Manual lock and manual power-menu actions remain available.

The Control Center's idle-inhibitor toggle is a user-invoked DMS feature; it does not create an automatic idle policy. The firewall, system update confirmation, Timeshift scope and official-repository rules remain Cronos-managed safeguards.

## Keyboard shortcuts

The standard shortcuts remain editable in DMS's graphical keybinding settings. Cronos adds DMS IPC bindings for the Power Menu, manual lock, clipboard, notifications, Control Center, media dashboard, wallpaper dashboard, notepad, Settings and process monitor. See `config/hypr/dms/binds-user.lua`.

## Plugin policy

The DMS plugin framework is enabled and accessible. Cronos does not silently download arbitrary third-party plugins: plugin code executes inside the desktop session and must be reviewed for compatibility, maintenance and trust before inclusion in the default installation. DMS built-in modules and upstream packaged features are preferred. There is no AUR fallback.

## References

- DMS upstream: https://github.com/duxlabs-dev/dux-shell
- DMS 2.1 release notes: https://github.com/duxlabs-dev/dux-shell/releases/tag/v2.1.0
- DMS 2.1.2 source tag: https://github.com/duxlabs-dev/dux-shell/tree/v2.1.2
- DMS installation and settings: https://duxlabs.dev/docs/dms/installation/
- DMS keybindings and IPC: https://duxlabs.dev/docs/dms/keybinds-ipc
- Arch Linux DMS package and optional dependencies: https://archlinux.org/packages/extra/x86_64/dux-shell/
