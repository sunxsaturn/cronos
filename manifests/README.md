# Package manifests

The `.tsv` files describe intended package roles, not frozen versions. Columns are:

1. `package`: exact Arch package name.
2. `repository`: `core`, `extra`, or `multilib`.
3. `status`: `required`, `optional`, `candidate`, or `conditional`.
4. `purpose`: why cronos needs the package.

## Manifest files

- `base.tsv`: desktop session, portal, network, audio, and hardware-conditional graphics packages; also includes `curl` for HTTPS metadata/bootstrap retrieval.
- `desktop.tsv`: shell-adjacent utilities, themes, file manager, image viewer, PDF viewer, printing, system snapshots and terminal tools.
- `applications.tsv`: required general-purpose applications.
- `audio.tsv`: REAPER, Guitarix, Qpwgraph, EasyEffects and Calf.
- `gaming.tsv`: Steam, GameMode and hardware-appropriate 32-bit graphics support.
- `ocr.tsv`: required local OCR frontend, engine, and Portuguese/English language data.
- `runtime.tsv`: optional integration helpers and runtime dependencies.
- `flatpak.tsv`: explicit Flatpak exceptions; intentionally empty at baseline.

## Runtime resolution policy

`scripts/check-official-packages.sh` checks each direct package against the exact repository declared in its manifest, then uses pacman's sync `--print` mode to resolve the complete dependency closure. Every reported dependency must come from an enabled official `core`, `extra`, or `multilib` repository. It can run against the host's existing sync databases or against a disposable database supplied through the `CRONOS_PACMAN` and `CRONOS_PACMAN_CONF` overrides.

`scripts/check-fresh-official-packages.sh` downloads the current `core.db`, `extra.db`, and `multilib.db` repository archives over HTTPS into a temporary pacman database, then runs the same read-only package/dependency resolver against those archives. It downloads no package archives, does not run `pacman --refresh`, and never modifies the host's pacman database, package cache, pacman configuration or installed packages. The temporary files are removed after the check. This validates current repository availability on the existing runner; it does not replace validation on a fresh minimal Arch installation.

The `candidate` packages are not installed by default until their feature acceptance test passes. The `optional` packages are enabled only when their integration is actually used. Conditional graphics packages are selected after hardware detection. The local OCR packages are required because the approved workflow has an official-repository implementation; its real graphical acceptance test remains a release gate.

No package version is pinned. Do not treat a package's transitive dependency list as authorization to add an AUR source. All dependencies must resolve from official Arch repositories.

## Source policy

- Arch official repositories only for native packages.
- Multilib is enabled only when a selected multilib package is required and the user has a compatible system.
- Flatpak is a fallback only when an appropriate official package is unavailable or unsuitable for a documented technical reason.
- No AUR, AUR helpers, Git development packages from AUR, or third-party pacman repositories.
- No package version pinning.
