#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/configure-matugen-icon-theme.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cronos-matugen-icons-test.XXXXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT

fail() { printf 'Matugen icon setup test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }
[[ "$EUID" -ne 0 ]] || fail "run as an unprivileged user."

HOME_DIR="$TMP/home"
CONFIG="$HOME_DIR/.config/matugen/config.toml"
STATE="$HOME_DIR/.local/state"
DATA="$HOME_DIR/.local/share"

mkdir -p "$(dirname "$CONFIG")" "$STATE/cronos"
mkdir -p "$TMP/bin"
cat > "$TMP/bin/hyprcursor-util" <<'STUB'
#!/usr/bin/env bash
set -Eeuo pipefail
source_dir=""
output_dir=""
while (($#)); do
  case "$1" in --create) source_dir="$2"; shift 2 ;; --output) output_dir="$2"; shift 2 ;; *) shift ;; esac
done
mkdir -p "$output_dir/theme_Cronos-Dynamic-Cursor"
cp -a "$source_dir/manifest.hl" "$output_dir/theme_Cronos-Dynamic-Cursor/"
cp -a "$source_dir/hyprcursors" "$output_dir/theme_Cronos-Dynamic-Cursor/"
STUB
cat > "$TMP/bin/rsvg-convert" <<'STUB'
#!/usr/bin/env bash
set -Eeuo pipefail
output=""
while (($#)); do case "$1" in --output) output="$2"; shift 2 ;; *) shift ;; esac; done
printf 'mock-png\\n' > "$output"
STUB
cat > "$TMP/bin/xcursorgen" <<'STUB'
#!/usr/bin/env bash
set -Eeuo pipefail
output="${@: -1}"
printf 'mock-xcursor\\n' > "$output"
STUB
chmod 0755 "$TMP/bin/"*

cat > "$CONFIG" <<'TOML'
[config]
version_check = false
verbosity = "info"

[templates.kitty]
input_path = "/tmp/kitty-colors.conf"
output_path = "/tmp/kitty-colors.conf"
TOML
cp "$CONFIG" "$TMP/original-config.toml"

run_setup() {
  HOME="$HOME_DIR" \
  XDG_CONFIG_HOME="$HOME_DIR/.config" \
  XDG_STATE_HOME="$STATE" \
  XDG_DATA_HOME="$DATA" \
  CRONOS_CURSOR_TEST_MODE=1 \
  CRONOS_CURSOR_TEST_PALETTE_PATH="$TMP/sddm-palette.json" \
  PATH="$TMP/bin:$PATH" \
  bash "$SCRIPT" "$@"
}

run_setup > "$TMP/setup.log" || fail "first Matugen icon setup failed"
grep -Fq '[templates.cronos-icon-palette]' "$CONFIG" || fail "Cronos template block was not added"
grep -Fq 'version_check = false' "$CONFIG" || fail "existing Matugen config section was changed"
grep -Fq '[templates.kitty]' "$CONFIG" || fail "existing Kitty template was removed"
[[ -f "$HOME_DIR/.config/matugen/templates/cronos-icon-palette.json" ]] || fail "Matugen template was not installed"
[[ -x "$HOME_DIR/.local/libexec/cronos/generate-papirus-overlay.sh" ]] || fail "Papirus generator was not deployed"
[[ -x "$HOME_DIR/.local/libexec/cronos/generate-cronos-cursor.sh" ]] || fail "dynamic cursor generator was not deployed"
[[ -f "$DATA/icons/Cronos-Dynamic-Cursor/manifest.hl" ]] || fail "Hyprcursor theme was not generated"
[[ -s "$DATA/icons/Cronos-Dynamic-Cursor/cursors/left_ptr" ]] || fail "XCursor pointer asset was not generated"
[[ -s "$TMP/sddm-palette.json" ]] || fail "SDDM palette snapshot was not generated"
[[ -f "$DATA/icons/Cronos-Papirus-Dark/index.theme" ]] || fail "first-run Papirus overlay was not generated"
grep -Fq 'Inherits=Papirus-Dark,hicolor' "$DATA/icons/Cronos-Papirus-Dark/index.theme" || fail "generated theme does not inherit Papirus-Dark"

python3 - "$CONFIG" "$STATE" "$HOME_DIR/.config/matugen/templates/cronos-icon-palette.json" <<'PY'
import os, sys, tomllib
config, state, template = sys.argv[1:4]
with open(config, "rb") as stream:
    value = tomllib.load(stream)
entry = value["templates"]["cronos-icon-palette"]
assert entry["input_path"] == template
assert entry["output_path"] == os.path.join(state, "cronos", "matugen-icon-palette.json")
assert "generate-papirus-overlay.sh" in entry["post_hook"]
assert "matugen-icon-palette.json" in entry["post_hook"]
assert entry["post_hook"].endswith('matugen-icon-palette.json"')
import subprocess
subprocess.run(["bash", "-n", "-c", entry["post_hook"]], check=True)
PY
pass "existing Matugen templates are preserved and Cronos registers a wallpaper palette post-hook"

backup_files=("$STATE"/cronos/matugen-config-backup-*.toml)
[[ -f "${backup_files[0]}" ]] || fail "existing Matugen config backup was not created"
cmp -s "$TMP/original-config.toml" "${backup_files[0]}" || fail "backup does not contain the original Matugen config"
[[ "$(stat -c %a "${backup_files[0]}")" == 600 ]] || fail "Matugen config backup permissions are not private"
pass "the original Matugen config is backed up with mode 0600"

# Previously deployed Cronos helpers must be upgraded atomically, while
# unmanaged helpers remain protected by the marker checks.
PAPIRUS_HELPER="$HOME_DIR/.local/libexec/cronos/generate-papirus-overlay.sh"
CURSOR_HELPER="$HOME_DIR/.local/libexec/cronos/generate-cronos-cursor.sh"
printf '%s\\n' '#!/usr/bin/env bash' '# cronos-papirus-overlay-v1: previous managed revision' > "$PAPIRUS_HELPER"
printf '%s\\n' '#!/usr/bin/env bash' '# CRONOS-MANAGED-HELPER: dynamic-cursor-v1 previous revision' > "$CURSOR_HELPER"
chmod 0755 "$PAPIRUS_HELPER" "$CURSOR_HELPER"
run_setup > "$TMP/upgrade.log" || fail "managed helper upgrade failed"
cmp -s "$ROOT/scripts/generate-papirus-overlay.sh" "$PAPIRUS_HELPER" || fail "managed Papirus helper was not upgraded"
cmp -s "$ROOT/scripts/generate-cronos-cursor.sh" "$CURSOR_HELPER" || fail "managed cursor helper was not upgraded"
pass "previously deployed Cronos-managed helpers are upgraded to the current revision"

before="$(sha256sum "$CONFIG" | awk '{print $1}')"
count_before="$(find "$STATE/cronos" -maxdepth 1 -name 'matugen-config-backup-*.toml' | wc -l)"
run_setup > "$TMP/repeat.log" || fail "idempotent Matugen setup rerun failed"
after="$(sha256sum "$CONFIG" | awk '{print $1}')"
count_after="$(find "$STATE/cronos" -maxdepth 1 -name 'matugen-config-backup-*.toml' | wc -l)"
[[ "$before" == "$after" ]] || fail "Matugen config changed on idempotent rerun"
[[ "$count_before" == "$count_after" ]] || fail "idempotent rerun created another backup"
pass "repeat setup is idempotent and does not rewrite Matugen config or add backups"

# An existing conflicting named template is not silently replaced.
CONFLICT_HOME="$TMP/conflict-home"
mkdir -p "$CONFLICT_HOME/.config/matugen"
cat > "$CONFLICT_HOME/.config/matugen/config.toml" <<'TOML'
[templates.cronos-icon-palette]
input_path = "/user/owned/template.json"
output_path = "/user/owned/output.json"
post_hook = "user-owned-command"
TOML
cp "$CONFLICT_HOME/.config/matugen/config.toml" "$TMP/conflict-original.toml"
if HOME="$CONFLICT_HOME" \
   XDG_CONFIG_HOME="$CONFLICT_HOME/.config" \
   XDG_STATE_HOME="$CONFLICT_HOME/.local/state" \
   XDG_DATA_HOME="$CONFLICT_HOME/.local/share" \
   bash "$SCRIPT" > "$TMP/conflict.log" 2>&1; then
  fail "a conflicting user Matugen template was accepted"
fi
grep -Fq 'different [templates.cronos-icon-palette] block' "$TMP/conflict.log" || fail "Matugen template collision was not reported"
cmp -s "$TMP/conflict-original.toml" "$CONFLICT_HOME/.config/matugen/config.toml" || fail "conflicting Matugen config was changed"
pass "user-defined conflicting Matugen template is preserved and causes a safe stop"

# Symlinked Matugen configuration is rejected without following it.
LINK_HOME="$TMP/link-home"
OUTSIDE="$TMP/outside-matugen.toml"
mkdir -p "$LINK_HOME/.config/matugen"
printf '[config]\nversion_check = false\n' > "$OUTSIDE"
ln -s "$OUTSIDE" "$LINK_HOME/.config/matugen/config.toml"
if HOME="$LINK_HOME" \
   XDG_CONFIG_HOME="$LINK_HOME/.config" \
   XDG_STATE_HOME="$LINK_HOME/.local/state" \
   XDG_DATA_HOME="$LINK_HOME/.local/share" \
   bash "$SCRIPT" > "$TMP/symlink.log" 2>&1; then
  fail "symlinked Matugen configuration was accepted"
fi
grep -Fq 'Matugen config is a symlink' "$TMP/symlink.log" || fail "symlinked config rejection was not reported"
grep -Fq 'version_check' "$OUTSIDE" || fail "external Matugen config was changed"
pass "symlinked Matugen config and external target are preserved"

printf '\nMatugen icon setup tests: PASS\n'
