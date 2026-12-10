#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

MODE="dry-run"
CONFIRM_YES=0
XFCONF_BIN="${CRONOS_XFCONF_QUERY:-xfconf-query}"

fail() {
  printf 'cronos Thunar setup: ERROR: %s\n' "$*" >&2
  exit 1
}

usage() {
  cat <<'USAGE'
Usage: scripts/configure-thunar.sh [--dry-run | --apply [--yes]]

Preview is the default. --apply asks before changing Thunar preferences.
--yes skips that prompt and should only be used by an already-approved installer.
Only the selected Thunar preferences are touched; the original values are
backed up under ~/.local/state/cronos/thunar/.
USAGE
}

while (($#)); do
  case "$1" in
    --dry-run) MODE="dry-run"; shift ;;
    --apply) MODE="apply"; shift ;;
    --yes) CONFIRM_YES=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) fail "unknown argument: $1 (try --help)" ;;
  esac
done

[[ "$MODE" == "apply" || "$CONFIRM_YES" -eq 0 ]] ||
  fail "--yes is valid only with --apply."
[[ "$EUID" -ne 0 ]] || fail "run as the desktop user, not root."
[[ -n "${HOME:-}" && -d "$HOME" ]] || fail "HOME must exist."

for command_name in realpath flock install mkdir chmod mktemp rm date; do
  command -v "$command_name" >/dev/null 2>&1 ||
    fail "required command '$command_name' is missing."
done
command -v thunar >/dev/null 2>&1 || fail "Thunar is not installed."
command -v "$XFCONF_BIN" >/dev/null 2>&1 || fail "xfconf-query is not installed."

# These are documented Thunar and Thunar Volman Xfconf properties. Do not
# write unknown properties or mutate unrelated desktop settings.
declare -a paths=(
  "/last-view"
  "/last-details-view-visible-columns"
  "/last-details-view-column-order"
  "/last-show-hidden"
  "/misc-single-click"
  "/misc-show-delete-action"
  "/last-restore-tabs"
  "/last-sort-column"
  "/last-sort-order"
  "/misc-folders-first"
  "/automount-drives/enabled"
  "/automount-media/enabled"
  "/autobrowse/enabled"
  "/autoopen/enabled"
  "/autorun/enabled"
)
declare -a types=(
  "string" "string" "string" "bool" "bool" "bool" "bool" "string" "string" "bool"
  "bool" "bool" "bool" "bool" "bool"
)
declare -a channels=(
  "thunar" "thunar" "thunar" "thunar" "thunar" "thunar" "thunar" "thunar" "thunar" "thunar"
  "thunar-volman" "thunar-volman" "thunar-volman" "thunar-volman" "thunar-volman"
)
declare -a values=(
  "ThunarDetailsView"
  "THUNAR_COLUMN_NAME,THUNAR_COLUMN_SIZE,THUNAR_COLUMN_TYPE,THUNAR_COLUMN_DATE_MODIFIED"
  "THUNAR_COLUMN_NAME,THUNAR_COLUMN_SIZE,THUNAR_COLUMN_TYPE,THUNAR_COLUMN_DATE_MODIFIED"
  "false" "false" "false" "true" "THUNAR_COLUMN_NAME" "GTK_SORT_ASCENDING" "true"
  "true" "true" "false" "false" "false"
)
declare -a descriptions=(
  "Detailed list view"
  "Show name, size, type and modified date"
  "Order columns name, size, type and modified date"
  "Keep hidden files hidden by default"
  "Use double-click to open items"
  "Hide permanent-delete action; use Trash instead"
  "Restore the previous tabs on restart"
  "Sort by file name"
  "Sort in ascending order"
  "Place folders before files"
  "Mount removable drives when connected"
  "Mount removable media when inserted"
  "Do not automatically browse mounted media"
  "Do not automatically open inserted media"
  "Never autorun commands from inserted media"
)
declare -a was_present=()
declare -a old_types=()
declare -a old_values=()
declare -a needs_change=()

HOME_REAL="$(realpath -e -- "$HOME")"
STATE_BASE="${XDG_STATE_HOME:-$HOME_REAL/.local/state}"
STATE_REAL="$(realpath -m -- "$STATE_BASE")"
case "$STATE_REAL/" in
  "$HOME_REAL/"*) ;;
  *) fail "XDG_STATE_HOME resolves outside HOME and was refused: $STATE_REAL" ;;
esac
STATE_ROOT="$(realpath -m -- "$STATE_REAL/cronos/thunar")"
case "$STATE_ROOT/" in
  "$HOME_REAL/"*) ;;
  *) fail "Thunar backup directory resolves outside HOME and was refused: $STATE_ROOT" ;;
esac

"$XFCONF_BIN" --channel thunar --list >/dev/null 2>&1 ||
  fail "could not access the Thunar Xfconf channel in this user session."

if [[ "$MODE" == "apply" ]]; then
  if [[ "$CONFIRM_YES" -eq 0 ]]; then
    [[ -t 0 ]] || fail "--apply requires an interactive confirmation; no preferences were changed."
    printf 'Apply the cronos Thunar defaults? A private backup will be saved first. [yes/NO] '
    IFS= read -r answer
    [[ "$answer" == "yes" ]] || {
      printf 'Cancelled. No Thunar preferences were changed.\n'
      exit 0
    }
  fi
  mkdir -p -- "$STATE_ROOT"
  chmod 700 -- "$STATE_ROOT"
  exec {lock_fd}>"$STATE_ROOT/configure.lock"
  flock -n "$lock_fd" || fail "another Thunar configuration transaction is running."
fi

printf 'cronos Thunar preferences (%s)\n' "$MODE"
printf 'Thunar view preferences and Thunar Volman removable-media settings are configured in their own Xfconf channels.\n\n'

for i in "${!paths[@]}"; do
  path="${paths[i]}"
  expected="${values[i]}"
  if current="$("$XFCONF_BIN" --channel "${channels[i]}" --property "$path" --get 2>/dev/null)"; then
    was_present[i]=1
    old_types[i]="$("$XFCONF_BIN" --channel "${channels[i]}" --property "$path" --get-type 2>/dev/null)" ||
      fail "could not read the existing type for $path; no preferences were changed."
    old_values[i]="$current"
    if [[ "$current" == "$expected" ]]; then
      needs_change[i]=0
      state="already correct"
    else
      needs_change[i]=1
      state="will update"
    fi
  else
    was_present[i]=0
    old_types[i]=""
    old_values[i]=""
    needs_change[i]=1
    state="will create"
  fi
  printf '%-15s %-42s %s\n' "$state" "$path" "${descriptions[i]}"
done

if [[ "$MODE" == "dry-run" ]]; then
  printf '\nPreview only. No Thunar preference or backup file was changed.\n'
  exit 0
fi

has_changes=0
for i in "${!paths[@]}"; do
  if [[ "${needs_change[i]}" == "1" ]]; then
    has_changes=1
    break
  fi
done
if [[ "$has_changes" == "0" ]]; then
  printf '\nAll selected Thunar preferences are already correct. No backup or changes were needed.\n'
  exit 0
fi

backup_dir="$(mktemp -d "$STATE_ROOT/backup-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXXXX")"
chmod 700 -- "$backup_dir"
printf '%s\n' 'cronos Thunar preference backup' >"$backup_dir/README"
printf 'Created: %s\n' "$(date -u +%FT%TZ)" >>"$backup_dir/README"
printf 'Properties: %s\n' "${#paths[@]}" >>"$backup_dir/README"

for i in "${!paths[@]}"; do
  printf '%s' "${channels[i]}" >"$backup_dir/$i.channel"
  printf '%s' "${paths[i]}" >"$backup_dir/$i.path"
  printf '%s' "${was_present[i]}" >"$backup_dir/$i.present"
  printf '%s' "${old_types[i]}" >"$backup_dir/$i.type"
  printf '%s' "${old_values[i]}" >"$backup_dir/$i.value"
done

declare -a changed=()
rollback() {
  local index path
  local failed=0
  for ((index=${#changed[@]}-1; index>=0; index--)); do
    path="${paths[changed[index]]}"
    if [[ "${was_present[changed[index]]}" == "1" ]]; then
      "$XFCONF_BIN" --channel "${channels[changed[index]]}" --property "$path" --set "${old_values[changed[index]]}" >/dev/null 2>&1 ||
        failed=1
    else
      "$XFCONF_BIN" --channel "${channels[changed[index]]}" --property "$path" --reset >/dev/null 2>&1 ||
        failed=1
    fi
  done
  return "$failed"
}

for i in "${!paths[@]}"; do
  [[ "${needs_change[i]}" == "1" ]] || continue
  path="${paths[i]}"
  changed+=("$i")

  if [[ "${was_present[i]}" == "1" ]]; then
    if ! "$XFCONF_BIN" --channel "${channels[i]}" --property "$path" --set "${values[i]}"; then
      if rollback; then
        fail "could not update $path; all earlier changes were rolled back. Backup: $backup_dir"
      else
        fail "could not update $path and rollback was incomplete. Inspect backup: $backup_dir"
      fi
    fi
  else
    if ! "$XFCONF_BIN" --channel "${channels[i]}" --property "$path" --create --type "${types[i]}" --set "${values[i]}"; then
      if rollback; then
        fail "could not create $path; all earlier changes were rolled back. Backup: $backup_dir"
      else
        fail "could not create $path and rollback was incomplete. Inspect backup: $backup_dir"
      fi
    fi
  fi

  current="$("$XFCONF_BIN" --channel "${channels[i]}" --property "$path" --get)" ||
    {
      if rollback; then
        fail "could not verify $path; all changes were rolled back. Backup: $backup_dir"
      else
        fail "could not verify $path and rollback was incomplete. Inspect backup: $backup_dir"
      fi
    }
  if [[ "$current" != "${values[i]}" ]]; then
    if rollback; then
      fail "Thunar did not retain the requested value for $path; all changes were rolled back. Backup: $backup_dir"
    else
      fail "Thunar did not retain $path and rollback was incomplete. Inspect backup: $backup_dir"
    fi
  fi
  printf 'SET  %s\n' "$path"
done

printf '\nThunar preferences configured successfully.\n'
printf 'Backup: %s\n' "$backup_dir"
printf 'Removable drives and inserted media are configured to automount without opening file-manager windows.\n'
printf 'Thunar archive menu actions are provided by thunar-archive-plugin and Xarchiver; see docs/THUNAR.md for validation.\n'
