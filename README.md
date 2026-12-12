# cronos

**A reproducible, personalized Hyprland desktop for Arch Linux.**

cronos is an installer, configuration set, and maintenance system built around existing desktop applications. Its priorities are stability, safety, coherent wallpaper-driven theming, and graphical control for a user who does not program.

> **Development/pre-release status: public one-command installer enabled.** Automated code and post-install checks pass, and live graphical acceptance has passed on the owner's existing Arch machine. A full clean install from a bare minimal Arch baseline has not yet been physically validated, so this is not a validated v1 release. Use only on a minimal Arch Linux x86_64 system with supported AMD graphics and ext4 root.

## Project rules

- Arch Linux x86_64; start from a fresh minimal Arch installation.
- Official Arch repositories first. Flatpak is a documented fallback only when a suitable official package is unavailable.
- No AUR packages or AUR dependencies, including transitive dependencies.
- Prefer established applications. New work is limited to configuration, templates, scripts, and integrations—not a replacement desktop application.
- Protect every existing disk and personal file. Never format, repartition, erase, or silently overwrite storage.
- Important everyday settings should be graphically configurable wherever existing software supports it.
- Full Arch upgrades only; never partial upgrades. Updates require user approval.
- No automatic lock, monitor power-off, suspend, hibernate, or idle power-saving behavior.
- Do not claim a feature is complete without validation on the intended environment.

## Core desktop

Hyprland · Dux Shell (DMS) · Matugen · SDDM · PipeWire/WirePlumber · Thunar · Swayimg · Papers · gImageReader/Tesseract for local OCR · Kitty · Zsh.

Easy Effects starts in hidden service mode so audio processing can run after login without opening an extra window.

The installer now initializes a root-disk-only Timeshift configuration and creates a verified pre-desktop restore point automatically. The DMS launcher remains available for on-demand setup; scheduled snapshots remain disabled. See [the Timeshift policy](docs/TIMESHIFT.md).

Cronos uses DMS as its native shell rather than layering duplicate launchers, notification daemons, clipboard managers or wlogout. A first-run DMS profile enables the native bottom bar, Power Menu, centered clock, Island and system/media widgets. DMS starts in its wallpaper-derived Dynamic Matugen theme and coordinates its supported GTK, Hyprland, Qt, Firefox, Kitty and Discord-family themes. A generated `Cronos-Dynamic-Cursor` follows the wallpaper accent in both Hyprcursor and XCursor clients, with Vimix retained as a fallback for cursor shapes not supplied by Cronos. JetBrainsMono Nerd Font is shared across supported text roles. Existing DMS settings are preserved. See [the DMS feature guide](docs/DMS_FEATURES.md).

Zsh uses a compact Starship prompt and a minimal Fastfetch summary; both inherit DMS/Matugen colors from Kitty’s live ANSI palette, including shell syntax highlighting and autosuggestions.

The DMS launcher also includes **Refresh Cronos Login Wallpaper**. It updates a private SDDM background snapshot from the current local DMS wallpaper without touching the source image. The original Qt6 greeter theme and its guarded system installer are documented in [the SDDM guide](docs/SDDM.md).

DMS/Matugen also generates a small **Cronos-Papirus-Dark** overlay that inherits the official Papirus-Dark icon theme and accents only generic folder icons; full-colour application artwork and upstream Papirus assets remain untouched. The same wallpaper hook refreshes the dynamic cursor assets and a validated, persistent SDDM accent palette at `/var/tmp/cronos-sddm-palette.json`. The SDDM wallpaper background remains a separate, manually refreshed snapshot. See [the Papirus overlay guide](docs/PAPIRUS_OVERLAY.md) and [SDDM guide](docs/SDDM.md).

Cronos also includes a guarded default-deny nftables firewall policy. Its preview is read-only; applying it requires explicit approval and refuses to replace any existing firewall manager or non-empty ruleset. See [the firewall guide](docs/FIREWALL.md).

The final SDDM step is separate from theme installation: it enables SDDM and selects `graphical.target` only after the Cronos theme is installed, while preserving other display managers and never interrupting the current session. See [the SDDM enablement guide](docs/SDDM_ENABLEMENT.md).

The package bootstrap transaction automatically disables every non-approved Pacman repository, replaces custom repository sources with the standard Arch mirrorlist, retains a root-only backup of the original configuration, resolves official package metadata, detects the supported AMD target, and uses the fixed official full Arch upgrade/install plan with automatic confirmations when invoked through the one-command installer. A verified root-only Timeshift restore point is created before service and desktop configuration; it excludes personal files and mounted data. Package-manager transactions themselves are not automatically rolled back. See [the installation guide](docs/INSTALLATION.md). The only documented Flathub exceptions are Heroic Games Launcher and Whatsie; they install per-user after native Arch packages. The one-command installer automatically approves this fixed fallback list and imports the GPG key from Flathub's official descriptor without disabling signature verification.

The standalone base-service helper requires explicit approval; the one-command installer automatically approves its fixed NetworkManager/Bluetooth stage. It refuses to layer over another active network manager and rolls back only services it changed. SDDM is intentionally left for the final login stage. See [the base-service guide](docs/BASE_SERVICES.md).

The full approved choices and implementation boundaries are recorded in [the project specification](docs/PROJECT_SPEC.md), [decisions log](docs/DECISIONS.md), and [compatibility notes](docs/COMPATIBILITY.md).

Local data disks are discovered by filesystem UUID and prepared for safe, failure-tolerant boot mounting; removable media is handled separately through Thunar/UDisks2 when inserted. The storage helper is preview-first and preserves existing filesystems and mount configuration.

## Install Cronos (development/pre-release)

Run this single command from a terminal as your regular user on a minimal Arch Linux x86_64 installation:

```bash
curl -fsSL https://raw.githubusercontent.com/sunxsaturn/cronos/main/install.sh | bash
```

This is the one canonical installation command for every Cronos installation. `curl` must already be available because it retrieves the installer; the command cannot download itself without it. The installer automatically bootstraps `tar` and Python from the official Arch repositories when needed. It resolves `main` to an immutable commit SHA, requires a successful owner-machine CI run for that exact commit, downloads the archive by SHA, and runs the staged installer with the fixed installation plan. Administrator authentication may still request your password. Safety and preflight checks remain active; the installer does not reboot or format disks.

Before changing services, storage, firewall, SDDM or desktop files, Cronos creates and verifies a root-only Timeshift RSYNC restore point. It excludes /home, /root, /mnt and /media, and leaves scheduled snapshots disabled. This protects subsequent system configuration, not the earlier package-manager transaction, personal files or the physical disk. No automatic restore is attempted.

The project remains development/pre-release until the complete clean-install and physical graphical acceptance gates pass.

## Development and CI
The first-run DMS safety migration is installed through the session setup helper with HOME path-containment checks; it does not rewrite an existing DMS profile and remains user-editable after application.


GitHub is the source of truth. **Every CI job runs exclusively on the owner's physical Arch Linux machine** using the registered `cronos-arch` self-hosted runner. No GitHub-hosted runner is configured. Pushes to `main` run Bash/Python syntax validation and the complete automated suite (`scripts/accept-cronos.sh --automated`, covering every `tests/test-*.sh` file). Pull-request workflows are intentionally disabled.

Routine CI does not repair, redeploy, or modify the live desktop. A manual dispatch on `main` exposes a boolean `repair_live_desktop` option that defaults to `false`; enabling it explicitly opts into the installer-state migration and live DMS/Hyprland repair/acceptance, which can change user configuration and the active session. The persistent runner is a high-trust machine: restrict repository write access to trusted maintainers and never run untrusted PR or branch code on it. See the [self-hosted runner security notes](docs/SELF_HOSTED_RUNNER.md).

See the [implementation plan](docs/IMPLEMENTATION_PLAN.md) and [self-hosted runner guide](docs/SELF_HOSTED_RUNNER.md). A repository commit means code or documentation was committed—not that it was deployed or tested in the graphical desktop session.

## License

License selection is intentionally pending. No license is asserted until the owner chooses one.
