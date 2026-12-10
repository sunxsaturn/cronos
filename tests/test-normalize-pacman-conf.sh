#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/scripts/normalize-pacman-conf.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cronos-pacman-normalizer-test.XXXXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT
fail() { printf 'Pacman normalizer test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }
[[ "$EUID" -ne 0 ]] || fail "run as an unprivileged user."
BIN="$TMP/bin"
ROOT_DIR="$TMP/root"
mkdir -p "$BIN" "$ROOT_DIR/etc"
cat > "$BIN/pacman-conf" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ "$1" == --config && -f "$2" ]] || exit 91
awk '
/^[[:space:]]*\[[^]]+\]/ {
  name = $0
  sub(/^[[:space:]]*\[/, "", name)
  sub(/\].*$/, "", name)
  if (name != "options") print name
}' "$2"
MOCK
chmod +x "$BIN/pacman-conf"
cat > "$ROOT_DIR/etc/pacman.conf" <<'PACMAN'
[options]
Architecture = auto
Include = /etc/pacman.d/third-party-options.conf

[core]
Server = https://mirror.example.invalid/custom/$repo/os/$arch
Include = /etc/pacman.d/custom-core.conf
SigLevel = PackageRequired

[extra]
Include = /etc/pacman.d/mirrorlist

[chaotic-aur]
Server = https://mirror.example.invalid/chaotic/$repo/os/$arch
PACMAN
ORIGINAL="$(sha256sum "$ROOT_DIR/etc/pacman.conf" | awk '{print $1}')"
dry_run="$(PATH="$BIN:$PATH" CRONOS_PACMAN_CONF_BIN="$BIN/pacman-conf" CRONOS_PACMAN_CONF_FILE="$ROOT_DIR/etc/pacman.conf" bash "$SCRIPT" --dry-run)"
grep -Fq 'Repositories that will be disabled: chaotic-aur' <<< "$dry_run" ||
  fail "dry-run did not identify the unsupported repository"
[[ "$(sha256sum "$ROOT_DIR/etc/pacman.conf" | awk '{print $1}')" == "$ORIGINAL" ]] ||
  fail "dry-run modified pacman.conf"
pass "dry-run identifies unsupported repositories and remains read-only"
if command -v unshare >/dev/null 2>&1 && unshare --user --map-root-user true >/dev/null 2>&1; then
  if ! unshare --user --map-root-user -- env \
    PATH="$BIN:$PATH" \
    CRONOS_PACMAN_NORMALIZE_TEST_MODE=1 \
    CRONOS_PACMAN_CONF_BIN="$BIN/pacman-conf" \
    CRONOS_PACMAN_CONF_FILE="$ROOT_DIR/etc/pacman.conf" \
    bash "$SCRIPT" --apply --yes > "$TMP/apply.log"; then
    fail "approved normalizer apply failed in user namespace"
  fi
  grep -Fq 'Disabled every unsupported repository' "$TMP/apply.log" ||
    fail "normalizer did not report the repository change"
  grep -Fq 'Architecture = auto' "$ROOT_DIR/etc/pacman.conf" ||
    fail "the global pacman options were not preserved"
  grep -Fqx 'SigLevel = Required DatabaseOptional' "$ROOT_DIR/etc/pacman.conf" ||
    fail "the official package signature policy was not enforced"
  grep -Fq 'cronos-disabled-security-override' "$ROOT_DIR/etc/pacman.conf" ||
    fail "the previous signature override was not preserved as an explanatory comment"
  ! grep -Eq '^\[chaotic-aur\]' "$ROOT_DIR/etc/pacman.conf" ||
    fail "the unsupported repository remains active"
  grep -Fq '[cronos-disabled]' "$ROOT_DIR/etc/pacman.conf" ||
    fail "the old unsupported repository was not retained as comments"
  if ! awk '
    /^[[:space:]]*#/ { next }
    /^[[:space:]]*Server[[:space:]]*=/ { bad = 1 }
    /^[[:space:]]*Include[[:space:]]*=/ && $0 != "Include = /etc/pacman.d/mirrorlist" { bad = 1 }
    END { exit bad ? 1 : 0 }
  ' "$ROOT_DIR/etc/pacman.conf"; then
    fail "a custom active repository source directive remains"
  fi
  [[ "$(grep -c '^Include = /etc/pacman.d/mirrorlist$' "$ROOT_DIR/etc/pacman.conf")" -eq 3 ]] ||
    fail "the official repositories do not use the standard Arch mirrorlist"
  backup="$(sed -n 's/^Original pacman.conf backup: //p' "$TMP/apply.log" | tail -n1)"
  [[ -f "$backup" ]] || fail "original pacman.conf backup is missing"
  [[ "$(stat -c %a "$backup")" == 600 ]] || fail "original config backup is not mode 0600"
  [[ "$(sha256sum "$backup" | awk '{print $1}')" == "$ORIGINAL" ]] ||
    fail "original pacman.conf backup does not match the exact pre-change file"
  normalized_hash="$(sha256sum "$ROOT_DIR/etc/pacman.conf" | awk '{print $1}')"
  if ! unshare --user --map-root-user -- env \\
    PATH="$BIN:$PATH" \\
    CRONOS_PACMAN_NORMALIZE_TEST_MODE=1 \\
    CRONOS_PACMAN_CONF_BIN="$BIN/pacman-conf" \\
    CRONOS_PACMAN_CONF_FILE="$ROOT_DIR/etc/pacman.conf" \\
    bash "$SCRIPT" --apply --yes > "$TMP/reapply.log"; then
    fail "second normalization pass failed"
  fi
  grep -Fq 'already uses only the canonical official repositories' "$TMP/reapply.log" ||
    fail "second normalization pass was not recognized as a no-op"
  [[ "$(sha256sum "$ROOT_DIR/etc/pacman.conf" | awk '{print $1}')" == "$normalized_hash" ]] ||
    fail "second normalization pass rewrote pacman.conf"
  [[ "$(find "$ROOT_DIR/etc" -maxdepth 1 -name 'pacman.conf.cronos-backup.*' | wc -l)" -eq 1 ]] ||
    fail "second normalization pass created another backup"
  pass "approved apply disables non-approved repositories, canonicalizes official sources, preserves an exact backup and is idempotent"
else
  printf 'SKIP: user namespaces are unavailable; apply-path coverage is exercised by the package transaction test.\n'
fi
