# cronos

**A reproducible, personalized Hyprland desktop for Arch Linux.**

cronos is an installer, configuration set, and maintenance system built around existing desktop applications. Its priorities are stability, safety, coherent wallpaper-driven theming, and graphical control for a user who does not program.

> **Development/pre-release status: public one-command installer enabled.** Automatic code, post-install system, and first-Hyprland-login acceptance are wired into the installer. A full clean-install and physical graphical acceptance has not yet been completed, so this is not a validated v1 release. Use only on a new minimal Arch Linux x86_64 system with supported AMD graphics and ext4 root.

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

## Installation command (development/pre-release)

```bash
bash -c '
set -Eeuo pipefail
if ! command -v curl >/dev/null 2>&1 || ! command -v tar >/dev/null 2>&1 || ! command -v python >/dev/null 2>&1; then
  command -v pacman >/dev/null 2>&1 || { printf "Pacman is unavailable; cannot bootstrap Cronos prerequisites.\n" >&2; exit 1; }
  [[ -r /etc/pacman.d/mirrorlist ]] || { printf "The official Arch mirrorlist is missing.\n" >&2; exit 1; }
  bootstrap_conf="$(mktemp /tmp/cronos-bootstrap-pacman.XXXXXXXX)"
  trap '\''rm -f -- "$bootstrap_conf"'\'' EXIT
  cat > "$bootstrap_conf" <<PACMAN
[options]
Architecture = auto
SigLevel = Required DatabaseOptional
LocalFileSigLevel = Optional

[core]
Include = /etc/pacman.d/mirrorlist

[extra]
Include = /etc/pacman.d/mirrorlist

[multilib]
Include = /etc/pacman.d/mirrorlist
PACMAN
  chmod 0644 "$bootstrap_conf"
  printf "Automatically bootstrapping curl/tar/Python from official Arch repositories; administrator authentication may request your password.\n"
  if command -v sudo >/dev/null 2>&1 && sudo -v; then
    sudo pacman --config "$bootstrap_conf" --sync --refresh --sysupgrade --needed --noconfirm curl tar python
  elif command -v su >/dev/null 2>&1; then
    su -c "pacman --config '$bootstrap_conf' --sync --refresh --sysupgrade --needed --noconfirm curl tar python" root
  else
    printf "Neither sudo nor su is available.\n" >&2
    exit 1
  fi
fi
curl -fsSL https://raw.githubusercontent.com/sunxsaturn/cronos/main/install.sh | bash
'
```

The documented one-command wrapper bootstraps curl, tar and Python when needed from official Arch repositories with automatic package confirmations. The public installer can bootstrap tar/Python itself, then resolves the main-branch commit, requires the latest CI attempt for that exact commit to pass, downloads the archive by immutable SHA, and runs the staged installer in automatic-confirmation mode. Administrator authentication may still request a password; safety and preflight checks remain active. A failed run automatically resumes the same SHA even if main has advanced. No packages need to be manually installed beforehand beyond the minimal Arch base, working internet, official mirrorlist, Pacman and a root-authentication path.

Before changing services, storage, firewall, SDDM or desktop files, Cronos creates and verifies a root-only Timeshift RSYNC restore point. It excludes /home, /root, /mnt and /media, and leaves scheduled snapshots disabled. This protects subsequent system configuration, not the earlier package-manager transaction, personal files or the physical disk. No automatic restore is attempted.

The project remains development/pre-release until the complete clean-install and physical graphical acceptance gates pass.

## Development and CI
The first-run DMS safety migration is installed through the session setup helper with HOME path-containment checks; it does not rewrite an existing DMS profile and remains user-editable after application.


GitHub is the source of truth. **Every CI job runs exclusively on the owner's physical Arch Linux machine** using the registered `cronos-arch` self-hosted runner. No GitHub-hosted runner is configured. Pushes to `main` run Bash/Python syntax validation and the complete automated suite (`scripts/accept-cronos.sh --automated`, covering every `tests/test-*.sh` file). Pull-request workflows are intentionally disabled.

Routine CI does not repair, redeploy, or modify the live desktop. A manual dispatch on `main` exposes a boolean `repair_live_desktop` option that defaults to `false`; enabling it explicitly opts into the installer-state migration and live DMS/Hyprland repair/acceptance, which can change user configuration and the active session. The persistent runner is a high-trust machine: restrict repository write access to trusted maintainers and never run untrusted PR or branch code on it. See the [self-hosted runner security notes](docs/SELF_HOSTED_RUNNER.md).

See the [implementation plan](docs/IMPLEMENTATION_PLAN.md) and [self-hosted runner guide](docs/SELF_HOSTED_RUNNER.md). A repository commit means code or documentation was committed—not that it was deployed or tested in the graphical desktop session.

## License

License selection is intentionally pending. No license is asserted until the owner chooses one.
