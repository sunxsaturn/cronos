#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

fail() { printf 'cronos user-session repair: ERROR: %s\n' "$*" >&2; exit 1; }
say() { printf 'cronos user-session repair: %s\n' "$*"; }

[[ "$#" -eq 2 && "$1" == "--apply" && "$2" == "--yes" ]] ||
  fail "invoke only through the verified Cronos installer with --apply --yes."
[[ -v CRONOS_INSTALLER_APPROVED && "$CRONOS_INSTALLER_APPROVED" == "1" ]] ||
  fail "this repair requires the top-level installer's approval."
[[ "$EUID" -ne 0 ]] || fail "run as the desktop user, not root."
[[ -v HOME && -n "$HOME" && -d "$HOME" && ! -L "$HOME" ]] || fail "HOME is missing or unsafe."

for command_name in realpath stat install mkdir chmod mktemp cp mv rm cmp flock python3 systemctl grep; do
  command -v "$command_name" >/dev/null 2>&1 || fail "required command '$command_name' is missing."
done

ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
HOME_REAL="$(realpath -e -- "$HOME")"
[[ "$(stat -c %u -- "$HOME_REAL")" == "$(id -u)" ]] || fail "HOME is not owned by the current user."
CONFIG_BASE="$HOME_REAL/.config"
if [[ -v XDG_CONFIG_HOME && -n "$XDG_CONFIG_HOME" ]]; then CONFIG_BASE="$XDG_CONFIG_HOME"; fi
STATE_BASE="$HOME_REAL/.local/state"
if [[ -v XDG_STATE_HOME && -n "$XDG_STATE_HOME" ]]; then STATE_BASE="$XDG_STATE_HOME"; fi
CONFIG_REAL="$(realpath -m -- "$CONFIG_BASE")"
STATE_REAL="$(realpath -m -- "$STATE_BASE")"
case "$CONFIG_REAL/" in "$HOME_REAL/"*) ;; *) fail "XDG_CONFIG_HOME resolves outside HOME." ;; esac
case "$STATE_REAL/" in "$HOME_REAL/"*) ;; *) fail "XDG_STATE_HOME resolves outside HOME." ;; esac
STATE_ROOT="$STATE_REAL/cronos"
[[ ! -L "$STATE_ROOT" ]] || fail "Cronos state directory is a symlink; it was preserved."
mkdir -p -- "$STATE_ROOT"
chmod 700 -- "$STATE_ROOT"
BACKUP_ROOT="$STATE_ROOT/session-repair-backups"
[[ ! -L "$BACKUP_ROOT" ]] || fail "session repair backup directory is a symlink; it was preserved."
mkdir -p -- "$BACKUP_ROOT"
chmod 700 -- "$BACKUP_ROOT"
exec {lock_fd}>"$STATE_ROOT/session-repair.lock"
flock -n "$lock_fd" || fail "another user-session repair is running."

BACKUP_DIR=""
backup_file() {
  local source="$1" name
  if [[ -z "$BACKUP_DIR" ]]; then
    BACKUP_DIR="$(mktemp -d "$BACKUP_ROOT/repair-XXXXXXXX")" ||
      fail "could not create a private backup directory."
    chmod 700 -- "$BACKUP_DIR"
  fi
  name="$(basename -- "$source")"
  cp -p -- "$source" "$BACKUP_DIR/$name"
  say "Backed up $source to $BACKUP_DIR/$name"
}
replace_file() {
  local source="$1" destination="$2" mode="$3" temporary parent
  parent="$(dirname -- "$destination")"
  mkdir -p -- "$parent"
  temporary="$(mktemp "$parent/.cronos-repair.XXXXXXXX")" ||
    fail "could not stage $destination."
  if ! install -m "$mode" -- "$source" "$temporary"; then
    rm -f -- "$temporary"
    fail "could not stage trusted source for $destination."
  fi
  if ! mv -fT -- "$temporary" "$destination"; then
    rm -f -- "$temporary"
    fail "could not atomically replace $destination."
  fi
}

# Repair the old Cronos Thunar helper only when it contains the unsupported
# xfconf-query --get invocation observed in this machine's first-login journal.
THUNAR_SOURCE="$ROOT/scripts/configure-thunar.sh"
THUNAR_DEST="$HOME_REAL/.local/libexec/cronos/configure-thunar.sh"
[[ -f "$THUNAR_SOURCE" && ! -L "$THUNAR_SOURCE" ]] || fail "trusted Thunar source is missing."
thunar_parent="$(realpath -m -- "$(dirname -- "$THUNAR_DEST")")"
case "$thunar_parent/" in "$HOME_REAL/"*) ;; *) fail "Thunar helper destination escapes HOME." ;; esac
if [[ ! -e "$THUNAR_DEST" && ! -L "$THUNAR_DEST" ]]; then
  replace_file "$THUNAR_SOURCE" "$THUNAR_DEST" 0755
  say "Installed the current Thunar Xfconf helper."
elif [[ -L "$THUNAR_DEST" || ! -f "$THUNAR_DEST" ]]; then
  fail "the installed Thunar helper is not a regular file; it was preserved."
elif [[ "$(stat -c %u -- "$THUNAR_DEST")" != "$(id -u)" || "$(stat -c %h -- "$THUNAR_DEST")" != 1 ]]; then
  fail "the installed Thunar helper is not user-owned and single-linked; it was preserved."
elif cmp -s -- "$THUNAR_SOURCE" "$THUNAR_DEST"; then
  say "Thunar helper is already current."
elif grep -Fq 'cronos Thunar' "$THUNAR_DEST" &&
     grep -Eq '(\$XFCONF_BIN|xfconf-query)[^[:cntrl:]]*--get([[:space:]]|$)' "$THUNAR_DEST"; then
  backup_file "$THUNAR_DEST"
  mode="$(stat -c %a -- "$THUNAR_DEST")"
  replace_file "$THUNAR_SOURCE" "$THUNAR_DEST" "$mode"
  say "Replaced the obsolete Cronos Thunar helper; xfconf-query now uses supported read syntax."
else
  fail "the Thunar helper differs from the trusted version but is not the recognized obsolete --get build; it was preserved: $THUNAR_DEST"
fi

# Upgrade a previously deployed Cronos acceptance helper only when it
# is byte-for-byte identical to a known historical repository version, or
# matches the narrowly identified obsolete Xfconf --get build. The exact
# hashes establish project provenance; modified or personal helpers remain
# untouched. Every accepted replacement is backed up first.
ACCEPT_SOURCE="$ROOT/scripts/accept-cronos.sh"
ACCEPT_DEST="$HOME_REAL/.local/bin/cronos-acceptance"
[[ -f "$ACCEPT_SOURCE" && ! -L "$ACCEPT_SOURCE" ]] ||
  fail "the trusted graphical acceptance helper is missing."
accept_parent="$(realpath -m -- "$(dirname -- "$ACCEPT_DEST")")"
case "$accept_parent/" in "$HOME_REAL/"*) ;; *) fail "acceptance helper destination escapes HOME." ;; esac
accept_blob_sha=""
if [[ -f "$ACCEPT_DEST" && ! -L "$ACCEPT_DEST" ]]; then
  accept_blob_sha="$(python3 - "$ACCEPT_DEST" <<'PY'
import hashlib
import pathlib
import sys

data = pathlib.Path(sys.argv[1]).read_bytes()
header = b"blob " + str(len(data)).encode("ascii") + b"\0"
print(hashlib.sha1(header + data).hexdigest())
PY
)" || fail "could not identify the installed acceptance helper safely."
fi
if [[ ! -e "$ACCEPT_DEST" && ! -L "$ACCEPT_DEST" ]]; then
  replace_file "$ACCEPT_SOURCE" "$ACCEPT_DEST" 0755
  say "Installed the current Cronos graphical acceptance helper."
elif [[ -L "$ACCEPT_DEST" || ! -f "$ACCEPT_DEST" ]]; then
  fail "the installed acceptance helper is not a regular file; it was preserved."
elif [[ "$(stat -c %u -- "$ACCEPT_DEST")" != "$(id -u)" ||
        "$(stat -c %h -- "$ACCEPT_DEST")" != 1 ]]; then
  fail "the installed acceptance helper is not user-owned and single-linked; it was preserved."
elif cmp -s -- "$ACCEPT_SOURCE" "$ACCEPT_DEST"; then
  say "Graphical acceptance helper is already current."
elif case " e3c73db6c771f94bac965ca74cd65af0e1789268 f83c49189ee808a31d97b60576202e6514c6b330 bef72fffe0c7e8bfa07fca3adc745da733a9812c 391bcf1312154e48e348ab803d30a911dd51dc57 ba36279fca05dd89cd411c11c22e4cc0cca54daa 5cd64eeba663196e878306f79576f7231ecff8e2 3e52fcb9f58cb9341fde549418dbb5c8b00e327f 166aae2a44453d8cd42afaa6f2394afac199e784 1cf95dc078a317d61bcf968557f414eeaeba0c3a 9cc77bc8e47430df21f2af38f24a58ba3c4d4c96 a310dbe7381e237778f856bc6b66378dc098e009 991a1d88e4c5078ff6ead17e791424062fcfe56d 860c1fd050c2c92ec6ab82e36f8b018d786f794a 0fb1c631d729d9a366bc66fa337cf36c6b0f200a 577f0714b105f7b1154ebfe5dbac0b6444d1ce89 " in
       *" $accept_blob_sha "*) true ;;
       *) false ;;
     esac; then
  backup_file "$ACCEPT_DEST"
  mode="$(stat -c %a -- "$ACCEPT_DEST")"
  replace_file "$ACCEPT_SOURCE" "$ACCEPT_DEST" "$mode"
  say "Replaced an exact historical Cronos acceptance helper after creating a private backup (Git blob $accept_blob_sha)."
elif grep -Fq 'session_acceptance()' "$ACCEPT_DEST" &&
     grep -Fq 'xfconf-query --channel thunar --property /last-view --get' "$ACCEPT_DEST" &&
     grep -Fq 'xfconf-query --channel thunar-volman --property /automount-drives/enabled --get' "$ACCEPT_DEST" &&
     grep -Fq 'Thunar Xfconf preferences are unavailable.' "$ACCEPT_DEST"; then
  backup_file "$ACCEPT_DEST"
  mode="$(stat -c %a -- "$ACCEPT_DEST")"
  replace_file "$ACCEPT_SOURCE" "$ACCEPT_DEST" "$mode"
  say "Replaced the recognized stale Cronos acceptance helper after creating a private backup."
else
  fail "the installed acceptance helper is not a recognized historical Cronos file (Git blob $accept_blob_sha); it was preserved: $ACCEPT_DEST"
fi

# Upgrade only the obsolete Cronos portions of the DMS binding file. DMS owns
# Super+Return and Super+Q; retain all unrelated personal shortcuts.
MIGRATOR="$ROOT/scripts/migrate-user-bindings.py"
KITTY_RULE_MIGRATOR="$ROOT/scripts/migrate-kitty-window-rule.py"
BINDS_DEST="$CONFIG_REAL/hypr/dms/binds-user.lua"
[[ -f "$MIGRATOR" && ! -L "$MIGRATOR" ]] || fail "the safe binding migrator is missing."
[[ -f "$KITTY_RULE_MIGRATOR" && ! -L "$KITTY_RULE_MIGRATOR" ]] || fail "the Kitty window-rule migrator is missing."
binds_parent="$(realpath -m -- "$(dirname -- "$BINDS_DEST")")"
case "$binds_parent/" in "$HOME_REAL/"*) ;; *) fail "bindings destination escapes HOME." ;; esac
if [[ -L "$BINDS_DEST" || ( -e "$BINDS_DEST" && ! -f "$BINDS_DEST" ) ]]; then
  fail "the user bindings path is not a regular file; it was preserved."
elif [[ -f "$BINDS_DEST" ]]; then
  [[ "$(stat -c %u -- "$BINDS_DEST")" == "$(id -u)" && "$(stat -c %h -- "$BINDS_DEST")" == 1 ]] ||
    fail "the user bindings file is not user-owned and single-linked; it was preserved."
  binds_tmp="$(mktemp "$(dirname -- "$BINDS_DEST")/.binds-user.lua.cronos.XXXXXXXX")" ||
    fail "could not stage the shortcut migration."
  if ! python3 "$MIGRATOR" "$BINDS_DEST" > "$binds_tmp"; then
    rm -f -- "$binds_tmp"
    fail "the safe binding migration could not parse the existing file; it was preserved."
  fi
  binds_rules_tmp="$(mktemp "$(dirname -- "$BINDS_DEST")/.binds-user.lua.cronos-rules.XXXXXXXX")" ||
    { rm -f -- "$binds_tmp"; fail "could not stage the Kitty window-rule migration."; }
  if ! python3 "$KITTY_RULE_MIGRATOR" "$binds_tmp" > "$binds_rules_tmp"; then
    rm -f -- "$binds_tmp" "$binds_rules_tmp"
    fail "the safe Kitty window-rule migration failed; the original user file was preserved."
  fi
  mv -fT -- "$binds_rules_tmp" "$binds_tmp" ||
    { rm -f -- "$binds_tmp" "$binds_rules_tmp"; fail "could not finalize the Kitty window-rule migration."; }
  if ! cmp -s -- "$BINDS_DEST" "$binds_tmp"; then
    backup_file "$BINDS_DEST"
    mode="$(stat -c %a -- "$BINDS_DEST")"
    chmod "$mode" -- "$binds_tmp"
    mv -fT -- "$binds_tmp" "$BINDS_DEST"
    say "Migrated Cronos terminal shortcuts and Kitty tiling rules; unrelated personal bindings were preserved."
  else
    rm -f -- "$binds_tmp"
    say "Cronos user bindings and Kitty window rules are already current."
  fi
else
  say "No pre-existing DMS user bindings file was present; the canonical defaults will be deployed by Cronos."
fi

# Remove the unsupported Dwindle pseudotile property only from the exact
# Cronos-managed 0.57-era layout shipped before this migration. Any layout
# changed through DMS Settings is preserved byte-for-byte.
LAYOUT_SOURCE="$ROOT/config/hypr/dms/layout.lua"
LAYOUT_DEST="$CONFIG_REAL/hypr/dms/layout.lua"
[[ -f "$LAYOUT_SOURCE" && ! -L "$LAYOUT_SOURCE" ]] || fail "trusted DMS layout source is missing."
layout_parent="$(realpath -m -- "$(dirname -- "$LAYOUT_DEST")")"
case "$layout_parent/" in "$HOME_REAL/"*) ;; *) fail "DMS layout destination escapes HOME." ;; esac
if [[ -L "$LAYOUT_DEST" ]]; then
  say "Skipped symlinked DMS layout.lua; it was preserved."
elif [[ -f "$LAYOUT_DEST" ]]; then
  [[ "$(stat -c %u -- "$LAYOUT_DEST")" == "$(id -u)" &&
     "$(stat -c %h -- "$LAYOUT_DEST")" == "1" ]] ||
    fail "the DMS layout file is not user-owned and single-linked; it was preserved."
  layout_blob="$(python3 - "$LAYOUT_DEST" <<'PY'
import hashlib
import pathlib
import sys

data = pathlib.Path(sys.argv[1]).read_bytes()
print(hashlib.sha1(b"blob " + str(len(data)).encode("ascii") + bytes([0]) + data).hexdigest())
PY
)"
  if [[ "$layout_blob" == "095a9299c5b7cb55b4a2443ba446ecacddf31d5b" ]]; then
    layout_mode="$(stat -c %a -- "$LAYOUT_DEST")"
    backup_file "$LAYOUT_DEST"
    replace_file "$LAYOUT_SOURCE" "$LAYOUT_DEST" "$layout_mode"
    say "Removed the obsolete Dwindle pseudotile setting from the exact managed layout; other preferences were unchanged."
  else
    say "Preserved customized DMS layout.lua; only the exact obsolete Cronos default is auto-migrated."
  fi
fi

# Enable focus-follows-mouse once through DMS's own input.lua include.
# A private marker preserves any later choice made in DMS Settings.
FOCUS_MIGRATOR="$ROOT/scripts/migrate-focus-follows-mouse.py"
FOCUS_SOURCE="$ROOT/config/hypr/dms/input.lua"
FOCUS_DEST="$CONFIG_REAL/hypr/dms/input.lua"
FOCUS_MARKER="$STATE_ROOT/focus-follows-mouse-default.done"
[[ -f "$FOCUS_MIGRATOR" && ! -L "$FOCUS_MIGRATOR" &&
   -f "$FOCUS_SOURCE" && ! -L "$FOCUS_SOURCE" ]] ||
  fail "the trusted DMS focus migration source is missing or unsafe."
focus_parent="$(realpath -m -- "$(dirname -- "$FOCUS_DEST")")"
case "$focus_parent/" in "$HOME_REAL/"*) ;; *) fail "DMS input destination escapes HOME." ;; esac
[[ ! -L "$FOCUS_MARKER" ]] || fail "focus preference marker is a symlink; it was preserved."
if [[ -e "$FOCUS_MARKER" ]]; then
  [[ -f "$FOCUS_MARKER" && "$(stat -c %u -- "$FOCUS_MARKER")" == "$(id -u)" &&
     "$(stat -c %h -- "$FOCUS_MARKER")" == "1" ]] ||
    fail "focus preference marker is not a user-owned single-linked file; it was preserved."
  if [[ -f "$FOCUS_DEST" && ! -L "$FOCUS_DEST" ]]; then
    [[ "$(stat -c %u -- "$FOCUS_DEST")" == "$(id -u)" &&
       "$(stat -c %h -- "$FOCUS_DEST")" == "1" ]] ||
      fail "the DMS input configuration is not user-owned and single-linked; it was preserved."
    focus_tmp="$(mktemp "$(dirname -- "$FOCUS_DEST")/.input.lua.cronos.XXXXXXXX")" ||
      fail "could not stage the safe DMS input formatting repair."
    if ! python3 "$FOCUS_MIGRATOR" --repair-only "$FOCUS_DEST" > "$focus_tmp"; then
      rm -f -- "$focus_tmp"
      fail "could not safely repair legacy DMS input formatting; the original file was preserved."
    fi
    if ! cmp -s -- "$FOCUS_DEST" "$focus_tmp"; then
      backup_file "$FOCUS_DEST"
      mode="$(stat -c %a -- "$FOCUS_DEST")"
      chmod "$mode" -- "$focus_tmp"
      mv -fT -- "$focus_tmp" "$FOCUS_DEST"
      say "Repaired malformed legacy DMS input line breaks without changing the current focus preference."
    else
      rm -f -- "$focus_tmp"
      say "The first-run focus default is recorded; valid DMS input preferences were preserved."
    fi
  else
    say "The first-run focus default is recorded; the absent or non-regular DMS input file was not replaced."
  fi
else
  if [[ -L "$FOCUS_DEST" || ( -e "$FOCUS_DEST" && ! -f "$FOCUS_DEST" ) ]]; then
    fail "the DMS input configuration is not a regular file; it was preserved."
  elif [[ -f "$FOCUS_DEST" ]]; then
    [[ "$(stat -c %u -- "$FOCUS_DEST")" == "$(id -u)" &&
       "$(stat -c %h -- "$FOCUS_DEST")" == "1" ]] ||
      fail "the DMS input configuration is not user-owned and single-linked; it was preserved."
    focus_tmp="$(mktemp "$(dirname -- "$FOCUS_DEST")/.input.lua.cronos.XXXXXXXX")" ||
      fail "could not stage the focus-follows-mouse migration."
    if ! python3 "$FOCUS_MIGRATOR" "$FOCUS_DEST" > "$focus_tmp"; then
      rm -f -- "$focus_tmp"
      fail "could not safely migrate DMS focus settings; the original file was preserved."
    fi
    if ! cmp -s -- "$FOCUS_DEST" "$focus_tmp"; then
      backup_file "$FOCUS_DEST"
      mode="$(stat -c %a -- "$FOCUS_DEST")"
      chmod "$mode" -- "$focus_tmp"
      mv -fT -- "$focus_tmp" "$FOCUS_DEST"
      say "Enabled focus-follows-mouse in DMS input settings; previous settings were backed up."
    else
      rm -f -- "$focus_tmp"
      say "DMS input configuration already enables focus-follows-mouse."
    fi
  else
    replace_file "$FOCUS_SOURCE" "$FOCUS_DEST" 0644
    say "Installed DMS input defaults with focus-follows-mouse enabled."
  fi
  focus_marker_tmp="$(mktemp "$STATE_ROOT/.focus-follows-mouse.XXXXXXXX")" ||
    fail "could not stage the focus preference marker."
  printf '%s\n' 'focus-follows-mouse-default-v2' > "$focus_marker_tmp"
  chmod 0600 -- "$focus_marker_tmp"
  if ! mv -fT -- "$focus_marker_tmp" "$FOCUS_MARKER"; then
    rm -f -- "$focus_marker_tmp"
    fail "could not record the focus preference marker."
  fi
fi

# Deploy the one-time monitor selector and unit. They only apply the preferred
# mode on the first session; the private completion marker protects later GUI edits.
DISPLAY_SOURCE="$ROOT/scripts/configure-display.sh"
DISPLAY_DEST="$HOME_REAL/.local/bin/cronos-display-setup"
DISPLAY_UNIT_SOURCE="$ROOT/config/systemd/user/cronos-display-setup.service"
USER_UNITS="$CONFIG_REAL/systemd/user"
DISPLAY_UNIT_DEST="$USER_UNITS/cronos-display-setup.service"
[[ -f "$DISPLAY_SOURCE" && ! -L "$DISPLAY_SOURCE" &&
   -f "$DISPLAY_UNIT_SOURCE" && ! -L "$DISPLAY_UNIT_SOURCE" ]] ||
  fail "the trusted first-login display helper or service is missing."

for pair in "$DISPLAY_SOURCE|$DISPLAY_DEST|0755" "$DISPLAY_UNIT_SOURCE|$DISPLAY_UNIT_DEST|0644"; do
  IFS='|' read -r source destination mode <<< "$pair"
  parent="$(realpath -m -- "$(dirname -- "$destination")")"
  case "$parent/" in "$HOME_REAL/"*) ;; *) fail "managed display path escapes HOME: $destination" ;; esac
  if [[ -L "$destination" || ( -e "$destination" && ! -f "$destination" ) ]]; then
    fail "managed display path is unsafe; it was preserved: $destination"
  elif [[ -f "$destination" && "$(stat -c %u -- "$destination")" != "$(id -u)" ]]; then
    fail "managed display file is not user-owned; it was preserved: $destination"
  elif [[ -f "$destination" && "$(stat -c %h -- "$destination")" != 1 ]]; then
    fail "managed display file is hard-linked; it was preserved: $destination"
  elif [[ -f "$destination" ]] && cmp -s -- "$source" "$destination"; then
    :
  elif [[ -f "$destination" ]] && grep -Fq 'Cronos first-login' "$destination"; then
    backup_file "$destination"
    replace_file "$source" "$destination" "$mode"
  elif [[ -e "$destination" ]]; then
    fail "an unrecognized file occupies a Cronos display path; it was preserved: $destination"
  else
    replace_file "$source" "$destination" "$mode"
  fi
done

systemctl --user daemon-reload
systemctl --user enable cronos-display-setup.service
say "The one-time highest-resolution/highest-refresh display profile is enabled."
if [[ -n "$BACKUP_DIR" ]]; then
  say "Private rollback copies: $BACKUP_DIR"
else
  say "No existing user files needed backup."
fi
say "User-session repair preparation completed."
