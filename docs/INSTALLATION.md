# Cronos package installation transaction

`scripts/install-packages.sh` is the guarded package transaction used by the public one-command installer. The public entry point remains development/pre-release. Exact-commit CI gating, immutable source acquisition, revision-bound recovery and automatic pre-desktop Timeshift restore-point creation are implemented; physical fresh-install and graphical acceptance still need their first real run.

## Guarded whole-system installer

The staged orchestrator is `scripts/install-cronos.sh`. The public `install.sh` resolves `main` to an immutable commit SHA, requires the latest CI attempt for that exact commit to succeed in `.github/workflows/ci.yml`, downloads the archive by that SHA, rejects unsafe archive paths and links, and invokes this orchestrator in automatic-confirmation apply mode. Administrator authentication may still request a password; source, hardware, filesystem and preflight safety checks remain active.

- `--dry-run` previews the official package transaction and the read-only storage/user-configuration plans without changing the machine.
- `--apply --yes` is invoked by the public parent installer, which automatically confirms the fixed installation plan; sudo/root authentication may still request a password. Direct helper invocations remain approval-gated.
- After packages are installed, the installer runs `scripts/accept-cronos.sh --automated`: Bash syntax, Python syntax, repository policy, and every deterministic integration test. Any failed test blocks all subsequent system changes.
- Every remaining component is previewed before the installer applies NetworkManager/Bluetooth, storage mounts, the nftables policy, and the SDDM theme.
- It then deploys the user's configuration, installs DMS/Matugen integrations, schedules Thunar/Xfconf setup for the real graphical session, installs only the approved per-user Flathub fallbacks, and enables SDDM as the final system stage.
- It runs `scripts/accept-cronos.sh --install` to verify the OS, hardware, installed manifest packages, services, firewall, fstab, SDDM, user units, login shell and Flatpak applications. Failure prevents a success report.
- On the first Hyprland login, systemd automatically applies DMS power-safety defaults and Thunar preferences, then checks the live Hyprland configuration/monitors, DMS IPC, disabled idle timeouts, audio services, keybindings and Thunar settings. Only this passing graphical check creates the final `complete.done` marker.
- A failed component stops the transaction. Completed stages and the exact source commit are recorded; reruns automatically use the original SHA even after main moves, and mixed-revision resumes are refused. The installer never reboots, starts/restarts SDDM, formats disks, or configures personal-file backups.
- After the native package transaction and automated code acceptance, the installer initializes a root-only Timeshift RSYNC configuration and creates/verifies a pre-desktop restore point. Scheduled snapshots remain disabled and personal homes/mounted data are excluded. This checkpoint protects subsequent service, storage, firewall, SDDM and desktop configuration; it does not roll back the earlier package-manager transaction, protect personal files or protect against root-disk failure.

The supported public command is:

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

The documented wrapper bootstraps curl, tar and Python when needed using a temporary official-only Pacman configuration and a full `pacman -Syu --needed --noconfirm` transaction. The fetched installer can bootstrap tar/Python itself. The one-command path automatically confirms fixed package and installation transactions; administrator authentication may still request a password. The public installer resolves `main` to an immutable commit SHA, requires the latest CI attempt for that exact commit to succeed in `.github/workflows/ci.yml`, downloads the archive by that SHA, rejects unsafe archive paths and links, and passes the SHA to the orchestrator. When installer state already contains a source SHA, the public bootstrap automatically downloads that exact revision for recovery even after main advances.

A failed stage retains its log, markers and source SHA; rerunning the same command automatically resumes that exact revision. The installer never reboots, formats disks, or creates personal-file backups.

After the native package transaction and automated code acceptance, the installer initializes a root-only Timeshift RSYNC configuration, verifies root UUID targeting and exclusions for `/home`, `/root`, `/mnt` and `/media`, then creates and verifies a pre-desktop-configuration snapshot. Scheduled snapshots remain disabled. This checkpoint protects subsequent service, storage, firewall, SDDM and desktop configuration; it does not roll back the earlier package-manager transaction, protect personal files, or protect against physical root-disk failure. No automatic restore is attempted.

## Selection and hardware

The helper reads the package manifests and selects only entries marked `required` or `conditional`. The current supported profile requires an AMD display controller and ext4 root filesystem. AMD-specific Vulkan packages, including the 32-bit Steam driver, are selected from the conditional manifest entries.

Optional and candidate packages are not installed. Heroic Games Launcher and Whatsie are the only approved Flatpak fallbacks because no suitable official Arch repository packages are available. AUR helpers, AUR dependencies and third-party repositories are not permitted.
The desktop manifest includes `xfconf` for the reversible Thunar preference integration, `nftables` for the guarded default-deny host firewall, and all required 32-bit Steam graphics/audio packages in official multilib.

The helper resolves current official Arch metadata and complete dependency closures using the isolated, read-only fresh-metadata checker before offering the transaction. On approved apply, it automatically disables every active repository except `core`, `extra` and `multilib`, removes custom `Server`/nonstandard `Include` source directives, and rebuilds the official repository definitions against `/etc/pacman.d/mirrorlist` before the first pacman download. Unsupported repository sections are retained as comments and the exact original `/etc/pacman.conf` is preserved in a mode-0600 backup. It uses only the official `core`, `extra` and `multilib` repositories. The official `flatpak` package is included in the native Arch transaction because the approved fallback manifest is non-empty.

## Approved Flathub fallbacks

The native Arch application manifest is preferred. The separate `manifests/flatpak.tsv` contains only two required fallbacks: Heroic Games Launcher (`com.heroicgameslauncher.hgl`) and Whatsie (`com.ktechpit.whatsie`). Both are sourced from the official Flathub remote; they are not passed to pacman.

`scripts/install-flatpak-fallbacks.sh` is a separate per-user transaction. Its default `--dry-run` checks the per-user installation and remote configuration without changing either. Direct `--apply` requires exact approval; the public parent installer automatically approves its fixed fallback list. When needed, the helper fetches Flathub's official descriptor, validates its repository URL, and imports the included GPG key with Flatpak's `--gpg-import` option. No signing-key prompt is needed and GPG verification remains enabled.

An existing `flathub` user remote is accepted only when its URL is the official `https://dl.flathub.org/repo/`; a different remote is preserved and causes a safe refusal. Applications are installed with `--user`, never system-wide. Existing installed apps are skipped. No AUR fallback, permission override, or automatic Flatpak update is configured.

### Application-specific validation

Heroic's current Flathub build uses its built-in Wine/Proton manager; it does not discover Wine/Proton Flatpak runtimes or host binaries under `/usr/bin`. It can discover Steam Proton when the Steam library is under the user's home directory. A Steam library on a separate data disk may need a narrowly-scoped per-app filesystem permission through Flatpak's graphical permission interface. Cronos deliberately grants no blanket `/mnt`, home, or host filesystem override.

Whatsie is a Qt desktop client for WhatsApp Web. Camera, microphone, screen sharing and notifications should be tested through the native Wayland desktop portal and per-app permissions. Cronos does not pre-grant camera/microphone access or alter portal permissions.

Release acceptance:
1. Launch Heroic from the DMS application launcher; sign in without granting broad filesystem access.
2. Confirm the built-in Wine/Proton manager works. Verify Steam Proton discovery only for a user-approved Steam library location; grant access only to that exact library path when necessary.
3. Launch Whatsie from the DMS application launcher; test notifications and the desktop portal's camera/microphone/screen-share consent flow.
4. Confirm neither app is autostarted and neither receives additional permissions through the installer.

Upstream capability notes: [Heroic Flathub limitations](https://flathub.org/en/apps/com.heroicgameslauncher.hgl) · [Whatsie Flathub features](https://flathub.org/en/apps/com.ktechpit.whatsie).


Upstream references: [Heroic on Flathub](https://flathub.org/en/apps/com.heroicgameslauncher.hgl), [Whatsie on Flathub](https://flathub.org/en/apps/com.ktechpit.whatsie). ArchWiki currently lists [Heroic](https://wiki.archlinux.org/title/Gaming#Game_launchers) and [Whatsie](https://wiki.archlinux.org/title/WhatsApp) as AUR packages, which Cronos intentionally excludes. Flatpak's [remote-add documentation](https://docs.flatpak.org/en/latest/using-flatpak.html#adding-a-remote) describes the signed `.flatpakrepo` descriptor used by the helper.

## Storage discovery and boot mounts

`scripts/configure-storage-mounts.sh` delegates to the Python storage planner. Its default `--dry-run` scans block-device metadata with `lsblk` and reads `/etc/fstab`; it does not mount drives, create directories, or write backups.

Eligible fixed local filesystems with unique UUIDs can be added beneath stable, label-derived paths under `/mnt/cronos/`. Existing mount points and UUID/PARTUUID/LABEL fstab entries are preserved. Existing data-drive entries under `/mnt` are normalized to mount automatically at boot: Cronos removes `noauto` and `x-systemd.automount`, adds `nofail` plus a 10-second device timeout when no timeout is already specified, and preserves other filesystem options. New entries use the same boot-safe options so an absent secondary disk does not block startup. Filesystem types with native Linux read-write support are considered; FAT/exFAT/NTFS use the invoking desktop user's UID/GID.

Root, boot/EFI, swap, pseudo-filesystems, unsupported/encrypted containers, read-only devices, removable USB/FireWire media, duplicate UUIDs, ambiguous mount layouts and occupied paths are skipped or reported for manual review. Removable devices are handled separately by Thunar Volume Manager/UDisks2 when connected or inserted; they are not added as permanent boot mounts.

Direct `--apply` requires root through sudo, a validated invoking desktop account, a private fstab backup, an atomic fstab update, and exact interactive confirmation `yes`; the public parent installer invokes `--apply --yes` under the user's automatic-confirmation instruction. Changes to existing data-drive boot options and newly-added entries share the same backup/rollback transaction. The helper never formats, repartitions, relabels, deletes, or changes file contents. Immediate mount failures are reported while the new `nofail` entry remains available for the next boot.

The current desktop's already-mounted data SSD is preserved as-is. On a fresh install, newly discovered volumes receive UUID-derived mountpoints under `/mnt/cronos/`. DMS wallpaper setup and the SDDM snapshot helper resolve the approved wallpaper SSD by its exact UUID, not by the historical mountpoint, so the existing wallpaper library remains usable if its mount path changes. The all-volume apply path remains a fresh-install acceptance test; the physical runner's automated preview is read-only.

## Official multilib

Steam requires 32-bit libraries. When `multilib` is disabled, the helper plans to enable only the official `/etc/pacman.d/mirrorlist` source. During the fixed package stage, the installer backs up the original `/etc/pacman.conf` with root-only permissions and atomically enables the standard multilib section. Custom multilib servers, nonstandard include paths and third-party repositories are rejected.

The previous pacman configuration remains available in the dated/unique backup file. The helper does not remove other repositories or modify mirrorlist contents.

## Transaction

The default `--dry-run` is read-only. Direct `--apply` requires root, the valid `SUDO_USER` identity of the intended desktop account, and exact interactive confirmation `yes`; the public parent installer instead invokes `--apply --yes` under the user's automatic-confirmation policy.

The helper verifies the pacman database and performs one full `pacman -Syu --needed --noconfirm` transaction for native Arch manifest packages only. This automatically accepts package-manager confirmations for the fixed manifest; it does not bypass repository, hardware, dependency, database or filesystem checks. The helper never uses a partial upgrade, package removals, AUR, Flathub applications, or automatic reboot.

A private state marker is created only after pacman reports complete success. It permits safe repeat runs; existing desktop stacks without that marker are refused because Cronos does not migrate another desktop environment.

After the approved package transaction installs Zsh, the helper applies `/usr/bin/zsh` as the invoking `SUDO_USER` login shell. It validates the regular account and `/etc/shells`, changes no other account field, and restores the prior shell if verification fails. The current session is not restarted; the new shell takes effect at the next login.

If pacman fails after multilib has been enabled, the official repository configuration is retained so any partially installed 32-bit packages remain resolvable. The state marker is not written, and the helper reports the failure rather than claiming a completed installation.

## Validation boundaries

The automated test uses mocks and an isolated user namespace when available. It checks the dry-run, root gate, AMD hardware check, package/repository selection, official multilib enablement and backup, complete full-upgrade flags including automatic confirmation, state-marker behavior, repeat-run safety and failed-transaction behavior.

A fresh minimal-Arch installation is still required to verify the real mirror configuration, package resolver, full package transaction, DMS/Hyprland session, SDDM, audio, storage, and graphical workflows. The public installer is intentionally enabled as a pre-release entry point at the user's direction; these acceptance gates remain open.
