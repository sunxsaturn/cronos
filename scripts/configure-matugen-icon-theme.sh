#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

fail() { printf 'cronos Matugen icon setup: ERROR: %s\n' "$*" >&2; exit 1; }
say() { printf 'cronos Matugen icon setup: %s\n' "$*"; }

[[ "$EUID" -ne 0 ]] || fail "run as the desktop user, not root."
[[ -n "${HOME:-}" && -d "$HOME" ]] || fail "HOME must exist."
for command_name in realpath python3 install mkdir chmod flock cmp bash; do
  command -v "$command_name" >/dev/null 2>&1 || fail "required command '$command_name' is missing."
done

ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
HOME_REAL="$(realpath -e -- "$HOME")"
CONFIG_BASE="${XDG_CONFIG_HOME:-$HOME_REAL/.config}"
STATE_BASE="${XDG_STATE_HOME:-$HOME_REAL/.local/state}"
CONFIG_REAL="$(realpath -m -- "$CONFIG_BASE")"
STATE_REAL="$(realpath -m -- "$STATE_BASE")"
case "$CONFIG_REAL/" in "$HOME_REAL/"*) ;; *) fail "XDG_CONFIG_HOME resolves outside HOME and was refused." ;; esac
case "$STATE_REAL/" in "$HOME_REAL/"*) ;; *) fail "XDG_STATE_HOME resolves outside HOME and was refused." ;; esac

MATUGEN_DIR="$CONFIG_REAL/matugen"
TEMPLATE_DIR="$MATUGEN_DIR/templates"
MATUGEN_CONFIG="$MATUGEN_DIR/config.toml"
TEMPLATE_SOURCE="$ROOT/config/matugen/templates/cronos-icon-palette.json"
TEMPLATE_TARGET="$TEMPLATE_DIR/cronos-icon-palette.json"
GENERATOR_SOURCE="$ROOT/scripts/generate-papirus-overlay.sh"
GENERATOR_TARGET="$HOME_REAL/.local/libexec/cronos/generate-papirus-overlay.sh"
CURSOR_GENERATOR_SOURCE="$ROOT/scripts/generate-cronos-cursor.sh"
CURSOR_GENERATOR_TARGET="$HOME_REAL/.local/libexec/cronos/generate-cronos-cursor.sh"
STATE_ROOT="$(realpath -m -- "$STATE_REAL/cronos")"

[[ ! -L "$MATUGEN_CONFIG" ]] || fail "the existing Matugen config is a symlink; it was preserved."

assert_home_path() {
  local path="$1" resolved
  resolved="$(realpath -m -- "$path")"
  case "$resolved/" in "$HOME_REAL/"*) ;; *) fail "path resolves outside HOME and was refused: $path" ;; esac
}
assert_home_path "$MATUGEN_DIR"
assert_home_path "$TEMPLATE_DIR"
assert_home_path "$MATUGEN_CONFIG"
assert_home_path "$TEMPLATE_TARGET"
assert_home_path "$GENERATOR_TARGET"
assert_home_path "$CURSOR_GENERATOR_TARGET"
assert_home_path "$STATE_ROOT"

[[ -f "$TEMPLATE_SOURCE" && ! -L "$TEMPLATE_SOURCE" ]] || fail "the repository Matugen palette template is missing or unsafe."
[[ -f "$GENERATOR_SOURCE" && ! -L "$GENERATOR_SOURCE" ]] || fail "the Papirus overlay generator is missing or unsafe."
[[ -f "$CURSOR_GENERATOR_SOURCE" && ! -L "$CURSOR_GENERATOR_SOURCE" ]] || fail "the dynamic cursor generator is missing or unsafe."

install_managed_file() {
  local source="$1" destination="$2" mode="$3"
  assert_home_path "$destination"
  if [[ -e "$destination" || -L "$destination" ]]; then
    [[ -f "$destination" && ! -L "$destination" ]] || fail "existing managed path is not a regular file; it was preserved: $destination"
    cmp -s -- "$source" "$destination" || fail "existing managed file differs from Cronos content; it was preserved: $destination"
    return 0
  fi
  install -D -m "$mode" -- "$source" "$destination"
}
install_managed_file "$TEMPLATE_SOURCE" "$TEMPLATE_TARGET" 0644
install_managed_file "$GENERATOR_SOURCE" "$GENERATOR_TARGET" 0755

# Upgrade only helpers that are positively identified as Cronos-managed.
# Arbitrary user files, symlinks and files outside HOME are never replaced.
install_managed_helper() {
  local source="$1" destination="$2" mode="$3" marker="$4" temp
  assert_home_path "$destination"
  if [[ -e "$destination" || -L "$destination" ]]; then
    [[ -f "$destination" && ! -L "$destination" ]] || fail "existing helper is not a regular file; it was preserved: $destination"
    cmp -s -- "$source" "$destination" && return 0
    if ! grep -Fq -- "$marker" "$destination" &&
       ! { [[ "$marker" == "cronos-papirus-overlay-v1" ]] && grep -Fq 'cronos Papirus overlay: ERROR' "$destination"; }; then
      fail "existing helper is not recognized as Cronos-managed; it was preserved: $destination"
    fi
    temp="$(mktemp "$(dirname -- "$destination")/.cronos-helper.XXXXXXXX")" ||
      fail "could not create a temporary helper update."
    if ! install -m "$mode" -- "$source" "$temp"; then rm -f -- "$temp"; fail "could not stage helper update: $destination"; fi
    mv -fT -- "$temp" "$destination" || { rm -f -- "$temp"; fail "could not atomically update helper: $destination"; }
    return 0
  fi
  install -D -m "$mode" -- "$source" "$destination"
}
install_managed_helper "$GENERATOR_SOURCE" "$GENERATOR_TARGET" 0755 "cronos-papirus-overlay-v1"
install_managed_helper "$CURSOR_GENERATOR_SOURCE" "$CURSOR_GENERATOR_TARGET" 0755 "CRONOS-MANAGED-HELPER: dynamic-cursor-v1"
[[ ! -L "$MATUGEN_CONFIG" ]] || fail "the existing Matugen config is a symlink; it was preserved."
if [[ -e "$MATUGEN_CONFIG" ]]; then
  [[ -f "$MATUGEN_CONFIG" ]] || fail "the existing Matugen config is not a regular file; it was preserved."
fi

# First-run fallback only. An existing valid overlay keeps its current dynamic
# palette when this setup helper is run again.
bash "$GENERATOR_TARGET" --fallback

mkdir -p -- "$MATUGEN_DIR" "$TEMPLATE_DIR" "$STATE_ROOT"
chmod 700 -- "$STATE_ROOT"
exec {lock_fd}>"$STATE_ROOT/matugen-config.lock"
flock -n "$lock_fd" || fail "another Matugen icon configuration is running."

# Append one named Matugen template without rewriting or replacing any
# pre-existing template. TOML parsing rejects malformed user configuration.
if ! python3 - "$MATUGEN_CONFIG" "$TEMPLATE_TARGET" "$STATE_ROOT/matugen-icon-palette.json" <<'PY'
import json
import os
import shutil
import stat
import sys
import tempfile
import tomllib

config_path, template_path, output_path = sys.argv[1:4]
hook = 'bash "$HOME/.local/libexec/cronos/generate-papirus-overlay.sh" "$' + '{XDG_STATE_HOME:-$HOME/.local/state}/cronos/matugen-icon-palette.json'
expected = {
    "input_path": template_path,
    "output_path": output_path,
    "post_hook": hook,
}

def stop(message):
    print(f"cronos Matugen icon setup: {message}", file=sys.stderr)
    raise SystemExit(1)

try:
    with open(config_path, "r", encoding="utf-8") as stream:
        original = stream.read()
    original_mode = stat.S_IMODE(os.stat(config_path, follow_symlinks=False).st_mode)
except FileNotFoundError:
    original = ""
    original_mode = 0o600
except OSError as exc:
    stop(f"cannot read the existing Matugen config: {exc}")

try:
    parsed = tomllib.loads(original) if original.strip() else {}
except tomllib.TOMLDecodeError as exc:
    stop(f"the existing Matugen TOML is invalid and was preserved: {exc}")

templates = parsed.get("templates", {})
if not isinstance(templates, dict):
    stop("the existing [templates] value is not a TOML table; it was preserved.")
existing = templates.get("cronos-icon-palette")
if existing is not None:
    if existing == expected:
        print("Matugen's Cronos icon template is already configured; no config rewrite was needed.")
        raise SystemExit(0)
    stop("a different [templates.cronos-icon-palette] block already exists; it was preserved.")

block = (
    "\n\n[templates.cronos-icon-palette]\n"
    + "input_path = " + json.dumps(template_path) + "\n"
    + "output_path = " + json.dumps(output_path) + "\n"
    + "post_hook = " + json.dumps(hook) + "\n"
)
updated = original.rstrip() + block
try:
    tomllib.loads(updated)
except tomllib.TOMLDecodeError as exc:
    stop(f"the new Matugen template block did not validate: {exc}")

parent = os.path.dirname(config_path)
os.makedirs(parent, mode=0o700, exist_ok=True)
backup_path = None
temporary = None
try:
    if original:
        descriptor, backup_path = tempfile.mkstemp(
            prefix="matugen-config-backup-",
            suffix=".toml",
            dir=os.path.dirname(output_path),
        )
        os.close(descriptor)
        shutil.copy2(config_path, backup_path)
        os.chmod(backup_path, 0o600)
    descriptor, temporary = tempfile.mkstemp(prefix=".config.toml.cronos.", dir=parent)
    with os.fdopen(descriptor, "w", encoding="utf-8") as stream:
        stream.write(updated)
        stream.write("\n")
        stream.flush()
        os.fsync(stream.fileno())
    os.chmod(temporary, original_mode)
    os.replace(temporary, config_path)
    temporary = None
except OSError as exc:
    stop(f"could not safely append the Matugen template: {exc}")
finally:
    if temporary and os.path.exists(temporary):
        os.unlink(temporary)

print("Added the Cronos icon palette template to Matugen's existing configuration.")
if original:
    print(f"Previous config preserved at: {backup_path}")
PY
then
  fail "Matugen configuration was not changed."
fi

say "Papirus-Dark overlay is ready as Cronos-Papirus-Dark."
say "DMS/Matugen will refresh its folder accent after wallpaper changes."
