# Package manifests

The `.tsv` files describe intended package roles, not frozen versions. Columns are:

1. `package`: exact Arch package name.
2. `repository`: `core`, `extra`, or `multilib`.
3. `status`: `required`, `optional`, `candidate`, or `conditional`.
4. `purpose`: why cronos needs the package.

## Manifest files

- `base.tsv`: desktop session, portal, network, audio, user-account management for the guarded Zsh login-shell step, and hardware-conditional graphics packages; also includes `curl` for HTTPS metadata/bootstrap retrieval.
- `desktop.tsv`: shell-adjacent utilities, themes, and Qt6 SVG/WebP image plugins used by the SDDM fallback and wallpaper snapshot; file manager, image viewer, PDF viewer, printing, system snapshots and terminal tools.
- `applications.tsv`: required general-purpose applications.
- `audio.tsv`: REAPER, Guitarix, Qpwgraph, EasyEffects and Calf.
- `gaming.tsv`: Steam and hardware-appropriate 32-bit graphics/audio support; GameMode and MangoHud are excluded.
- `ocr.tsv`: required local OCR frontend, engine, and Portuguese/English language data.
- `runtime.tsv`: required and optional integration helpers, including Python for safe state/metadata processing, sudo for explicit privileged actions, and `pacman-contrib` for DMS `checkupdates` discovery.
- `flatpak.tsv`: Flathub application IDs for approved fallbacks only. It is not a pacman package list; `scripts/install-flatpak-fallbacks.sh` handles this manifest separately.

## Runtime resolution policy

`scripts/check-official-packages.sh` checks each direct package against the exact repository declared in its manifest, then uses pacman's sync `--print` mode to resolve the complete dependency closure. Every reported dependency must come from an enabled official `core`, `extra`, or `multilib` repository. It can run against the host's existing sync databases or against a disposable database supplied through the `CRONOS_PACMAN` and `CRONOS_PACMAN_CONF` overrides.

`scripts/check-fresh-official-packages.sh` downloads the current `core.db`, `extra.db`, and `multilib.db` repository archives over HTTPS into a temporary pacman database, then runs the same read-only package/dependency resolver against those archives. It downloads no package archives, does not run `pacman --refresh`, and never modifies the host's pacman database, package cache, pacman configuration or installed packages. The temporary files are removed after the check. This validates current repository availability on the existing runner; it does not replace validation on a fresh minimal Arch installation.

The `candidate` packages are not installed by default until their feature acceptance test passes. The `optional` packages are enabled only when their integration is actually used. Conditional graphics packages are selected after hardware detection. The local OCR packages are required because the approved workflow has an official-repository implementation; its real graphical acceptance test remains a release gate.

No package version is pinned. Do not treat a package's transitive dependency list as authorization to add an AUR source. All dependencies must resolve from official Arch repositories.

## Source policy

- Arch official repositories first for native packages; the official `flatpak` runtime is installed from Extra when a documented Flathub fallback is required.
- Flathub application IDs must appear only in `flatpak.tsv` and are installed per-user after explicit approval.
- Multilib is enabled only when a selected multilib package is required and the user has a compatible system.
- Flatpak is a fallback only when an appropriate official package is unavailable or unsuitable for a documented technical reason.
- No AUR, AUR helpers, Git development packages from AUR, or third-party pacman repositories.
- No package version pinning.


## DMS updates and approval

DMS 2.1 supplies the native Software Updates panel and notification UI. The fresh-profile defaults enable daily discovery/notifications, disable AUR and Flatpak sources, and send the Update action to `~/.local/bin/cronos-update`. The required `pacman-contrib` package supplies `checkupdates`, which obtains update information using a separate temporary pacman database rather than changing the live package database (see the [Arch manual](https://man.archlinux.org/man/extra/pacman-contrib/checkupdates.8.en)).

The Cronos helper requires an interactive terminal and a second, explicit approval. It validates the official repository list, installed package database, package lock, free root space, ext4 root UUID, and Timeshift RSYNC settings. Snapshot destination must be the root UUID. The exclusions must cover all user homes, `/root`, `/mnt`, and `/media`; positive include rules for these locations are rejected. Only after Timeshift confirms a system snapshot does the helper run the full `pacman -Syu --needed` transaction. Failures abort the upgrade. No AUR, Flatpak, partial upgrade, unattended confirmation, or reboot is performed.

System snapshots protect system files and configuration, not personal files. The secondary data SSD and personal home directories must stay outside the snapshot.
