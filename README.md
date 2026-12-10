# cronos

**A reproducible, personalized Hyprland desktop for Arch Linux.**

cronos is an installer, configuration set, and maintenance system built around existing desktop applications. Its priorities are stability, safety, coherent wallpaper-driven theming, and graphical control for a user who does not program.

> **Development status: foundation committed; installer not released.** The repository is being built in validated stages. The current `install.sh` is deliberately fail-closed and makes no system changes. Do not use the installation command until a tested release is announced.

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

The DMS launcher includes **Initialize Cronos System Snapshots**. It prepares a root-disk-only Timeshift configuration after the user explicitly starts it; scheduled snapshots remain disabled, and actual snapshots occur only after a separately approved full system update. See [the Timeshift policy](docs/TIMESHIFT.md).

The DMS launcher also includes **Refresh Cronos Login Wallpaper**. It updates a private SDDM background snapshot from the current local DMS wallpaper without touching the source image. The original Qt6 greeter theme and its guarded system installer are documented in [the SDDM guide](docs/SDDM.md).

DMS/Matugen also generates a small **Cronos-Papirus-Dark** overlay that inherits the official Papirus-Dark icon theme and accents only generic folder icons. Red, green, blue and purple are permitted; yellow, orange and brown are excluded. See [the Papirus overlay guide](docs/PAPIRUS_OVERLAY.md).

Cronos also includes a guarded default-deny nftables firewall policy. Its preview is read-only; applying it requires explicit approval and refuses to replace any existing firewall manager or non-empty ruleset. See [the firewall guide](docs/FIREWALL.md).

The final SDDM step is separate from theme installation: it enables SDDM and selects `graphical.target` only after the Cronos theme is installed, while preserving other display managers and never interrupting the current session. See [the SDDM enablement guide](docs/SDDM_ENABLEMENT.md).

The package bootstrap transaction now resolves official package metadata, detects the supported AMD target, enables only official multilib when needed, and uses one explicitly approved full Arch upgrade/install operation. It has a read-only preview and automated rollback/safety tests; the public installer stays disabled until fresh-install validation. See [the installation guide](docs/INSTALLATION.md). The only documented Flathub exceptions are Heroic Games Launcher and Whatsie; they install per-user in a separate approval-gated step after native Arch packages.

A separate base-service transaction enables NetworkManager and Bluetooth only after explicit approval. It refuses to layer over another active network manager and rolls back only services it changed. SDDM is intentionally left for the final login stage. See [the base-service guide](docs/BASE_SERVICES.md).

The full approved choices and implementation boundaries are recorded in [the project specification](docs/PROJECT_SPEC.md), [decisions log](docs/DECISIONS.md), and [compatibility notes](docs/COMPATIBILITY.md).

Local data disks are discovered by filesystem UUID and prepared for safe, failure-tolerant boot mounting; removable media is handled separately through Thunar/UDisks2 when inserted. The storage helper is preview-first and preserves existing filesystems and mount configuration.

## Installation command (reserved for the validated release)

```bash
curl -fsSL https://raw.githubusercontent.com/sunxsaturn/cronos/main/install.sh | bash
```

This command is not ready for use yet. The guarded installer currently exits without making changes.

## Development and CI
The first-run DMS safety migration is installed through the session setup helper with HOME path-containment checks; it does not rewrite an existing DMS profile and remains user-editable after application.


GitHub is the source of truth. **Every CI job runs exclusively on the owner's physical Arch Linux machine** using the registered `cronos-arch` self-hosted runner. No GitHub-hosted runner is configured. CI runs on pushes to `main` and manual dispatch; pull-request workflows are intentionally disabled so untrusted code cannot execute on the persistent desktop runner.

See the [implementation plan](docs/IMPLEMENTATION_PLAN.md) and [self-hosted runner guide](docs/SELF_HOSTED_RUNNER.md). A repository commit means code or documentation was committed—not that it was deployed or tested in the graphical desktop session.

## License

License selection is intentionally pending. No license is asserted until the owner chooses one.
