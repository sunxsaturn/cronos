#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/install-packages.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cronos-package-install-test.XXXXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT

fail() { printf 'Package installer test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }
[[ "$EUID" -ne 0 ]] || fail "run as an unprivileged user."

BIN="$TMP/bin"
SYSFS="$TMP/sysfs"
mkdir -p "$BIN" "$SYSFS/0000:00:01.0"
printf '0x1002\n' > "$SYSFS/0000:00:01.0/vendor"
printf '0x030000\n' > "$SYSFS/0000:00:01.0/class"

cat > "$BIN/pacman" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf 'pacman %s\n' "$*" >> "$MOCK_PACMAN_LOG"
case "$1" in
  -Q)
    if [[ "${MOCK_EXISTING_DESKTOP:-0}" == 1 && "${2:-}" == hyprland ]]; then
      printf 'hyprland 0.57.2-1\n'
      exit 0
    fi
    exit 1
    ;;
  --database)
    [[ "$*" == "--database --check" ]] || exit 92
    exit 0
    ;;
  --sync)
    [[ "$2" == --refresh && "$3" == --sysupgrade && "$4" == --needed ]] || {
      printf 'unexpected package transaction flags: %s\n' "$*" >&2
      exit 93
    }
    [[ "$*" != *--noconfirm* ]] || exit 94
    [[ "${MOCK_PACMAN_INSTALL_FAIL:-0}" != 1 ]] || exit 2
    if [[ "${MOCK_PYTHON_BOOTSTRAP:-0}" == 1 && "$*" == "--sync --refresh --sysupgrade --needed python" ]]; then
      [[ -n "${MOCK_PYTHON_BIN:-}" ]] || exit 96
      cat > "$MOCK_PYTHON_BIN" <<'PYTHON_WRAPPER'
#!/usr/bin/env bash
exec /usr/bin/python3 "$@"
PYTHON_WRAPPER
      chmod +x "$MOCK_PYTHON_BIN"
    fi
    exit 0
    ;;
  *)
    printf 'unexpected pacman call: %s\n' "$*" >&2
    exit 95
    ;;
esac
MOCK

cat > "$BIN/pacman-conf" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ "$1" == --config && -f "$2" ]] || exit 91
config="$2"
shift 2
[[ "$*" == --repo-list ]] || exit 92
awk '
/^[[:space:]]*\[[^]]+\]/ {
  name = $0
  sub(/^[[:space:]]*\[/, "", name)
  sub(/\].*$/, "", name)
  if (name != "options") print name
}' "$config"
MOCK

cat > "$BIN/findmnt" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
case "$*" in
  "-n -o FSTYPE -T /") printf '%s\n' "${MOCK_ROOT_FSTYPE:-ext4}" ;;
  "-n -o UUID -T /") printf '%s\n' "cronos-test-root-uuid" ;;
  *) exit 93 ;;
esac
MOCK
cat > "$BIN/getent" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ "$1" == passwd && "$2" == "$MOCK_USER" ]] || exit 2
grep -E "^$MOCK_USER:" "$MOCK_PASSWD"
MOCK
cat > "$BIN/usermod" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf '%s\n' "$*" >> "$MOCK_USERMOD_LOG"
[[ "$1" == --shell && $# -eq 3 ]] || exit 3
python3 - "$MOCK_PASSWD" "$3" "$2" <<'PY'
import sys
path, user, shell = sys.argv[1:4]
with open(path, encoding="utf-8") as stream:
    rows = stream.readlines()
for index, row in enumerate(rows):
    fields = row.rstrip("\n").split(":")
    if fields[0] == user:
        fields[6] = shell
        rows[index] = ":".join(fields) + "\n"
        break
else:
    raise SystemExit(4)
with open(path, "w", encoding="utf-8") as stream:
    stream.writelines(rows)
PY
MOCK
chmod +x "$BIN/pacman" "$BIN/pacman-conf" "$BIN/findmnt" "$BIN/getent" "$BIN/usermod"
MOCK_USER="cronos-install-test-user"
export MOCK_USER

FRESH="$TMP/fresh-check.sh"
cat > "$FRESH" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf 'fresh-check\n' >> "$MOCK_FRESH_LOG"
[[ "${MOCK_FRESH_FAIL:-0}" != 1 ]] || exit 1
printf 'Mock fresh official package/dependency validation passed.\n'
MOCK
chmod +x "$FRESH"

make_fixture() {
  local name="$1"
  local root="$TMP/$name"
  mkdir -p "$root/etc" "$root/state" "$root/home"
  printf '%s:x:1000:1000:Cronos Test User:%s:/bin/bash\n' "$MOCK_USER" "$root/home" > "$root/passwd"
  printf '%s\n' /bin/bash /bin/sh /usr/bin/zsh > "$root/shells"
  : > "$root/usermod.log"
  cat > "$root/etc/pacman.conf" <<'PACMAN'
[options]
Architecture = auto

[core]
Include = /etc/pacman.d/mirrorlist

[extra]
Include = /etc/pacman.d/mirrorlist

#[multilib]
#Include = /etc/pacman.d/mirrorlist
PACMAN
  printf '%s\n' "$root"
}

run_installer() {
  local name="$1"
  shift
  local root="$TMP/$name"
  env \
    PATH="$BIN:$PATH" \
    SUDO_USER="$MOCK_USER" \
    MOCK_USER="$MOCK_USER" \
    MOCK_PASSWD="$root/passwd" \
    MOCK_USERMOD_LOG="$root/usermod.log" \
    CRONOS_LOGIN_SHELL_TEST_MODE=1 \
    CRONOS_LOGIN_SHELL_USER="$MOCK_USER" \
    CRONOS_LOGIN_SHELL_GETENT="$BIN/getent" \
    CRONOS_LOGIN_SHELL_USERMOD="$BIN/usermod" \
    CRONOS_LOGIN_SHELLS_FILE="$root/shells" \
    CRONOS_LOGIN_SHELL_LOCK="$root/state/login-shell.lock" \
    MOCK_PACMAN_LOG="$root/pacman.log" \
    MOCK_FRESH_LOG="$root/fresh.log" \
    MOCK_EXISTING_DESKTOP="${MOCK_EXISTING_DESKTOP:-0}" \
    MOCK_PACMAN_INSTALL_FAIL="${MOCK_PACMAN_INSTALL_FAIL:-0}" \
    MOCK_FRESH_FAIL="${MOCK_FRESH_FAIL:-0}" \
    CRONOS_INSTALL_TEST_MODE=1 \
    CRONOS_INSTALL_PACMAN="$BIN/pacman" \
    CRONOS_INSTALL_PACMAN_CONF="$BIN/pacman-conf" \
    CRONOS_INSTALL_FINDMNT="$BIN/findmnt" \
    CRONOS_INSTALL_PYTHON="$(command -v python3)" \
    CRONOS_INSTALL_FRESH_CHECK_SCRIPT="$FRESH" \
    CRONOS_INSTALL_PACMAN_CONF_FILE="$root/etc/pacman.conf" \
    CRONOS_INSTALL_STATE_DIR="$root/state" \
    CRONOS_INSTALL_STATE_FILE="$root/state/install-state.json" \
    CRONOS_INSTALL_LOCK_FILE="$root/state/install.lock" \
    CRONOS_INSTALL_DB_LOCK="$root/state/pacman.db.lck" \
    CRONOS_INSTALL_SYSFS_ROOT="$SYSFS" \
    MOCK_PACMAN_LOG="$root/pacman.log" \
    MOCK_FRESH_LOG="$root/fresh.log" \
    bash "$SCRIPT" "$@"
}

DRY_ROOT="$(make_fixture dry-run)"
before="$(sha256sum "$DRY_ROOT/etc/pacman.conf" | awk '{print $1}')"
preview="$(run_installer dry-run --dry-run)" || fail "safe package dry-run failed"
grep -Fq 'AMD display controller: detected' <<< "$preview" || fail "AMD hardware was not reported"
grep -Fq 'Repositories after normalization: core, extra, multilib' <<< "$preview" || fail "official repository normalization plan was not reported"
grep -Fq 'Transaction: one full pacman -Syu --needed operation' <<< "$preview" || fail "full-upgrade transaction was not described"
grep -Fq 'steam' <<< "$preview" || fail "Steam is missing from the package plan"
grep -Fq 'flatpak' <<< "$preview" || fail "the official Flatpak runtime is missing from the native package plan"
! grep -Eq 'com\\.heroicgameslauncher\\.hgl|com\\.ktechpit\\.whatsie' <<< "$preview" ||
  fail "Flathub application IDs must not enter the pacman package transaction"
grep -Fq 'vulkan-radeon' <<< "$preview" || fail "AMD Vulkan driver is missing from the package plan"
grep -Fq 'lib32-vulkan-radeon' <<< "$preview" || fail "32-bit AMD Vulkan driver is missing from the package plan"
grep -Fq 'lib32-mesa' <<< "$preview" || fail "32-bit AMD OpenGL driver is missing from the package plan"
grep -Fq 'lib32-libpulse' <<< "$preview" || fail "32-bit PulseAudio client support for PipeWire is missing"
grep -Fq 'lib32-alsa-plugins' <<< "$preview" || fail "32-bit ALSA audio compatibility is missing"
! grep -Fq 'lib32-pipewire' <<< "$preview" || fail "optional native PipeWire 32-bit package was selected"
! grep -Fq 'lib32-gamemode' <<< "$preview" || fail "optional GameMode package was selected"
[[ "$before" == "$(sha256sum "$DRY_ROOT/etc/pacman.conf" | awk '{print $1}')" ]] || fail "dry-run modified pacman.conf"
[[ ! -e "$DRY_ROOT/state/install-state.json" ]] || fail "dry-run created the install-state marker"
! grep -Eq '^pacman --sync([[:space:]]|$)' "$DRY_ROOT/pacman.log" || fail "dry-run invoked a package installation or upgrade transaction"
[[ -s "$DRY_ROOT/fresh.log" ]] || fail "dry-run did not validate fresh official package metadata"
pass "dry-run builds an AMD package plan and leaves pacman/system state unchanged"

# A dry-run on a brand-new host must not create the privileged state directory.
NO_STATE_ROOT="$(make_fixture no-state-dry-run)"
rmdir "$NO_STATE_ROOT/state"
if ! run_installer no-state-dry-run --dry-run > "$TMP/no-state-dry-run.log"; then
  fail "dry-run without an existing Cronos state directory failed"
fi
[[ ! -e "$NO_STATE_ROOT/state" ]] || fail "dry-run created /var/lib/cronos state"
pass "fresh-host dry-run does not create state directories or lock files"

make_fixture unprivileged >/dev/null
if run_installer unprivileged --apply --yes > "$TMP/unprivileged.log" 2>&1; then
  fail "unprivileged package apply unexpectedly succeeded"
fi
grep -Fq -- '--apply requires root' "$TMP/unprivileged.log" || fail "package apply did not require root"
pass "package apply requires root"

# Unsupported repositories should be reported for automatic disablement,
# while a read-only preview must not touch pacman.conf.
THIRD_ROOT="$(make_fixture third-party)"
cat >> "$THIRD_ROOT/etc/pacman.conf" <<'PACMAN'
[chaotic-aur]
Server = https://example.invalid/$repo/os/$arch
PACMAN
before_third="$(sha256sum "$THIRD_ROOT/etc/pacman.conf" | awk '{print $1}')"
run_installer third-party --dry-run > "$TMP/third-party.log" 2>&1 ||
  fail "third-party repository blocked the read-only package preview"
after_third="$(sha256sum "$THIRD_ROOT/etc/pacman.conf" | awk '{print $1}')"
[[ "$before_third" == "$after_third" ]] || fail "dry-run modified pacman.conf"
grep -Fq 'Unsupported repositories to disable automatically: chaotic-aur' "$TMP/third-party.log" ||
  fail "third-party repository was not listed for automatic disablement"
pass "unsupported repositories are scheduled for automatic disablement without changing dry-run state"

NOAMD="$TMP/no-amd"
mkdir -p "$NOAMD/sysfs"
if CRONOS_INSTALL_TEST_MODE=1 \
   CRONOS_INSTALL_PACMAN="$BIN/pacman" \
   CRONOS_INSTALL_PACMAN_CONF="$BIN/pacman-conf" \
   CRONOS_INSTALL_FINDMNT="$BIN/findmnt" \
   CRONOS_INSTALL_PYTHON="$(command -v python3)" \
   CRONOS_INSTALL_FRESH_CHECK_SCRIPT="$FRESH" \
   CRONOS_INSTALL_PACMAN_CONF_FILE="$DRY_ROOT/etc/pacman.conf" \
   CRONOS_INSTALL_STATE_DIR="$NOAMD/state" \
   CRONOS_INSTALL_STATE_FILE="$NOAMD/state/install-state.json" \
   CRONOS_INSTALL_LOCK_FILE="$NOAMD/state/install.lock" \
   CRONOS_INSTALL_DB_LOCK="$NOAMD/state/pacman.db.lck" \
   CRONOS_INSTALL_SYSFS_ROOT="$NOAMD/sysfs" \
   bash "$SCRIPT" --dry-run > "$TMP/no-amd.log" 2>&1; then
  fail "unsupported non-AMD hardware was accepted"
fi
grep -Fq 'no AMD display controller was detected' "$TMP/no-amd.log" || fail "unsupported hardware refusal was not reported"
pass "unsupported non-AMD graphics hardware is rejected before package planning"

# An existing desktop stack without a completed Cronos marker must not be
# upgraded or migrated as part of the fresh-install package transaction.
EXISTING_ROOT="$(make_fixture existing-desktop)"
if MOCK_EXISTING_DESKTOP=1 run_installer existing-desktop --dry-run > "$TMP/existing-desktop.log" 2>&1; then
  fail "an existing Hyprland desktop without the Cronos marker was accepted"
fi
grep -Fq 'does not migrate an existing desktop' "$TMP/existing-desktop.log" || fail "existing desktop refusal was not reported"
grep -Fxq "pacman -Q hyprland" "$EXISTING_ROOT/pacman.log" || fail "the existing desktop guard did not perform its read-only package query"
awk '$1 == "pacman" && $2 == "-Q" && NF == 3 { next } { bad = 1 } END { exit bad ? 1 : 0 }' "$EXISTING_ROOT/pacman.log" || fail "a package mutation ran after existing desktop detection"
pass "existing desktops are never migrated without a completed Cronos install marker"

# Full apply tests run only in an unprivileged user namespace with mocked
# package manager, pacman-conf, findmnt and fresh metadata checker.
if command -v unshare >/dev/null 2>&1 && unshare --user --map-root-user true >/dev/null 2>&1; then
  APPLY_ROOT="$(make_fixture namespace-apply)"
  cat >> "$APPLY_ROOT/etc/pacman.conf" <<'PACMAN'
[chaotic-aur]
Server = https://example.invalid/$repo/os/$arch
PACMAN
  if ! unshare --user --map-root-user -- env \
      PATH="$BIN:$PATH" \
      MOCK_PACMAN_LOG="$APPLY_ROOT/pacman.log" \
      SUDO_USER="$MOCK_USER" \
      MOCK_USER="$MOCK_USER" \
      MOCK_PASSWD="$APPLY_ROOT/passwd" \
      MOCK_USERMOD_LOG="$APPLY_ROOT/usermod.log" \
      CRONOS_LOGIN_SHELL_TEST_MODE=1 \
      CRONOS_LOGIN_SHELL_USER="$MOCK_USER" \
      CRONOS_LOGIN_SHELL_GETENT="$BIN/getent" \
      CRONOS_LOGIN_SHELL_USERMOD="$BIN/usermod" \
      CRONOS_LOGIN_SHELLS_FILE="$APPLY_ROOT/shells" \
      CRONOS_LOGIN_SHELL_LOCK="$APPLY_ROOT/state/login-shell.lock" \
      MOCK_FRESH_LOG="$APPLY_ROOT/fresh.log" \
      CRONOS_INSTALL_TEST_MODE=1 \
      CRONOS_INSTALL_PACMAN="$BIN/pacman" \
      CRONOS_INSTALL_PACMAN_CONF="$BIN/pacman-conf" \
      CRONOS_INSTALL_FINDMNT="$BIN/findmnt" \
      CRONOS_INSTALL_PYTHON="$(command -v python3)" \
      CRONOS_INSTALL_FRESH_CHECK_SCRIPT="$FRESH" \
      CRONOS_INSTALL_PACMAN_CONF_FILE="$APPLY_ROOT/etc/pacman.conf" \
      CRONOS_INSTALL_STATE_DIR="$APPLY_ROOT/state" \
      CRONOS_INSTALL_STATE_FILE="$APPLY_ROOT/state/install-state.json" \
      CRONOS_INSTALL_LOCK_FILE="$APPLY_ROOT/state/install.lock" \
      CRONOS_INSTALL_DB_LOCK="$APPLY_ROOT/state/pacman.db.lck" \
      CRONOS_INSTALL_SYSFS_ROOT="$SYSFS" \
      bash "$SCRIPT" --apply --yes > "$TMP/apply.log"; then
    fail "approved package installation failed in isolated namespace"
  fi
  grep -Fq 'package transaction completed successfully' "$TMP/apply.log" || fail "successful package installation was not reported"
  grep -Fq 'pacman --sync --refresh --sysupgrade --needed ' "$APPLY_ROOT/pacman.log" || fail "full system upgrade transaction was not issued"
  ! grep -Fq -- '--noconfirm' "$APPLY_ROOT/pacman.log" || fail "unattended package confirmation was used"
  grep -Fqx '[multilib]' "$APPLY_ROOT/etc/pacman.conf" || fail "official multilib was not enabled"
  grep -Fq 'Architecture = auto' "$APPLY_ROOT/etc/pacman.conf" || fail "existing pacman configuration was not preserved"
  ! grep -Fqx '[chaotic-aur]' "$APPLY_ROOT/etc/pacman.conf" || fail "third-party repository remains active"
  grep -Fq '[cronos-disabled]' "$APPLY_ROOT/etc/pacman.conf" || fail "disabled third-party repository was not retained as comments"
  ! grep -Eq '^[[:space:]]*Server[[:space:]]*=' "$APPLY_ROOT/etc/pacman.conf" || fail "a custom repository Server directive remains active"
  [[ "$(grep -Ec '^Include = /etc/pacman.d/mirrorlist || fail "official repositories do not use the canonical Arch mirrorlist"
  [[ -f "$APPLY_ROOT/state/install-state.json" ]] || fail "completion state marker was not written"
  [[ "$(cut -d: -f7 "$APPLY_ROOT/passwd")" == /usr/bin/zsh ]] || fail "the invoking desktop user's login shell was not set to Zsh"
  grep -Fq -- '--shell /usr/bin/zsh cronos-install-test-user' "$APPLY_ROOT/usermod.log" || fail "the Zsh login shell helper did not target the invoking desktop user"
  [[ "$(stat -c %a "$APPLY_ROOT/state/install-state.json")" == 644 ]] || fail "install marker permissions are not 0644"
  backup_count="$(find "$APPLY_ROOT/etc" -maxdepth 1 -name 'pacman.conf.cronos-backup.*' | wc -l)"
  [[ "$backup_count" -eq 1 ]] || fail "pacman.conf backup was not retained"
  backup_file="$(find "$APPLY_ROOT/etc" -maxdepth 1 -name 'pacman.conf.cronos-backup.*' -print -quit)"
  [[ "$(stat -c %a "$backup_file")" == 600 ]] || fail "pacman.conf backup is not private"
  pass "approved apply automatically disables third-party repositories, normalizes official sources, installs packages and records completion"

  # A fresh minimal Arch host has no Python before its package bootstrap.
  PYTHON_BOOTSTRAP_ROOT="$(make_fixture python-bootstrap)"
  PYTHON_MISSING="$BIN/python-bootstrap-runtime"
  rm -f -- "$PYTHON_MISSING"
  if ! unshare --user --map-root-user -- env \
      PATH="$BIN:$PATH" \
      MOCK_PACMAN_LOG="$PYTHON_BOOTSTRAP_ROOT/pacman.log" \
      MOCK_PYTHON_BOOTSTRAP=1 \
      MOCK_PYTHON_BIN="$PYTHON_MISSING" \
      SUDO_USER="$MOCK_USER" \
      MOCK_USER="$MOCK_USER" \
      MOCK_PASSWD="$PYTHON_BOOTSTRAP_ROOT/passwd" \
      MOCK_USERMOD_LOG="$PYTHON_BOOTSTRAP_ROOT/usermod.log" \
      CRONOS_LOGIN_SHELL_TEST_MODE=1 \
      CRONOS_LOGIN_SHELL_USER="$MOCK_USER" \
      CRONOS_LOGIN_SHELL_GETENT="$BIN/getent" \
      CRONOS_LOGIN_SHELL_USERMOD="$BIN/usermod" \
      CRONOS_LOGIN_SHELLS_FILE="$PYTHON_BOOTSTRAP_ROOT/shells" \
      CRONOS_LOGIN_SHELL_LOCK="$PYTHON_BOOTSTRAP_ROOT/state/login-shell.lock" \
      MOCK_FRESH_LOG="$PYTHON_BOOTSTRAP_ROOT/fresh.log" \
      CRONOS_INSTALL_TEST_MODE=1 \
      CRONOS_INSTALL_PACMAN="$BIN/pacman" \
      CRONOS_INSTALL_PACMAN_CONF="$BIN/pacman-conf" \
      CRONOS_INSTALL_FINDMNT="$BIN/findmnt" \
      CRONOS_INSTALL_PYTHON="$PYTHON_MISSING" \
      CRONOS_INSTALL_FRESH_CHECK_SCRIPT="$FRESH" \
      CRONOS_INSTALL_PACMAN_CONF_FILE="$PYTHON_BOOTSTRAP_ROOT/etc/pacman.conf" \
      CRONOS_INSTALL_STATE_DIR="$PYTHON_BOOTSTRAP_ROOT/state" \
      CRONOS_INSTALL_STATE_FILE="$PYTHON_BOOTSTRAP_ROOT/state/install-state.json" \
      CRONOS_INSTALL_LOCK_FILE="$PYTHON_BOOTSTRAP_ROOT/state/install.lock" \
      CRONOS_INSTALL_DB_LOCK="$PYTHON_BOOTSTRAP_ROOT/state/pacman.db.lck" \
      CRONOS_INSTALL_SYSFS_ROOT="$SYSFS" \
      bash "$SCRIPT" --apply --yes > "$TMP/python-bootstrap.log"; then
    fail "Python prerequisite bootstrap failed in the isolated namespace"
  fi
  [[ -x "$PYTHON_MISSING" ]] || fail "the Python prerequisite transaction did not produce the runtime"
  first_sync="$(grep -n '^pacman --sync' "$PYTHON_BOOTSTRAP_ROOT/pacman.log" | head -n 1 | cut -d: -f2-)"
  [[ "$first_sync" == "pacman --sync --refresh --sysupgrade --needed python" ]] ||
    fail "Python was not installed through a full Syu prerequisite transaction"
  sync_count="$(grep -c '^pacman --sync' "$PYTHON_BOOTSTRAP_ROOT/pacman.log")"
  [[ "$sync_count" -eq 2 ]] || fail "Python bootstrap and native package transaction were not both run"
  [[ -f "$PYTHON_BOOTSTRAP_ROOT/state/install-state.json" ]] ||
    fail "the Python-bootstrap path did not write the completion marker"
  pass "minimal Arch bootstraps Python via a full Syu transaction before Python-backed install helpers"

  # A repeat transaction is allowed only with a valid Cronos marker and must
  # not change the already-enabled multilib configuration.
  before="$(sha256sum "$APPLY_ROOT/etc/pacman.conf" | awk '{print $1}')"
  before_marker="$(sha256sum "$APPLY_ROOT/state/install-state.json" | awk '{print $1}')"
  before_shell="$(sha256sum "$APPLY_ROOT/passwd" | awk '{print $1}')"
  before_usermod_log="$(sha256sum "$APPLY_ROOT/usermod.log" | awk '{print $1}')"
  unshare --user --map-root-user -- env \
    PATH="$BIN:$PATH" \
    MOCK_PACMAN_LOG="$APPLY_ROOT/repeat.log" \
    SUDO_USER="$MOCK_USER" \
    MOCK_USER="$MOCK_USER" \
    MOCK_PASSWD="$APPLY_ROOT/passwd" \
    MOCK_USERMOD_LOG="$APPLY_ROOT/usermod.log" \
    CRONOS_LOGIN_SHELL_TEST_MODE=1 \
    CRONOS_LOGIN_SHELL_USER="$MOCK_USER" \
    CRONOS_LOGIN_SHELL_GETENT="$BIN/getent" \
    CRONOS_LOGIN_SHELL_USERMOD="$BIN/usermod" \
    CRONOS_LOGIN_SHELLS_FILE="$APPLY_ROOT/shells" \
    CRONOS_LOGIN_SHELL_LOCK="$APPLY_ROOT/state/login-shell-repeat.lock" \
    MOCK_FRESH_LOG="$APPLY_ROOT/repeat-fresh.log" \
    CRONOS_INSTALL_TEST_MODE=1 \
    CRONOS_INSTALL_PACMAN="$BIN/pacman" \
    CRONOS_INSTALL_PACMAN_CONF="$BIN/pacman-conf" \
    CRONOS_INSTALL_FINDMNT="$BIN/findmnt" \
    CRONOS_INSTALL_PYTHON="$(command -v python3)" \
    CRONOS_INSTALL_FRESH_CHECK_SCRIPT="$FRESH" \
    CRONOS_INSTALL_PACMAN_CONF_FILE="$APPLY_ROOT/etc/pacman.conf" \
    CRONOS_INSTALL_STATE_DIR="$APPLY_ROOT/state" \
    CRONOS_INSTALL_STATE_FILE="$APPLY_ROOT/state/install-state.json" \
    CRONOS_INSTALL_LOCK_FILE="$APPLY_ROOT/state/repeat.lock" \
    CRONOS_INSTALL_DB_LOCK="$APPLY_ROOT/state/pacman.db.lck" \
    CRONOS_INSTALL_SYSFS_ROOT="$SYSFS" \
    bash "$SCRIPT" --apply --yes > "$TMP/repeat.log"
  [[ "$before" == "$(sha256sum "$APPLY_ROOT/etc/pacman.conf" | awk '{print $1}')" ]] || fail "repeat installation rewrote pacman.conf"
  [[ -f "$APPLY_ROOT/state/install-state.json" ]] || fail "repeat installation removed its state marker"
  [[ "$(stat -c %a "$APPLY_ROOT/state/install-state.json")" == 644 ]] || fail "repeat installation changed marker permissions"
  after_marker="$(sha256sum "$APPLY_ROOT/state/install-state.json" | awk '{print $1}')"
  [[ "$before_marker" == "$after_marker" ]] || fail "repeat installation changed the completion marker"
  [[ "$before_shell" == "$(sha256sum "$APPLY_ROOT/passwd" | awk '{print $1}')" ]] || fail "repeat installation changed the login shell"
  [[ "$before_usermod_log" == "$(sha256sum "$APPLY_ROOT/usermod.log" | awk '{print $1}')" ]] || fail "repeat installation rewrote the login shell"
  grep -Fq 'Existing completed Cronos install-state marker preserved' "$TMP/repeat.log" || fail "repeat install did not report marker preservation"
  pass "repeat package installation preserves the existing completion marker and multilib config"

  # A failed package transaction does not create a success marker and keeps
  # the official multilib configuration needed by any partially installed 32-bit packages.
  FAILED_ROOT="$(make_fixture failed-package)"
  if MOCK_PACMAN_INSTALL_FAIL=1 unshare --user --map-root-user -- env \
    PATH="$BIN:$PATH" \
    MOCK_PACMAN_LOG="$FAILED_ROOT/pacman.log" \
    SUDO_USER="$MOCK_USER" \
    MOCK_USER="$MOCK_USER" \
    MOCK_PASSWD="$FAILED_ROOT/passwd" \
    MOCK_USERMOD_LOG="$FAILED_ROOT/usermod.log" \
    CRONOS_LOGIN_SHELL_TEST_MODE=1 \
    CRONOS_LOGIN_SHELL_USER="$MOCK_USER" \
    CRONOS_LOGIN_SHELL_GETENT="$BIN/getent" \
    CRONOS_LOGIN_SHELL_USERMOD="$BIN/usermod" \
    CRONOS_LOGIN_SHELLS_FILE="$FAILED_ROOT/shells" \
    CRONOS_LOGIN_SHELL_LOCK="$FAILED_ROOT/state/login-shell.lock" \
    MOCK_FRESH_LOG="$FAILED_ROOT/fresh.log" \
    MOCK_PACMAN_INSTALL_FAIL=1 \
    CRONOS_INSTALL_TEST_MODE=1 \
    CRONOS_INSTALL_PACMAN="$BIN/pacman" \
    CRONOS_INSTALL_PACMAN_CONF="$BIN/pacman-conf" \
    CRONOS_INSTALL_FINDMNT="$BIN/findmnt" \
    CRONOS_INSTALL_PYTHON="$(command -v python3)" \
    CRONOS_INSTALL_FRESH_CHECK_SCRIPT="$FRESH" \
    CRONOS_INSTALL_PACMAN_CONF_FILE="$FAILED_ROOT/etc/pacman.conf" \
    CRONOS_INSTALL_STATE_DIR="$FAILED_ROOT/state" \
    CRONOS_INSTALL_STATE_FILE="$FAILED_ROOT/state/install-state.json" \
    CRONOS_INSTALL_LOCK_FILE="$FAILED_ROOT/state/install.lock" \
    CRONOS_INSTALL_DB_LOCK="$FAILED_ROOT/state/pacman.db.lck" \
    CRONOS_INSTALL_SYSFS_ROOT="$SYSFS" \
    bash "$SCRIPT" --apply --yes > "$TMP/package-failed.log" 2>&1; then
    fail "failed pacman transaction unexpectedly succeeded"
  fi
  [[ ! -e "$FAILED_ROOT/state/install-state.json" ]] || fail "failed transaction wrote a completion marker"
  [[ ! -s "$FAILED_ROOT/usermod.log" ]] || fail "failed package transaction changed the desktop user's login shell"
  grep -Eq '^\[multilib\]$' "$FAILED_ROOT/etc/pacman.conf" || fail "failed transaction rolled back required multilib support"
  pass "failed package transaction does not claim completion and preserves official multilib"

else
  printf 'SKIP: unprivileged user namespaces are unavailable; package apply remains a fresh-install acceptance gate.\n'
fi

printf '\nPackage installer tests: PASS\n'
 "$APPLY_ROOT/etc/pacman.conf" || fail "official multilib was not enabled"
  grep -Fq 'Architecture = auto' "$APPLY_ROOT/etc/pacman.conf" || fail "existing pacman configuration was not preserved"
  ! grep -Eq '^\[chaotic-aur\]' "$APPLY_ROOT/etc/pacman.conf" || fail "third-party repository remains active"
  grep -Fq '[cronos-disabled]' "$APPLY_ROOT/etc/pacman.conf" || fail "disabled third-party repository was not retained as comments"
  ! grep -Eq '^[[:space:]]*Server[[:space:]]*=' "$APPLY_ROOT/etc/pacman.conf" || fail "a custom repository Server directive remains active"
  [[ "$(grep -c '^Include = /etc/pacman.d/mirrorlist
  [[ -f "$APPLY_ROOT/state/install-state.json" ]] || fail "completion state marker was not written"
  [[ "$(cut -d: -f7 "$APPLY_ROOT/passwd")" == /usr/bin/zsh ]] || fail "the invoking desktop user's login shell was not set to Zsh"
  grep -Fq -- '--shell /usr/bin/zsh cronos-install-test-user' "$APPLY_ROOT/usermod.log" || fail "the Zsh login shell helper did not target the invoking desktop user"
  [[ "$(stat -c %a "$APPLY_ROOT/state/install-state.json")" == 644 ]] || fail "install marker permissions are not 0644"
  backup_count="$(find "$APPLY_ROOT/etc" -maxdepth 1 -name 'pacman.conf.cronos-backup.*' | wc -l)"
  [[ "$backup_count" -eq 1 ]] || fail "pacman.conf backup was not retained"
  backup_file="$(find "$APPLY_ROOT/etc" -maxdepth 1 -name 'pacman.conf.cronos-backup.*' -print -quit)"
  [[ "$(stat -c %a "$backup_file")" == 600 ]] || fail "pacman.conf backup is not private"
  pass "approved apply enables official multilib, installs the full package set and records completion"

  # A fresh minimal Arch host has no Python before its package bootstrap.
  PYTHON_BOOTSTRAP_ROOT="$(make_fixture python-bootstrap)"
  PYTHON_MISSING="$BIN/python-bootstrap-runtime"
  rm -f -- "$PYTHON_MISSING"
  if ! unshare --user --map-root-user -- env \
      PATH="$BIN:$PATH" \
      MOCK_PACMAN_LOG="$PYTHON_BOOTSTRAP_ROOT/pacman.log" \
      MOCK_PYTHON_BOOTSTRAP=1 \
      MOCK_PYTHON_BIN="$PYTHON_MISSING" \
      SUDO_USER="$MOCK_USER" \
      MOCK_USER="$MOCK_USER" \
      MOCK_PASSWD="$PYTHON_BOOTSTRAP_ROOT/passwd" \
      MOCK_USERMOD_LOG="$PYTHON_BOOTSTRAP_ROOT/usermod.log" \
      CRONOS_LOGIN_SHELL_TEST_MODE=1 \
      CRONOS_LOGIN_SHELL_USER="$MOCK_USER" \
      CRONOS_LOGIN_SHELL_GETENT="$BIN/getent" \
      CRONOS_LOGIN_SHELL_USERMOD="$BIN/usermod" \
      CRONOS_LOGIN_SHELLS_FILE="$PYTHON_BOOTSTRAP_ROOT/shells" \
      CRONOS_LOGIN_SHELL_LOCK="$PYTHON_BOOTSTRAP_ROOT/state/login-shell.lock" \
      MOCK_FRESH_LOG="$PYTHON_BOOTSTRAP_ROOT/fresh.log" \
      CRONOS_INSTALL_TEST_MODE=1 \
      CRONOS_INSTALL_PACMAN="$BIN/pacman" \
      CRONOS_INSTALL_PACMAN_CONF="$BIN/pacman-conf" \
      CRONOS_INSTALL_FINDMNT="$BIN/findmnt" \
      CRONOS_INSTALL_PYTHON="$PYTHON_MISSING" \
      CRONOS_INSTALL_FRESH_CHECK_SCRIPT="$FRESH" \
      CRONOS_INSTALL_PACMAN_CONF_FILE="$PYTHON_BOOTSTRAP_ROOT/etc/pacman.conf" \
      CRONOS_INSTALL_STATE_DIR="$PYTHON_BOOTSTRAP_ROOT/state" \
      CRONOS_INSTALL_STATE_FILE="$PYTHON_BOOTSTRAP_ROOT/state/install-state.json" \
      CRONOS_INSTALL_LOCK_FILE="$PYTHON_BOOTSTRAP_ROOT/state/install.lock" \
      CRONOS_INSTALL_DB_LOCK="$PYTHON_BOOTSTRAP_ROOT/state/pacman.db.lck" \
      CRONOS_INSTALL_SYSFS_ROOT="$SYSFS" \
      bash "$SCRIPT" --apply --yes > "$TMP/python-bootstrap.log"; then
    fail "Python prerequisite bootstrap failed in the isolated namespace"
  fi
  [[ -x "$PYTHON_MISSING" ]] || fail "the Python prerequisite transaction did not produce the runtime"
  first_sync="$(grep -n '^pacman --sync' "$PYTHON_BOOTSTRAP_ROOT/pacman.log" | head -n 1 | cut -d: -f2-)"
  [[ "$first_sync" == "pacman --sync --refresh --sysupgrade --needed python" ]] ||
    fail "Python was not installed through a full Syu prerequisite transaction"
  sync_count="$(grep -c '^pacman --sync' "$PYTHON_BOOTSTRAP_ROOT/pacman.log")"
  [[ "$sync_count" -eq 2 ]] || fail "Python bootstrap and native package transaction were not both run"
  [[ -f "$PYTHON_BOOTSTRAP_ROOT/state/install-state.json" ]] ||
    fail "the Python-bootstrap path did not write the completion marker"
  pass "minimal Arch bootstraps Python via a full Syu transaction before Python-backed install helpers"

  # A repeat transaction is allowed only with a valid Cronos marker and must
  # not change the already-enabled multilib configuration.
  before="$(sha256sum "$APPLY_ROOT/etc/pacman.conf" | awk '{print $1}')"
  before_marker="$(sha256sum "$APPLY_ROOT/state/install-state.json" | awk '{print $1}')"
  before_shell="$(sha256sum "$APPLY_ROOT/passwd" | awk '{print $1}')"
  before_usermod_log="$(sha256sum "$APPLY_ROOT/usermod.log" | awk '{print $1}')"
  unshare --user --map-root-user -- env \
    PATH="$BIN:$PATH" \
    MOCK_PACMAN_LOG="$APPLY_ROOT/repeat.log" \
    SUDO_USER="$MOCK_USER" \
    MOCK_USER="$MOCK_USER" \
    MOCK_PASSWD="$APPLY_ROOT/passwd" \
    MOCK_USERMOD_LOG="$APPLY_ROOT/usermod.log" \
    CRONOS_LOGIN_SHELL_TEST_MODE=1 \
    CRONOS_LOGIN_SHELL_USER="$MOCK_USER" \
    CRONOS_LOGIN_SHELL_GETENT="$BIN/getent" \
    CRONOS_LOGIN_SHELL_USERMOD="$BIN/usermod" \
    CRONOS_LOGIN_SHELLS_FILE="$APPLY_ROOT/shells" \
    CRONOS_LOGIN_SHELL_LOCK="$APPLY_ROOT/state/login-shell-repeat.lock" \
    MOCK_FRESH_LOG="$APPLY_ROOT/repeat-fresh.log" \
    CRONOS_INSTALL_TEST_MODE=1 \
    CRONOS_INSTALL_PACMAN="$BIN/pacman" \
    CRONOS_INSTALL_PACMAN_CONF="$BIN/pacman-conf" \
    CRONOS_INSTALL_FINDMNT="$BIN/findmnt" \
    CRONOS_INSTALL_PYTHON="$(command -v python3)" \
    CRONOS_INSTALL_FRESH_CHECK_SCRIPT="$FRESH" \
    CRONOS_INSTALL_PACMAN_CONF_FILE="$APPLY_ROOT/etc/pacman.conf" \
    CRONOS_INSTALL_STATE_DIR="$APPLY_ROOT/state" \
    CRONOS_INSTALL_STATE_FILE="$APPLY_ROOT/state/install-state.json" \
    CRONOS_INSTALL_LOCK_FILE="$APPLY_ROOT/state/repeat.lock" \
    CRONOS_INSTALL_DB_LOCK="$APPLY_ROOT/state/pacman.db.lck" \
    CRONOS_INSTALL_SYSFS_ROOT="$SYSFS" \
    bash "$SCRIPT" --apply --yes > "$TMP/repeat.log"
  [[ "$before" == "$(sha256sum "$APPLY_ROOT/etc/pacman.conf" | awk '{print $1}')" ]] || fail "repeat installation rewrote pacman.conf"
  [[ -f "$APPLY_ROOT/state/install-state.json" ]] || fail "repeat installation removed its state marker"
  [[ "$(stat -c %a "$APPLY_ROOT/state/install-state.json")" == 644 ]] || fail "repeat installation changed marker permissions"
  after_marker="$(sha256sum "$APPLY_ROOT/state/install-state.json" | awk '{print $1}')"
  [[ "$before_marker" == "$after_marker" ]] || fail "repeat installation changed the completion marker"
  [[ "$before_shell" == "$(sha256sum "$APPLY_ROOT/passwd" | awk '{print $1}')" ]] || fail "repeat installation changed the login shell"
  [[ "$before_usermod_log" == "$(sha256sum "$APPLY_ROOT/usermod.log" | awk '{print $1}')" ]] || fail "repeat installation rewrote the login shell"
  grep -Fq 'Existing completed Cronos install-state marker preserved' "$TMP/repeat.log" || fail "repeat install did not report marker preservation"
  pass "repeat package installation preserves the existing completion marker and multilib config"

  # A failed package transaction does not create a success marker and keeps
  # the official multilib configuration needed by any partially installed 32-bit packages.
  FAILED_ROOT="$(make_fixture failed-package)"
  if MOCK_PACMAN_INSTALL_FAIL=1 unshare --user --map-root-user -- env \
    PATH="$BIN:$PATH" \
    MOCK_PACMAN_LOG="$FAILED_ROOT/pacman.log" \
    SUDO_USER="$MOCK_USER" \
    MOCK_USER="$MOCK_USER" \
    MOCK_PASSWD="$FAILED_ROOT/passwd" \
    MOCK_USERMOD_LOG="$FAILED_ROOT/usermod.log" \
    CRONOS_LOGIN_SHELL_TEST_MODE=1 \
    CRONOS_LOGIN_SHELL_USER="$MOCK_USER" \
    CRONOS_LOGIN_SHELL_GETENT="$BIN/getent" \
    CRONOS_LOGIN_SHELL_USERMOD="$BIN/usermod" \
    CRONOS_LOGIN_SHELLS_FILE="$FAILED_ROOT/shells" \
    CRONOS_LOGIN_SHELL_LOCK="$FAILED_ROOT/state/login-shell.lock" \
    MOCK_FRESH_LOG="$FAILED_ROOT/fresh.log" \
    MOCK_PACMAN_INSTALL_FAIL=1 \
    CRONOS_INSTALL_TEST_MODE=1 \
    CRONOS_INSTALL_PACMAN="$BIN/pacman" \
    CRONOS_INSTALL_PACMAN_CONF="$BIN/pacman-conf" \
    CRONOS_INSTALL_FINDMNT="$BIN/findmnt" \
    CRONOS_INSTALL_PYTHON="$(command -v python3)" \
    CRONOS_INSTALL_FRESH_CHECK_SCRIPT="$FRESH" \
    CRONOS_INSTALL_PACMAN_CONF_FILE="$FAILED_ROOT/etc/pacman.conf" \
    CRONOS_INSTALL_STATE_DIR="$FAILED_ROOT/state" \
    CRONOS_INSTALL_STATE_FILE="$FAILED_ROOT/state/install-state.json" \
    CRONOS_INSTALL_LOCK_FILE="$FAILED_ROOT/state/install.lock" \
    CRONOS_INSTALL_DB_LOCK="$FAILED_ROOT/state/pacman.db.lck" \
    CRONOS_INSTALL_SYSFS_ROOT="$SYSFS" \
    bash "$SCRIPT" --apply --yes > "$TMP/package-failed.log" 2>&1; then
    fail "failed pacman transaction unexpectedly succeeded"
  fi
  [[ ! -e "$FAILED_ROOT/state/install-state.json" ]] || fail "failed transaction wrote a completion marker"
  [[ ! -s "$FAILED_ROOT/usermod.log" ]] || fail "failed package transaction changed the desktop user's login shell"
  grep -Eq '^\[multilib\]$' "$FAILED_ROOT/etc/pacman.conf" || fail "failed transaction rolled back required multilib support"
  pass "failed package transaction does not claim completion and preserves official multilib"

else
  printf 'SKIP: unprivileged user namespaces are unavailable; package apply remains a fresh-install acceptance gate.\n'
fi

printf '\nPackage installer tests: PASS\n'
 "$APPLY_ROOT/etc/pacman.conf")" -eq 3 ]] || fail "official repositories do not use the canonical Arch mirrorlist"
  [[ -f "$APPLY_ROOT/state/install-state.json" ]] || fail "completion state marker was not written"
  [[ "$(cut -d: -f7 "$APPLY_ROOT/passwd")" == /usr/bin/zsh ]] || fail "the invoking desktop user's login shell was not set to Zsh"
  grep -Fq -- '--shell /usr/bin/zsh cronos-install-test-user' "$APPLY_ROOT/usermod.log" || fail "the Zsh login shell helper did not target the invoking desktop user"
  [[ "$(stat -c %a "$APPLY_ROOT/state/install-state.json")" == 644 ]] || fail "install marker permissions are not 0644"
  backup_count="$(find "$APPLY_ROOT/etc" -maxdepth 1 -name 'pacman.conf.cronos-backup.*' | wc -l)"
  [[ "$backup_count" -eq 1 ]] || fail "pacman.conf backup was not retained"
  backup_file="$(find "$APPLY_ROOT/etc" -maxdepth 1 -name 'pacman.conf.cronos-backup.*' -print -quit)"
  [[ "$(stat -c %a "$backup_file")" == 600 ]] || fail "pacman.conf backup is not private"
  pass "approved apply enables official multilib, installs the full package set and records completion"

  # A fresh minimal Arch host has no Python before its package bootstrap.
  PYTHON_BOOTSTRAP_ROOT="$(make_fixture python-bootstrap)"
  PYTHON_MISSING="$BIN/python-bootstrap-runtime"
  rm -f -- "$PYTHON_MISSING"
  if ! unshare --user --map-root-user -- env \
      PATH="$BIN:$PATH" \
      MOCK_PACMAN_LOG="$PYTHON_BOOTSTRAP_ROOT/pacman.log" \
      MOCK_PYTHON_BOOTSTRAP=1 \
      MOCK_PYTHON_BIN="$PYTHON_MISSING" \
      SUDO_USER="$MOCK_USER" \
      MOCK_USER="$MOCK_USER" \
      MOCK_PASSWD="$PYTHON_BOOTSTRAP_ROOT/passwd" \
      MOCK_USERMOD_LOG="$PYTHON_BOOTSTRAP_ROOT/usermod.log" \
      CRONOS_LOGIN_SHELL_TEST_MODE=1 \
      CRONOS_LOGIN_SHELL_USER="$MOCK_USER" \
      CRONOS_LOGIN_SHELL_GETENT="$BIN/getent" \
      CRONOS_LOGIN_SHELL_USERMOD="$BIN/usermod" \
      CRONOS_LOGIN_SHELLS_FILE="$PYTHON_BOOTSTRAP_ROOT/shells" \
      CRONOS_LOGIN_SHELL_LOCK="$PYTHON_BOOTSTRAP_ROOT/state/login-shell.lock" \
      MOCK_FRESH_LOG="$PYTHON_BOOTSTRAP_ROOT/fresh.log" \
      CRONOS_INSTALL_TEST_MODE=1 \
      CRONOS_INSTALL_PACMAN="$BIN/pacman" \
      CRONOS_INSTALL_PACMAN_CONF="$BIN/pacman-conf" \
      CRONOS_INSTALL_FINDMNT="$BIN/findmnt" \
      CRONOS_INSTALL_PYTHON="$PYTHON_MISSING" \
      CRONOS_INSTALL_FRESH_CHECK_SCRIPT="$FRESH" \
      CRONOS_INSTALL_PACMAN_CONF_FILE="$PYTHON_BOOTSTRAP_ROOT/etc/pacman.conf" \
      CRONOS_INSTALL_STATE_DIR="$PYTHON_BOOTSTRAP_ROOT/state" \
      CRONOS_INSTALL_STATE_FILE="$PYTHON_BOOTSTRAP_ROOT/state/install-state.json" \
      CRONOS_INSTALL_LOCK_FILE="$PYTHON_BOOTSTRAP_ROOT/state/install.lock" \
      CRONOS_INSTALL_DB_LOCK="$PYTHON_BOOTSTRAP_ROOT/state/pacman.db.lck" \
      CRONOS_INSTALL_SYSFS_ROOT="$SYSFS" \
      bash "$SCRIPT" --apply --yes > "$TMP/python-bootstrap.log"; then
    fail "Python prerequisite bootstrap failed in the isolated namespace"
  fi
  [[ -x "$PYTHON_MISSING" ]] || fail "the Python prerequisite transaction did not produce the runtime"
  first_sync="$(grep -n '^pacman --sync' "$PYTHON_BOOTSTRAP_ROOT/pacman.log" | head -n 1 | cut -d: -f2-)"
  [[ "$first_sync" == "pacman --sync --refresh --sysupgrade --needed python" ]] ||
    fail "Python was not installed through a full Syu prerequisite transaction"
  sync_count="$(grep -c '^pacman --sync' "$PYTHON_BOOTSTRAP_ROOT/pacman.log")"
  [[ "$sync_count" -eq 2 ]] || fail "Python bootstrap and native package transaction were not both run"
  [[ -f "$PYTHON_BOOTSTRAP_ROOT/state/install-state.json" ]] ||
    fail "the Python-bootstrap path did not write the completion marker"
  pass "minimal Arch bootstraps Python via a full Syu transaction before Python-backed install helpers"

  # A repeat transaction is allowed only with a valid Cronos marker and must
  # not change the already-enabled multilib configuration.
  before="$(sha256sum "$APPLY_ROOT/etc/pacman.conf" | awk '{print $1}')"
  before_marker="$(sha256sum "$APPLY_ROOT/state/install-state.json" | awk '{print $1}')"
  before_shell="$(sha256sum "$APPLY_ROOT/passwd" | awk '{print $1}')"
  before_usermod_log="$(sha256sum "$APPLY_ROOT/usermod.log" | awk '{print $1}')"
  unshare --user --map-root-user -- env \
    PATH="$BIN:$PATH" \
    MOCK_PACMAN_LOG="$APPLY_ROOT/repeat.log" \
    SUDO_USER="$MOCK_USER" \
    MOCK_USER="$MOCK_USER" \
    MOCK_PASSWD="$APPLY_ROOT/passwd" \
    MOCK_USERMOD_LOG="$APPLY_ROOT/usermod.log" \
    CRONOS_LOGIN_SHELL_TEST_MODE=1 \
    CRONOS_LOGIN_SHELL_USER="$MOCK_USER" \
    CRONOS_LOGIN_SHELL_GETENT="$BIN/getent" \
    CRONOS_LOGIN_SHELL_USERMOD="$BIN/usermod" \
    CRONOS_LOGIN_SHELLS_FILE="$APPLY_ROOT/shells" \
    CRONOS_LOGIN_SHELL_LOCK="$APPLY_ROOT/state/login-shell-repeat.lock" \
    MOCK_FRESH_LOG="$APPLY_ROOT/repeat-fresh.log" \
    CRONOS_INSTALL_TEST_MODE=1 \
    CRONOS_INSTALL_PACMAN="$BIN/pacman" \
    CRONOS_INSTALL_PACMAN_CONF="$BIN/pacman-conf" \
    CRONOS_INSTALL_FINDMNT="$BIN/findmnt" \
    CRONOS_INSTALL_PYTHON="$(command -v python3)" \
    CRONOS_INSTALL_FRESH_CHECK_SCRIPT="$FRESH" \
    CRONOS_INSTALL_PACMAN_CONF_FILE="$APPLY_ROOT/etc/pacman.conf" \
    CRONOS_INSTALL_STATE_DIR="$APPLY_ROOT/state" \
    CRONOS_INSTALL_STATE_FILE="$APPLY_ROOT/state/install-state.json" \
    CRONOS_INSTALL_LOCK_FILE="$APPLY_ROOT/state/repeat.lock" \
    CRONOS_INSTALL_DB_LOCK="$APPLY_ROOT/state/pacman.db.lck" \
    CRONOS_INSTALL_SYSFS_ROOT="$SYSFS" \
    bash "$SCRIPT" --apply --yes > "$TMP/repeat.log"
  [[ "$before" == "$(sha256sum "$APPLY_ROOT/etc/pacman.conf" | awk '{print $1}')" ]] || fail "repeat installation rewrote pacman.conf"
  [[ -f "$APPLY_ROOT/state/install-state.json" ]] || fail "repeat installation removed its state marker"
  [[ "$(stat -c %a "$APPLY_ROOT/state/install-state.json")" == 644 ]] || fail "repeat installation changed marker permissions"
  after_marker="$(sha256sum "$APPLY_ROOT/state/install-state.json" | awk '{print $1}')"
  [[ "$before_marker" == "$after_marker" ]] || fail "repeat installation changed the completion marker"
  [[ "$before_shell" == "$(sha256sum "$APPLY_ROOT/passwd" | awk '{print $1}')" ]] || fail "repeat installation changed the login shell"
  [[ "$before_usermod_log" == "$(sha256sum "$APPLY_ROOT/usermod.log" | awk '{print $1}')" ]] || fail "repeat installation rewrote the login shell"
  grep -Fq 'Existing completed Cronos install-state marker preserved' "$TMP/repeat.log" || fail "repeat install did not report marker preservation"
  pass "repeat package installation preserves the existing completion marker and multilib config"

  # A failed package transaction does not create a success marker and keeps
  # the official multilib configuration needed by any partially installed 32-bit packages.
  FAILED_ROOT="$(make_fixture failed-package)"
  if MOCK_PACMAN_INSTALL_FAIL=1 unshare --user --map-root-user -- env \
    PATH="$BIN:$PATH" \
    MOCK_PACMAN_LOG="$FAILED_ROOT/pacman.log" \
    SUDO_USER="$MOCK_USER" \
    MOCK_USER="$MOCK_USER" \
    MOCK_PASSWD="$FAILED_ROOT/passwd" \
    MOCK_USERMOD_LOG="$FAILED_ROOT/usermod.log" \
    CRONOS_LOGIN_SHELL_TEST_MODE=1 \
    CRONOS_LOGIN_SHELL_USER="$MOCK_USER" \
    CRONOS_LOGIN_SHELL_GETENT="$BIN/getent" \
    CRONOS_LOGIN_SHELL_USERMOD="$BIN/usermod" \
    CRONOS_LOGIN_SHELLS_FILE="$FAILED_ROOT/shells" \
    CRONOS_LOGIN_SHELL_LOCK="$FAILED_ROOT/state/login-shell.lock" \
    MOCK_FRESH_LOG="$FAILED_ROOT/fresh.log" \
    MOCK_PACMAN_INSTALL_FAIL=1 \
    CRONOS_INSTALL_TEST_MODE=1 \
    CRONOS_INSTALL_PACMAN="$BIN/pacman" \
    CRONOS_INSTALL_PACMAN_CONF="$BIN/pacman-conf" \
    CRONOS_INSTALL_FINDMNT="$BIN/findmnt" \
    CRONOS_INSTALL_PYTHON="$(command -v python3)" \
    CRONOS_INSTALL_FRESH_CHECK_SCRIPT="$FRESH" \
    CRONOS_INSTALL_PACMAN_CONF_FILE="$FAILED_ROOT/etc/pacman.conf" \
    CRONOS_INSTALL_STATE_DIR="$FAILED_ROOT/state" \
    CRONOS_INSTALL_STATE_FILE="$FAILED_ROOT/state/install-state.json" \
    CRONOS_INSTALL_LOCK_FILE="$FAILED_ROOT/state/install.lock" \
    CRONOS_INSTALL_DB_LOCK="$FAILED_ROOT/state/pacman.db.lck" \
    CRONOS_INSTALL_SYSFS_ROOT="$SYSFS" \
    bash "$SCRIPT" --apply --yes > "$TMP/package-failed.log" 2>&1; then
    fail "failed pacman transaction unexpectedly succeeded"
  fi
  [[ ! -e "$FAILED_ROOT/state/install-state.json" ]] || fail "failed transaction wrote a completion marker"
  [[ ! -s "$FAILED_ROOT/usermod.log" ]] || fail "failed package transaction changed the desktop user's login shell"
  grep -Eq '^\[multilib\]$' "$FAILED_ROOT/etc/pacman.conf" || fail "failed transaction rolled back required multilib support"
  pass "failed package transaction does not claim completion and preserves official multilib"

else
  printf 'SKIP: unprivileged user namespaces are unavailable; package apply remains a fresh-install acceptance gate.\n'
fi

printf '\nPackage installer tests: PASS\n'
 "$APPLY_ROOT/etc/pacman.conf")" -eq 3 ]] || fail "official repositories do not use the canonical Arch mirrorlist"
  [[ -f "$APPLY_ROOT/state/install-state.json" ]] || fail "completion state marker was not written"
  [[ "$(cut -d: -f7 "$APPLY_ROOT/passwd")" == /usr/bin/zsh ]] || fail "the invoking desktop user's login shell was not set to Zsh"
  grep -Fq -- '--shell /usr/bin/zsh cronos-install-test-user' "$APPLY_ROOT/usermod.log" || fail "the Zsh login shell helper did not target the invoking desktop user"
  [[ "$(stat -c %a "$APPLY_ROOT/state/install-state.json")" == 644 ]] || fail "install marker permissions are not 0644"
  backup_count="$(find "$APPLY_ROOT/etc" -maxdepth 1 -name 'pacman.conf.cronos-backup.*' | wc -l)"
  [[ "$backup_count" -eq 1 ]] || fail "pacman.conf backup was not retained"
  backup_file="$(find "$APPLY_ROOT/etc" -maxdepth 1 -name 'pacman.conf.cronos-backup.*' -print -quit)"
  [[ "$(stat -c %a "$backup_file")" == 600 ]] || fail "pacman.conf backup is not private"
  pass "approved apply automatically disables third-party repositories, normalizes official sources, installs packages and records completion"

  # A fresh minimal Arch host has no Python before its package bootstrap.
  PYTHON_BOOTSTRAP_ROOT="$(make_fixture python-bootstrap)"
  PYTHON_MISSING="$BIN/python-bootstrap-runtime"
  rm -f -- "$PYTHON_MISSING"
  if ! unshare --user --map-root-user -- env \
      PATH="$BIN:$PATH" \
      MOCK_PACMAN_LOG="$PYTHON_BOOTSTRAP_ROOT/pacman.log" \
      MOCK_PYTHON_BOOTSTRAP=1 \
      MOCK_PYTHON_BIN="$PYTHON_MISSING" \
      SUDO_USER="$MOCK_USER" \
      MOCK_USER="$MOCK_USER" \
      MOCK_PASSWD="$PYTHON_BOOTSTRAP_ROOT/passwd" \
      MOCK_USERMOD_LOG="$PYTHON_BOOTSTRAP_ROOT/usermod.log" \
      CRONOS_LOGIN_SHELL_TEST_MODE=1 \
      CRONOS_LOGIN_SHELL_USER="$MOCK_USER" \
      CRONOS_LOGIN_SHELL_GETENT="$BIN/getent" \
      CRONOS_LOGIN_SHELL_USERMOD="$BIN/usermod" \
      CRONOS_LOGIN_SHELLS_FILE="$PYTHON_BOOTSTRAP_ROOT/shells" \
      CRONOS_LOGIN_SHELL_LOCK="$PYTHON_BOOTSTRAP_ROOT/state/login-shell.lock" \
      MOCK_FRESH_LOG="$PYTHON_BOOTSTRAP_ROOT/fresh.log" \
      CRONOS_INSTALL_TEST_MODE=1 \
      CRONOS_INSTALL_PACMAN="$BIN/pacman" \
      CRONOS_INSTALL_PACMAN_CONF="$BIN/pacman-conf" \
      CRONOS_INSTALL_FINDMNT="$BIN/findmnt" \
      CRONOS_INSTALL_PYTHON="$PYTHON_MISSING" \
      CRONOS_INSTALL_FRESH_CHECK_SCRIPT="$FRESH" \
      CRONOS_INSTALL_PACMAN_CONF_FILE="$PYTHON_BOOTSTRAP_ROOT/etc/pacman.conf" \
      CRONOS_INSTALL_STATE_DIR="$PYTHON_BOOTSTRAP_ROOT/state" \
      CRONOS_INSTALL_STATE_FILE="$PYTHON_BOOTSTRAP_ROOT/state/install-state.json" \
      CRONOS_INSTALL_LOCK_FILE="$PYTHON_BOOTSTRAP_ROOT/state/install.lock" \
      CRONOS_INSTALL_DB_LOCK="$PYTHON_BOOTSTRAP_ROOT/state/pacman.db.lck" \
      CRONOS_INSTALL_SYSFS_ROOT="$SYSFS" \
      bash "$SCRIPT" --apply --yes > "$TMP/python-bootstrap.log"; then
    fail "Python prerequisite bootstrap failed in the isolated namespace"
  fi
  [[ -x "$PYTHON_MISSING" ]] || fail "the Python prerequisite transaction did not produce the runtime"
  first_sync="$(grep -n '^pacman --sync' "$PYTHON_BOOTSTRAP_ROOT/pacman.log" | head -n 1 | cut -d: -f2-)"
  [[ "$first_sync" == "pacman --sync --refresh --sysupgrade --needed python" ]] ||
    fail "Python was not installed through a full Syu prerequisite transaction"
  sync_count="$(grep -c '^pacman --sync' "$PYTHON_BOOTSTRAP_ROOT/pacman.log")"
  [[ "$sync_count" -eq 2 ]] || fail "Python bootstrap and native package transaction were not both run"
  [[ -f "$PYTHON_BOOTSTRAP_ROOT/state/install-state.json" ]] ||
    fail "the Python-bootstrap path did not write the completion marker"
  pass "minimal Arch bootstraps Python via a full Syu transaction before Python-backed install helpers"

  # A repeat transaction is allowed only with a valid Cronos marker and must
  # not change the already-enabled multilib configuration.
  before="$(sha256sum "$APPLY_ROOT/etc/pacman.conf" | awk '{print $1}')"
  before_marker="$(sha256sum "$APPLY_ROOT/state/install-state.json" | awk '{print $1}')"
  before_shell="$(sha256sum "$APPLY_ROOT/passwd" | awk '{print $1}')"
  before_usermod_log="$(sha256sum "$APPLY_ROOT/usermod.log" | awk '{print $1}')"
  unshare --user --map-root-user -- env \
    PATH="$BIN:$PATH" \
    MOCK_PACMAN_LOG="$APPLY_ROOT/repeat.log" \
    SUDO_USER="$MOCK_USER" \
    MOCK_USER="$MOCK_USER" \
    MOCK_PASSWD="$APPLY_ROOT/passwd" \
    MOCK_USERMOD_LOG="$APPLY_ROOT/usermod.log" \
    CRONOS_LOGIN_SHELL_TEST_MODE=1 \
    CRONOS_LOGIN_SHELL_USER="$MOCK_USER" \
    CRONOS_LOGIN_SHELL_GETENT="$BIN/getent" \
    CRONOS_LOGIN_SHELL_USERMOD="$BIN/usermod" \
    CRONOS_LOGIN_SHELLS_FILE="$APPLY_ROOT/shells" \
    CRONOS_LOGIN_SHELL_LOCK="$APPLY_ROOT/state/login-shell-repeat.lock" \
    MOCK_FRESH_LOG="$APPLY_ROOT/repeat-fresh.log" \
    CRONOS_INSTALL_TEST_MODE=1 \
    CRONOS_INSTALL_PACMAN="$BIN/pacman" \
    CRONOS_INSTALL_PACMAN_CONF="$BIN/pacman-conf" \
    CRONOS_INSTALL_FINDMNT="$BIN/findmnt" \
    CRONOS_INSTALL_PYTHON="$(command -v python3)" \
    CRONOS_INSTALL_FRESH_CHECK_SCRIPT="$FRESH" \
    CRONOS_INSTALL_PACMAN_CONF_FILE="$APPLY_ROOT/etc/pacman.conf" \
    CRONOS_INSTALL_STATE_DIR="$APPLY_ROOT/state" \
    CRONOS_INSTALL_STATE_FILE="$APPLY_ROOT/state/install-state.json" \
    CRONOS_INSTALL_LOCK_FILE="$APPLY_ROOT/state/repeat.lock" \
    CRONOS_INSTALL_DB_LOCK="$APPLY_ROOT/state/pacman.db.lck" \
    CRONOS_INSTALL_SYSFS_ROOT="$SYSFS" \
    bash "$SCRIPT" --apply --yes > "$TMP/repeat.log"
  [[ "$before" == "$(sha256sum "$APPLY_ROOT/etc/pacman.conf" | awk '{print $1}')" ]] || fail "repeat installation rewrote pacman.conf"
  [[ -f "$APPLY_ROOT/state/install-state.json" ]] || fail "repeat installation removed its state marker"
  [[ "$(stat -c %a "$APPLY_ROOT/state/install-state.json")" == 644 ]] || fail "repeat installation changed marker permissions"
  after_marker="$(sha256sum "$APPLY_ROOT/state/install-state.json" | awk '{print $1}')"
  [[ "$before_marker" == "$after_marker" ]] || fail "repeat installation changed the completion marker"
  [[ "$before_shell" == "$(sha256sum "$APPLY_ROOT/passwd" | awk '{print $1}')" ]] || fail "repeat installation changed the login shell"
  [[ "$before_usermod_log" == "$(sha256sum "$APPLY_ROOT/usermod.log" | awk '{print $1}')" ]] || fail "repeat installation rewrote the login shell"
  grep -Fq 'Existing completed Cronos install-state marker preserved' "$TMP/repeat.log" || fail "repeat install did not report marker preservation"
  pass "repeat package installation preserves the existing completion marker and multilib config"

  # A failed package transaction does not create a success marker and keeps
  # the official multilib configuration needed by any partially installed 32-bit packages.
  FAILED_ROOT="$(make_fixture failed-package)"
  if MOCK_PACMAN_INSTALL_FAIL=1 unshare --user --map-root-user -- env \
    PATH="$BIN:$PATH" \
    MOCK_PACMAN_LOG="$FAILED_ROOT/pacman.log" \
    SUDO_USER="$MOCK_USER" \
    MOCK_USER="$MOCK_USER" \
    MOCK_PASSWD="$FAILED_ROOT/passwd" \
    MOCK_USERMOD_LOG="$FAILED_ROOT/usermod.log" \
    CRONOS_LOGIN_SHELL_TEST_MODE=1 \
    CRONOS_LOGIN_SHELL_USER="$MOCK_USER" \
    CRONOS_LOGIN_SHELL_GETENT="$BIN/getent" \
    CRONOS_LOGIN_SHELL_USERMOD="$BIN/usermod" \
    CRONOS_LOGIN_SHELLS_FILE="$FAILED_ROOT/shells" \
    CRONOS_LOGIN_SHELL_LOCK="$FAILED_ROOT/state/login-shell.lock" \
    MOCK_FRESH_LOG="$FAILED_ROOT/fresh.log" \
    MOCK_PACMAN_INSTALL_FAIL=1 \
    CRONOS_INSTALL_TEST_MODE=1 \
    CRONOS_INSTALL_PACMAN="$BIN/pacman" \
    CRONOS_INSTALL_PACMAN_CONF="$BIN/pacman-conf" \
    CRONOS_INSTALL_FINDMNT="$BIN/findmnt" \
    CRONOS_INSTALL_PYTHON="$(command -v python3)" \
    CRONOS_INSTALL_FRESH_CHECK_SCRIPT="$FRESH" \
    CRONOS_INSTALL_PACMAN_CONF_FILE="$FAILED_ROOT/etc/pacman.conf" \
    CRONOS_INSTALL_STATE_DIR="$FAILED_ROOT/state" \
    CRONOS_INSTALL_STATE_FILE="$FAILED_ROOT/state/install-state.json" \
    CRONOS_INSTALL_LOCK_FILE="$FAILED_ROOT/state/install.lock" \
    CRONOS_INSTALL_DB_LOCK="$FAILED_ROOT/state/pacman.db.lck" \
    CRONOS_INSTALL_SYSFS_ROOT="$SYSFS" \
    bash "$SCRIPT" --apply --yes > "$TMP/package-failed.log" 2>&1; then
    fail "failed pacman transaction unexpectedly succeeded"
  fi
  [[ ! -e "$FAILED_ROOT/state/install-state.json" ]] || fail "failed transaction wrote a completion marker"
  [[ ! -s "$FAILED_ROOT/usermod.log" ]] || fail "failed package transaction changed the desktop user's login shell"
  grep -Eq '^\[multilib\]$' "$FAILED_ROOT/etc/pacman.conf" || fail "failed transaction rolled back required multilib support"
  pass "failed package transaction does not claim completion and preserves official multilib"

else
  printf 'SKIP: unprivileged user namespaces are unavailable; package apply remains a fresh-install acceptance gate.\n'
fi

printf '\nPackage installer tests: PASS\n'
 "$APPLY_ROOT/etc/pacman.conf" || fail "official multilib was not enabled"
  grep -Fq 'Architecture = auto' "$APPLY_ROOT/etc/pacman.conf" || fail "existing pacman configuration was not preserved"
  ! grep -Eq '^\[chaotic-aur\]' "$APPLY_ROOT/etc/pacman.conf" || fail "third-party repository remains active"
  grep -Fq '[cronos-disabled]' "$APPLY_ROOT/etc/pacman.conf" || fail "disabled third-party repository was not retained as comments"
  ! grep -Eq '^[[:space:]]*Server[[:space:]]*=' "$APPLY_ROOT/etc/pacman.conf" || fail "a custom repository Server directive remains active"
  [[ "$(grep -c '^Include = /etc/pacman.d/mirrorlist
  [[ -f "$APPLY_ROOT/state/install-state.json" ]] || fail "completion state marker was not written"
  [[ "$(cut -d: -f7 "$APPLY_ROOT/passwd")" == /usr/bin/zsh ]] || fail "the invoking desktop user's login shell was not set to Zsh"
  grep -Fq -- '--shell /usr/bin/zsh cronos-install-test-user' "$APPLY_ROOT/usermod.log" || fail "the Zsh login shell helper did not target the invoking desktop user"
  [[ "$(stat -c %a "$APPLY_ROOT/state/install-state.json")" == 644 ]] || fail "install marker permissions are not 0644"
  backup_count="$(find "$APPLY_ROOT/etc" -maxdepth 1 -name 'pacman.conf.cronos-backup.*' | wc -l)"
  [[ "$backup_count" -eq 1 ]] || fail "pacman.conf backup was not retained"
  backup_file="$(find "$APPLY_ROOT/etc" -maxdepth 1 -name 'pacman.conf.cronos-backup.*' -print -quit)"
  [[ "$(stat -c %a "$backup_file")" == 600 ]] || fail "pacman.conf backup is not private"
  pass "approved apply enables official multilib, installs the full package set and records completion"

  # A fresh minimal Arch host has no Python before its package bootstrap.
  PYTHON_BOOTSTRAP_ROOT="$(make_fixture python-bootstrap)"
  PYTHON_MISSING="$BIN/python-bootstrap-runtime"
  rm -f -- "$PYTHON_MISSING"
  if ! unshare --user --map-root-user -- env \
      PATH="$BIN:$PATH" \
      MOCK_PACMAN_LOG="$PYTHON_BOOTSTRAP_ROOT/pacman.log" \
      MOCK_PYTHON_BOOTSTRAP=1 \
      MOCK_PYTHON_BIN="$PYTHON_MISSING" \
      SUDO_USER="$MOCK_USER" \
      MOCK_USER="$MOCK_USER" \
      MOCK_PASSWD="$PYTHON_BOOTSTRAP_ROOT/passwd" \
      MOCK_USERMOD_LOG="$PYTHON_BOOTSTRAP_ROOT/usermod.log" \
      CRONOS_LOGIN_SHELL_TEST_MODE=1 \
      CRONOS_LOGIN_SHELL_USER="$MOCK_USER" \
      CRONOS_LOGIN_SHELL_GETENT="$BIN/getent" \
      CRONOS_LOGIN_SHELL_USERMOD="$BIN/usermod" \
      CRONOS_LOGIN_SHELLS_FILE="$PYTHON_BOOTSTRAP_ROOT/shells" \
      CRONOS_LOGIN_SHELL_LOCK="$PYTHON_BOOTSTRAP_ROOT/state/login-shell.lock" \
      MOCK_FRESH_LOG="$PYTHON_BOOTSTRAP_ROOT/fresh.log" \
      CRONOS_INSTALL_TEST_MODE=1 \
      CRONOS_INSTALL_PACMAN="$BIN/pacman" \
      CRONOS_INSTALL_PACMAN_CONF="$BIN/pacman-conf" \
      CRONOS_INSTALL_FINDMNT="$BIN/findmnt" \
      CRONOS_INSTALL_PYTHON="$PYTHON_MISSING" \
      CRONOS_INSTALL_FRESH_CHECK_SCRIPT="$FRESH" \
      CRONOS_INSTALL_PACMAN_CONF_FILE="$PYTHON_BOOTSTRAP_ROOT/etc/pacman.conf" \
      CRONOS_INSTALL_STATE_DIR="$PYTHON_BOOTSTRAP_ROOT/state" \
      CRONOS_INSTALL_STATE_FILE="$PYTHON_BOOTSTRAP_ROOT/state/install-state.json" \
      CRONOS_INSTALL_LOCK_FILE="$PYTHON_BOOTSTRAP_ROOT/state/install.lock" \
      CRONOS_INSTALL_DB_LOCK="$PYTHON_BOOTSTRAP_ROOT/state/pacman.db.lck" \
      CRONOS_INSTALL_SYSFS_ROOT="$SYSFS" \
      bash "$SCRIPT" --apply --yes > "$TMP/python-bootstrap.log"; then
    fail "Python prerequisite bootstrap failed in the isolated namespace"
  fi
  [[ -x "$PYTHON_MISSING" ]] || fail "the Python prerequisite transaction did not produce the runtime"
  first_sync="$(grep -n '^pacman --sync' "$PYTHON_BOOTSTRAP_ROOT/pacman.log" | head -n 1 | cut -d: -f2-)"
  [[ "$first_sync" == "pacman --sync --refresh --sysupgrade --needed python" ]] ||
    fail "Python was not installed through a full Syu prerequisite transaction"
  sync_count="$(grep -c '^pacman --sync' "$PYTHON_BOOTSTRAP_ROOT/pacman.log")"
  [[ "$sync_count" -eq 2 ]] || fail "Python bootstrap and native package transaction were not both run"
  [[ -f "$PYTHON_BOOTSTRAP_ROOT/state/install-state.json" ]] ||
    fail "the Python-bootstrap path did not write the completion marker"
  pass "minimal Arch bootstraps Python via a full Syu transaction before Python-backed install helpers"

  # A repeat transaction is allowed only with a valid Cronos marker and must
  # not change the already-enabled multilib configuration.
  before="$(sha256sum "$APPLY_ROOT/etc/pacman.conf" | awk '{print $1}')"
  before_marker="$(sha256sum "$APPLY_ROOT/state/install-state.json" | awk '{print $1}')"
  before_shell="$(sha256sum "$APPLY_ROOT/passwd" | awk '{print $1}')"
  before_usermod_log="$(sha256sum "$APPLY_ROOT/usermod.log" | awk '{print $1}')"
  unshare --user --map-root-user -- env \
    PATH="$BIN:$PATH" \
    MOCK_PACMAN_LOG="$APPLY_ROOT/repeat.log" \
    SUDO_USER="$MOCK_USER" \
    MOCK_USER="$MOCK_USER" \
    MOCK_PASSWD="$APPLY_ROOT/passwd" \
    MOCK_USERMOD_LOG="$APPLY_ROOT/usermod.log" \
    CRONOS_LOGIN_SHELL_TEST_MODE=1 \
    CRONOS_LOGIN_SHELL_USER="$MOCK_USER" \
    CRONOS_LOGIN_SHELL_GETENT="$BIN/getent" \
    CRONOS_LOGIN_SHELL_USERMOD="$BIN/usermod" \
    CRONOS_LOGIN_SHELLS_FILE="$APPLY_ROOT/shells" \
    CRONOS_LOGIN_SHELL_LOCK="$APPLY_ROOT/state/login-shell-repeat.lock" \
    MOCK_FRESH_LOG="$APPLY_ROOT/repeat-fresh.log" \
    CRONOS_INSTALL_TEST_MODE=1 \
    CRONOS_INSTALL_PACMAN="$BIN/pacman" \
    CRONOS_INSTALL_PACMAN_CONF="$BIN/pacman-conf" \
    CRONOS_INSTALL_FINDMNT="$BIN/findmnt" \
    CRONOS_INSTALL_PYTHON="$(command -v python3)" \
    CRONOS_INSTALL_FRESH_CHECK_SCRIPT="$FRESH" \
    CRONOS_INSTALL_PACMAN_CONF_FILE="$APPLY_ROOT/etc/pacman.conf" \
    CRONOS_INSTALL_STATE_DIR="$APPLY_ROOT/state" \
    CRONOS_INSTALL_STATE_FILE="$APPLY_ROOT/state/install-state.json" \
    CRONOS_INSTALL_LOCK_FILE="$APPLY_ROOT/state/repeat.lock" \
    CRONOS_INSTALL_DB_LOCK="$APPLY_ROOT/state/pacman.db.lck" \
    CRONOS_INSTALL_SYSFS_ROOT="$SYSFS" \
    bash "$SCRIPT" --apply --yes > "$TMP/repeat.log"
  [[ "$before" == "$(sha256sum "$APPLY_ROOT/etc/pacman.conf" | awk '{print $1}')" ]] || fail "repeat installation rewrote pacman.conf"
  [[ -f "$APPLY_ROOT/state/install-state.json" ]] || fail "repeat installation removed its state marker"
  [[ "$(stat -c %a "$APPLY_ROOT/state/install-state.json")" == 644 ]] || fail "repeat installation changed marker permissions"
  after_marker="$(sha256sum "$APPLY_ROOT/state/install-state.json" | awk '{print $1}')"
  [[ "$before_marker" == "$after_marker" ]] || fail "repeat installation changed the completion marker"
  [[ "$before_shell" == "$(sha256sum "$APPLY_ROOT/passwd" | awk '{print $1}')" ]] || fail "repeat installation changed the login shell"
  [[ "$before_usermod_log" == "$(sha256sum "$APPLY_ROOT/usermod.log" | awk '{print $1}')" ]] || fail "repeat installation rewrote the login shell"
  grep -Fq 'Existing completed Cronos install-state marker preserved' "$TMP/repeat.log" || fail "repeat install did not report marker preservation"
  pass "repeat package installation preserves the existing completion marker and multilib config"

  # A failed package transaction does not create a success marker and keeps
  # the official multilib configuration needed by any partially installed 32-bit packages.
  FAILED_ROOT="$(make_fixture failed-package)"
  if MOCK_PACMAN_INSTALL_FAIL=1 unshare --user --map-root-user -- env \
    PATH="$BIN:$PATH" \
    MOCK_PACMAN_LOG="$FAILED_ROOT/pacman.log" \
    SUDO_USER="$MOCK_USER" \
    MOCK_USER="$MOCK_USER" \
    MOCK_PASSWD="$FAILED_ROOT/passwd" \
    MOCK_USERMOD_LOG="$FAILED_ROOT/usermod.log" \
    CRONOS_LOGIN_SHELL_TEST_MODE=1 \
    CRONOS_LOGIN_SHELL_USER="$MOCK_USER" \
    CRONOS_LOGIN_SHELL_GETENT="$BIN/getent" \
    CRONOS_LOGIN_SHELL_USERMOD="$BIN/usermod" \
    CRONOS_LOGIN_SHELLS_FILE="$FAILED_ROOT/shells" \
    CRONOS_LOGIN_SHELL_LOCK="$FAILED_ROOT/state/login-shell.lock" \
    MOCK_FRESH_LOG="$FAILED_ROOT/fresh.log" \
    MOCK_PACMAN_INSTALL_FAIL=1 \
    CRONOS_INSTALL_TEST_MODE=1 \
    CRONOS_INSTALL_PACMAN="$BIN/pacman" \
    CRONOS_INSTALL_PACMAN_CONF="$BIN/pacman-conf" \
    CRONOS_INSTALL_FINDMNT="$BIN/findmnt" \
    CRONOS_INSTALL_PYTHON="$(command -v python3)" \
    CRONOS_INSTALL_FRESH_CHECK_SCRIPT="$FRESH" \
    CRONOS_INSTALL_PACMAN_CONF_FILE="$FAILED_ROOT/etc/pacman.conf" \
    CRONOS_INSTALL_STATE_DIR="$FAILED_ROOT/state" \
    CRONOS_INSTALL_STATE_FILE="$FAILED_ROOT/state/install-state.json" \
    CRONOS_INSTALL_LOCK_FILE="$FAILED_ROOT/state/install.lock" \
    CRONOS_INSTALL_DB_LOCK="$FAILED_ROOT/state/pacman.db.lck" \
    CRONOS_INSTALL_SYSFS_ROOT="$SYSFS" \
    bash "$SCRIPT" --apply --yes > "$TMP/package-failed.log" 2>&1; then
    fail "failed pacman transaction unexpectedly succeeded"
  fi
  [[ ! -e "$FAILED_ROOT/state/install-state.json" ]] || fail "failed transaction wrote a completion marker"
  [[ ! -s "$FAILED_ROOT/usermod.log" ]] || fail "failed package transaction changed the desktop user's login shell"
  grep -Eq '^\[multilib\]$' "$FAILED_ROOT/etc/pacman.conf" || fail "failed transaction rolled back required multilib support"
  pass "failed package transaction does not claim completion and preserves official multilib"

else
  printf 'SKIP: unprivileged user namespaces are unavailable; package apply remains a fresh-install acceptance gate.\n'
fi

printf '\nPackage installer tests: PASS\n'
 "$APPLY_ROOT/etc/pacman.conf")" -eq 3 ]] || fail "official repositories do not use the canonical Arch mirrorlist"
  [[ -f "$APPLY_ROOT/state/install-state.json" ]] || fail "completion state marker was not written"
  [[ "$(cut -d: -f7 "$APPLY_ROOT/passwd")" == /usr/bin/zsh ]] || fail "the invoking desktop user's login shell was not set to Zsh"
  grep -Fq -- '--shell /usr/bin/zsh cronos-install-test-user' "$APPLY_ROOT/usermod.log" || fail "the Zsh login shell helper did not target the invoking desktop user"
  [[ "$(stat -c %a "$APPLY_ROOT/state/install-state.json")" == 644 ]] || fail "install marker permissions are not 0644"
  backup_count="$(find "$APPLY_ROOT/etc" -maxdepth 1 -name 'pacman.conf.cronos-backup.*' | wc -l)"
  [[ "$backup_count" -eq 1 ]] || fail "pacman.conf backup was not retained"
  backup_file="$(find "$APPLY_ROOT/etc" -maxdepth 1 -name 'pacman.conf.cronos-backup.*' -print -quit)"
  [[ "$(stat -c %a "$backup_file")" == 600 ]] || fail "pacman.conf backup is not private"
  pass "approved apply enables official multilib, installs the full package set and records completion"

  # A fresh minimal Arch host has no Python before its package bootstrap.
  PYTHON_BOOTSTRAP_ROOT="$(make_fixture python-bootstrap)"
  PYTHON_MISSING="$BIN/python-bootstrap-runtime"
  rm -f -- "$PYTHON_MISSING"
  if ! unshare --user --map-root-user -- env \
      PATH="$BIN:$PATH" \
      MOCK_PACMAN_LOG="$PYTHON_BOOTSTRAP_ROOT/pacman.log" \
      MOCK_PYTHON_BOOTSTRAP=1 \
      MOCK_PYTHON_BIN="$PYTHON_MISSING" \
      SUDO_USER="$MOCK_USER" \
      MOCK_USER="$MOCK_USER" \
      MOCK_PASSWD="$PYTHON_BOOTSTRAP_ROOT/passwd" \
      MOCK_USERMOD_LOG="$PYTHON_BOOTSTRAP_ROOT/usermod.log" \
      CRONOS_LOGIN_SHELL_TEST_MODE=1 \
      CRONOS_LOGIN_SHELL_USER="$MOCK_USER" \
      CRONOS_LOGIN_SHELL_GETENT="$BIN/getent" \
      CRONOS_LOGIN_SHELL_USERMOD="$BIN/usermod" \
      CRONOS_LOGIN_SHELLS_FILE="$PYTHON_BOOTSTRAP_ROOT/shells" \
      CRONOS_LOGIN_SHELL_LOCK="$PYTHON_BOOTSTRAP_ROOT/state/login-shell.lock" \
      MOCK_FRESH_LOG="$PYTHON_BOOTSTRAP_ROOT/fresh.log" \
      CRONOS_INSTALL_TEST_MODE=1 \
      CRONOS_INSTALL_PACMAN="$BIN/pacman" \
      CRONOS_INSTALL_PACMAN_CONF="$BIN/pacman-conf" \
      CRONOS_INSTALL_FINDMNT="$BIN/findmnt" \
      CRONOS_INSTALL_PYTHON="$PYTHON_MISSING" \
      CRONOS_INSTALL_FRESH_CHECK_SCRIPT="$FRESH" \
      CRONOS_INSTALL_PACMAN_CONF_FILE="$PYTHON_BOOTSTRAP_ROOT/etc/pacman.conf" \
      CRONOS_INSTALL_STATE_DIR="$PYTHON_BOOTSTRAP_ROOT/state" \
      CRONOS_INSTALL_STATE_FILE="$PYTHON_BOOTSTRAP_ROOT/state/install-state.json" \
      CRONOS_INSTALL_LOCK_FILE="$PYTHON_BOOTSTRAP_ROOT/state/install.lock" \
      CRONOS_INSTALL_DB_LOCK="$PYTHON_BOOTSTRAP_ROOT/state/pacman.db.lck" \
      CRONOS_INSTALL_SYSFS_ROOT="$SYSFS" \
      bash "$SCRIPT" --apply --yes > "$TMP/python-bootstrap.log"; then
    fail "Python prerequisite bootstrap failed in the isolated namespace"
  fi
  [[ -x "$PYTHON_MISSING" ]] || fail "the Python prerequisite transaction did not produce the runtime"
  first_sync="$(grep -n '^pacman --sync' "$PYTHON_BOOTSTRAP_ROOT/pacman.log" | head -n 1 | cut -d: -f2-)"
  [[ "$first_sync" == "pacman --sync --refresh --sysupgrade --needed python" ]] ||
    fail "Python was not installed through a full Syu prerequisite transaction"
  sync_count="$(grep -c '^pacman --sync' "$PYTHON_BOOTSTRAP_ROOT/pacman.log")"
  [[ "$sync_count" -eq 2 ]] || fail "Python bootstrap and native package transaction were not both run"
  [[ -f "$PYTHON_BOOTSTRAP_ROOT/state/install-state.json" ]] ||
    fail "the Python-bootstrap path did not write the completion marker"
  pass "minimal Arch bootstraps Python via a full Syu transaction before Python-backed install helpers"

  # A repeat transaction is allowed only with a valid Cronos marker and must
  # not change the already-enabled multilib configuration.
  before="$(sha256sum "$APPLY_ROOT/etc/pacman.conf" | awk '{print $1}')"
  before_marker="$(sha256sum "$APPLY_ROOT/state/install-state.json" | awk '{print $1}')"
  before_shell="$(sha256sum "$APPLY_ROOT/passwd" | awk '{print $1}')"
  before_usermod_log="$(sha256sum "$APPLY_ROOT/usermod.log" | awk '{print $1}')"
  unshare --user --map-root-user -- env \
    PATH="$BIN:$PATH" \
    MOCK_PACMAN_LOG="$APPLY_ROOT/repeat.log" \
    SUDO_USER="$MOCK_USER" \
    MOCK_USER="$MOCK_USER" \
    MOCK_PASSWD="$APPLY_ROOT/passwd" \
    MOCK_USERMOD_LOG="$APPLY_ROOT/usermod.log" \
    CRONOS_LOGIN_SHELL_TEST_MODE=1 \
    CRONOS_LOGIN_SHELL_USER="$MOCK_USER" \
    CRONOS_LOGIN_SHELL_GETENT="$BIN/getent" \
    CRONOS_LOGIN_SHELL_USERMOD="$BIN/usermod" \
    CRONOS_LOGIN_SHELLS_FILE="$APPLY_ROOT/shells" \
    CRONOS_LOGIN_SHELL_LOCK="$APPLY_ROOT/state/login-shell-repeat.lock" \
    MOCK_FRESH_LOG="$APPLY_ROOT/repeat-fresh.log" \
    CRONOS_INSTALL_TEST_MODE=1 \
    CRONOS_INSTALL_PACMAN="$BIN/pacman" \
    CRONOS_INSTALL_PACMAN_CONF="$BIN/pacman-conf" \
    CRONOS_INSTALL_FINDMNT="$BIN/findmnt" \
    CRONOS_INSTALL_PYTHON="$(command -v python3)" \
    CRONOS_INSTALL_FRESH_CHECK_SCRIPT="$FRESH" \
    CRONOS_INSTALL_PACMAN_CONF_FILE="$APPLY_ROOT/etc/pacman.conf" \
    CRONOS_INSTALL_STATE_DIR="$APPLY_ROOT/state" \
    CRONOS_INSTALL_STATE_FILE="$APPLY_ROOT/state/install-state.json" \
    CRONOS_INSTALL_LOCK_FILE="$APPLY_ROOT/state/repeat.lock" \
    CRONOS_INSTALL_DB_LOCK="$APPLY_ROOT/state/pacman.db.lck" \
    CRONOS_INSTALL_SYSFS_ROOT="$SYSFS" \
    bash "$SCRIPT" --apply --yes > "$TMP/repeat.log"
  [[ "$before" == "$(sha256sum "$APPLY_ROOT/etc/pacman.conf" | awk '{print $1}')" ]] || fail "repeat installation rewrote pacman.conf"
  [[ -f "$APPLY_ROOT/state/install-state.json" ]] || fail "repeat installation removed its state marker"
  [[ "$(stat -c %a "$APPLY_ROOT/state/install-state.json")" == 644 ]] || fail "repeat installation changed marker permissions"
  after_marker="$(sha256sum "$APPLY_ROOT/state/install-state.json" | awk '{print $1}')"
  [[ "$before_marker" == "$after_marker" ]] || fail "repeat installation changed the completion marker"
  [[ "$before_shell" == "$(sha256sum "$APPLY_ROOT/passwd" | awk '{print $1}')" ]] || fail "repeat installation changed the login shell"
  [[ "$before_usermod_log" == "$(sha256sum "$APPLY_ROOT/usermod.log" | awk '{print $1}')" ]] || fail "repeat installation rewrote the login shell"
  grep -Fq 'Existing completed Cronos install-state marker preserved' "$TMP/repeat.log" || fail "repeat install did not report marker preservation"
  pass "repeat package installation preserves the existing completion marker and multilib config"

  # A failed package transaction does not create a success marker and keeps
  # the official multilib configuration needed by any partially installed 32-bit packages.
  FAILED_ROOT="$(make_fixture failed-package)"
  if MOCK_PACMAN_INSTALL_FAIL=1 unshare --user --map-root-user -- env \
    PATH="$BIN:$PATH" \
    MOCK_PACMAN_LOG="$FAILED_ROOT/pacman.log" \
    SUDO_USER="$MOCK_USER" \
    MOCK_USER="$MOCK_USER" \
    MOCK_PASSWD="$FAILED_ROOT/passwd" \
    MOCK_USERMOD_LOG="$FAILED_ROOT/usermod.log" \
    CRONOS_LOGIN_SHELL_TEST_MODE=1 \
    CRONOS_LOGIN_SHELL_USER="$MOCK_USER" \
    CRONOS_LOGIN_SHELL_GETENT="$BIN/getent" \
    CRONOS_LOGIN_SHELL_USERMOD="$BIN/usermod" \
    CRONOS_LOGIN_SHELLS_FILE="$FAILED_ROOT/shells" \
    CRONOS_LOGIN_SHELL_LOCK="$FAILED_ROOT/state/login-shell.lock" \
    MOCK_FRESH_LOG="$FAILED_ROOT/fresh.log" \
    MOCK_PACMAN_INSTALL_FAIL=1 \
    CRONOS_INSTALL_TEST_MODE=1 \
    CRONOS_INSTALL_PACMAN="$BIN/pacman" \
    CRONOS_INSTALL_PACMAN_CONF="$BIN/pacman-conf" \
    CRONOS_INSTALL_FINDMNT="$BIN/findmnt" \
    CRONOS_INSTALL_PYTHON="$(command -v python3)" \
    CRONOS_INSTALL_FRESH_CHECK_SCRIPT="$FRESH" \
    CRONOS_INSTALL_PACMAN_CONF_FILE="$FAILED_ROOT/etc/pacman.conf" \
    CRONOS_INSTALL_STATE_DIR="$FAILED_ROOT/state" \
    CRONOS_INSTALL_STATE_FILE="$FAILED_ROOT/state/install-state.json" \
    CRONOS_INSTALL_LOCK_FILE="$FAILED_ROOT/state/install.lock" \
    CRONOS_INSTALL_DB_LOCK="$FAILED_ROOT/state/pacman.db.lck" \
    CRONOS_INSTALL_SYSFS_ROOT="$SYSFS" \
    bash "$SCRIPT" --apply --yes > "$TMP/package-failed.log" 2>&1; then
    fail "failed pacman transaction unexpectedly succeeded"
  fi
  [[ ! -e "$FAILED_ROOT/state/install-state.json" ]] || fail "failed transaction wrote a completion marker"
  [[ ! -s "$FAILED_ROOT/usermod.log" ]] || fail "failed package transaction changed the desktop user's login shell"
  grep -Eq '^\[multilib\]$' "$FAILED_ROOT/etc/pacman.conf" || fail "failed transaction rolled back required multilib support"
  pass "failed package transaction does not claim completion and preserves official multilib"

else
  printf 'SKIP: unprivileged user namespaces are unavailable; package apply remains a fresh-install acceptance gate.\n'
fi

printf '\nPackage installer tests: PASS\n'
