# cronos — foundation validation notes

**Research date:** 2026-12-09

## Read-only package-source checker

`scripts/check-official-packages.sh` checks package manifest entries against existing local pacman sync databases. By default it checks `required` entries; `--status` also accepts `optional`, `candidate`, `conditional`, or `all`.

It rejects enabled repositories outside the official `core`, `extra`, and `multilib` set; rejects packages missing from their declared repository; and refuses a package group when its official repository is disabled. It does not refresh databases, edit pacman configuration, install software, or modify system configuration. Its result is only as current as the machine's local sync database. `scripts/check-fresh-official-packages.sh` complements it by downloading only the official `core`, `extra`, and `multilib` repository database archives over HTTPS into a disposable temporary pacman DB/cache path, then resolving packages and dependency closure through the existing checker. It does not run a pacman refresh transaction, download package archives, install packages, or modify the host pacman database, cache, configuration, installed packages or system configuration. This validates current package availability on the existing Arch host; clean fresh-install validation remains a separate release gate.

Automated tests use fake pacman commands and databases. They cover successful resolution, a missing package, a third-party repository, and a disabled official repository. These tests do not claim that packages were installed or that the checker has been exercised on a physical Arch machine.

## Dux Shell compatibility baseline

- Arch Extra provides the stable `dux-shell` package (2.1.2-1 at the research date); this is the selected DMS source. Do not use `dux-shell-git` or any AUR build. [Arch package record](https://archlinux.org/packages/extra/x86_64/dux-shell/) · [Upstream installation guide](https://duxlabs.dev/docs/dms/installation/)
- Upstream documents launcher/search, notifications, NetworkManager/iwd networking, VPN, BlueZ Bluetooth, PipeWire audio, power/brightness, system monitoring, wallpaper management, clipboard history, media controls, themes, and multi-monitor support. [DMS overview](https://duxlabs.dev/docs/dms/overview)
- DMS documents editable notification history and Do Not Disturb controls, and a built-in clipboard-history surface. [Keyboard navigation](https://duxlabs.dev/docs/dms/keyboard-navigation) · [Clipboard manager](https://duxlabs.dev/docs/dms/cli-clipboard)
- The documentation reviewed does not yet prove cronos's precise wallpaper interval/random/sequential/persistent-offline workflow, sensitive clipboard-entry exclusion, or automatic notification-banner suppression while fullscreen/gaming. These remain acceptance gates, not completed features.
- DMS's native settings and shell are the preferred implementation. Do not add Waybar, Fuzzel, SwayNC, or a second clipboard daemon to duplicate DMS features.

## Installer status

The public `install.sh` automatically confirms the fixed pre-release installation plan; administrator authentication remains required. It requires successful CI for the exact pinned commit, binds recovery state to that commit, and creates a verified root-only Timeshift checkpoint before service and desktop configuration. A complete clean-install and physical graphical acceptance run is still outstanding; this repository is not yet a validated installation release. The required user-facing installation command remains unchanged.
