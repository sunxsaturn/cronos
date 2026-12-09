#!/usr/bin/env bash
set -Eeuo pipefail

cat >&2 <<'MESSAGE'
cronos is under development.

The repository foundation is being assembled, but the installer has not yet
passed its fresh-Arch, repeat-run, storage-safety, and desktop validation gates.

No packages, services, filesystems, or user configuration have been changed.
This guarded entry point intentionally refuses to install an incomplete system.

The installation command will be enabled only after a validated release is
published. See docs/IMPLEMENTATION_PLAN.md for project status.
MESSAGE

exit 2
