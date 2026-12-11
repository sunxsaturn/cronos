#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/scripts/deploy-user-config.sh"
SOURCE="$ROOT/config/zsh/.zshrc"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cronos-zsh-startup-test.XXXXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT

fail() { printf 'Zsh startup deployment test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

[[ "$EUID" -ne 0 ]] || fail "run as an unprivileged user."

run_deploy() {
  local home="$1"
  env HOME="$home" XDG_STATE_HOME="$home/.local/state" CRONOS_INSTALLER_APPROVED=1 \
    bash "$SCRIPT" --apply --yes
}

# A missing .zshrc must be populated with the versioned Cronos configuration.
MISSING="$TMP/missing-home"
mkdir -p "$MISSING"
run_deploy "$MISSING" > "$TMP/missing.log" || fail "deployment failed for a new home"
[[ -f "$MISSING/.zshrc" && ! -L "$MISSING/.zshrc" ]] || fail "missing .zshrc was not created as a regular file"
cmp -s "$SOURCE" "$MISSING/.zshrc" || fail "the deployed .zshrc differs from the Cronos source"
[[ "$(stat -c %a "$MISSING/.zshrc")" == 644 ]] || fail ".zshrc permissions are not 0644"
pass "missing .zshrc is installed with the complete Cronos Zsh configuration"

# A repeat deployment must not overwrite a user's non-empty custom config.
printf '\n# user-owned customization\n' >> "$MISSING/.zshrc"
cp "$MISSING/.zshrc" "$TMP/custom-zshrc"
run_deploy "$MISSING" > "$TMP/repeat.log" || fail "repeat deployment failed"
cmp -s "$TMP/custom-zshrc" "$MISSING/.zshrc" || fail "non-empty .zshrc was overwritten"
pass "repeat deployment preserves a non-empty user-owned .zshrc"

# An empty placeholder is backed up before the Cronos default is installed.
EMPTY="$TMP/empty-home"
mkdir -p "$EMPTY"
: > "$EMPTY/.zshrc"
run_deploy "$EMPTY" > "$TMP/empty.log" || fail "empty placeholder deployment failed"
cmp -s "$SOURCE" "$EMPTY/.zshrc" || fail "empty .zshrc placeholder was not populated"
backup="$(find "$EMPTY/.local/state/cronos" -type f -path '*/.zshrc' -print -quit)"
[[ -n "$backup" && -f "$backup" && ! -s "$backup" ]] || fail "empty .zshrc placeholder was not backed up"
pass "empty .zshrc placeholders are backed up before replacement"

# A symlink is always preserved, even when its target is empty.
LINK_HOME="$TMP/link-home"
mkdir -p "$LINK_HOME"
printf 'external config\n' > "$TMP/external-zshrc"
ln -s "$TMP/external-zshrc" "$LINK_HOME/.zshrc"
run_deploy "$LINK_HOME" > "$TMP/link.log" || fail "symlink preservation deployment failed"
[[ -L "$LINK_HOME/.zshrc" ]] || fail "a user .zshrc symlink was replaced"
grep -Fqx 'external config' "$TMP/external-zshrc" || fail "the symlink target was modified"
pass "user .zshrc symlinks and their targets are preserved"

printf '\nZsh startup deployment tests: PASS\n'
