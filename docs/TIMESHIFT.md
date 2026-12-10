# Cronos Timeshift policy

Cronos uses Timeshift for **system files and configuration only**. It is not a personal-file backup tool. The data SSD, `/home`, `/root`, removable media and mounted volumes are excluded.

## Initialization

`scripts/configure-timeshift.sh` runs automatically in the staged installer after native packages and automated code acceptance, but before service, storage, firewall, SDDM or desktop configuration. It remains available as a read-only preview/on-demand setup helper. The `--apply --yes` form is reserved for the approved main-installer transaction and must not be used for unattended updates or routine operation.

The helper only prepares a new configuration when all of the following are true:

- The root filesystem is ext4 and its UUID can be read from `findmnt`.
- The installed Timeshift package supplies its normal `/etc/timeshift/default.json` template.
- `/etc/timeshift/timeshift.json` does not already exist.

It copies the official template's structure and sets RSYNC mode, the root filesystem UUID as the destination, and first-run state to complete. It explicitly disables all scheduled snapshots. The exclusion list covers `/home`, `/root`, `/mnt`, `/media`, `/run`, `/dev`, `/proc`, `/sys`, and `/tmp`.

An existing configuration is never overwritten. It is accepted only when it already targets the ext4 root, disables Btrfs and scheduled snapshots, and excludes all home directories and mounted data volumes. An unsafe, malformed, symlinked, or otherwise incompatible configuration is left untouched and causes the helper to stop.

The configuration helper does not itself create a snapshot, enable a scheduler, install packages, edit storage configuration, or change personal files. Immediately after configuration, `scripts/create-install-snapshot.sh` verifies the ext4 root UUID and exclusions, creates a Timeshift RSYNC snapshot, and verifies that a new snapshot appears. This pre-desktop snapshot protects subsequent service and desktop configuration; it does not automatically roll back the earlier package-manager transaction, protect personal files or protect against physical disk failure. Cronos also creates a separate snapshot after explicit approval of each full Arch update.

## Update transaction

`~/.local/bin/cronos-update` validates the Timeshift configuration again immediately before an update. It requires the destination UUID to match `/`, verifies the exclusion policy, obtains explicit confirmation, creates and verifies a root-disk RSYNC snapshot, then performs only a full `pacman -Syu --needed` transaction. A failed preflight or snapshot aborts the package operation. There is no automatic reboot.

## Validation boundaries

The automated setup test uses mocked filesystem and mount information. It verifies that dry-run is read-only, non-ext4 roots are rejected, unsafe existing configurations are preserved, safe configurations are accepted idempotently, positive includes of personal data are rejected, and apply cannot proceed without root. Where unprivileged user namespaces are available, it also executes a confirmed first-time apply with every system path redirected into a private temporary directory and verifies the resulting JSON and permissions.

A fresh minimal-Arch installation still must validate the real Timeshift template and device discovery. CI uses a mocked Timeshift binary and does not create snapshots or upgrade the physical runner. A real snapshot/restore exercise, free-space behavior on the actual root disk and a real approved package update remain separate release gates.

## References

- [ArchWiki: Timeshift](https://wiki.archlinux.org/title/Timeshift) — configuration-file location and RSYNC exclusion semantics.
- [Arch manual: timeshift(1)](https://man.archlinux.org/man/extra/timeshift/timeshift.1.en) — `--create`, `--snapshot-device`, and scripted operation.
