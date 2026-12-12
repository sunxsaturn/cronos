#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
MODE="dry-run"
CONFIRM_YES=0

fail() {
  printf 'cronos config deployment: %s\n' "$*" >&2
  exit 1
}

usage() {
  cat <<'USAGE'
Usage: scripts/deploy-user-config.sh [--dry-run | --apply [--yes]]

Preview is the default. --apply requires typing yes unless --yes is supplied.
Only files beneath the current user's HOME are considered.
Non-empty files and symlinks are preserved and skipped.
Empty placeholders are backed up before being populated.
This script never runs as root and never changes system configuration.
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
[[ "$MODE" == "apply" || "$CONFIRM_YES" -eq 0 ]] || fail "--yes is valid only with --apply."

if [[ "$CONFIRM_YES" -eq 1 && "${CRONOS_INSTALLER_APPROVED:-0}" != "1" ]]; then
  fail "--yes is reserved for the top-level installer after explicit user approval."
fi

[[ "$EUID" -ne 0 ]] || fail "do not run as root; run it as the desktop user."
[[ -n "${HOME:-}" && -d "$HOME" ]] || fail "HOME must exist."
command -v realpath >/dev/null 2>&1 || fail "realpath is required."
command -v install >/dev/null 2>&1 || fail "install (coreutils) is required."
command -v flock >/dev/null 2>&1 || fail "flock (util-linux) is required."
command -v stat >/dev/null 2>&1 || fail "stat (coreutils) is required."
command -v sha1sum >/dev/null 2>&1 || fail "sha1sum is required for exact managed-file migration."

HOME_REAL="$(realpath -e -- "$HOME")"
declare -a sources=(
  "$ROOT/config/hypr/dms/binds-user.lua"
  "$ROOT/config/hypr/dms/layout.lua"
  "$ROOT/config/hypr/dms/input.lua"
  "$ROOT/config/hypr/dms/windowrules.lua"
  "$ROOT/config/kitty/kitty.conf"
  "$ROOT/config/kitty/cronos-matugen.conf"
  "$ROOT/config/environment.d/90-cronos-theme.conf"
  "$ROOT/config/gtk-3.0/settings.ini"
  "$ROOT/config/zsh/.zshrc"
  "$ROOT/config/starship/starship.toml"
  "$ROOT/config/swayimg/init.lua"
  "$ROOT/scripts/cronos-screenshot.sh"
  "$ROOT/config/autostart/cronos-firefox.desktop"
  "$ROOT/config/autostart/cronos-spotify.desktop"
  "$ROOT/config/autostart/cronos-steam.desktop"
  "$ROOT/config/autostart/cronos-discord.desktop"
  "$ROOT/config/autostart/cronos-easyeffects.desktop"
  "$ROOT/config/autostart/cronos-thunar-volman.desktop"
  "$ROOT/config/systemd/user/hyprland-session.target.d/30-cronos-autostart.conf"
  "$ROOT/config/fastfetch/config.jsonc"
  "$ROOT/scripts/configure-thunar.sh"
  "$ROOT/scripts/accept-cronos.sh"
)
declare -a destinations=(
  ".config/hypr/dms/binds-user.lua"
  ".config/hypr/dms/layout.lua"
  ".config/hypr/dms/input.lua"
  ".config/hypr/dms/windowrules.lua"
  ".config/kitty/kitty.conf"
  ".config/kitty/cronos-matugen.conf"
  ".config/environment.d/90-cronos-theme.conf"
  ".config/gtk-3.0/settings.ini"
  ".zshrc"
  ".config/starship.toml"
  ".config/swayimg/init.lua"
  ".local/bin/cronos-screenshot"
  ".config/autostart/cronos-firefox.desktop"
  ".config/autostart/cronos-spotify.desktop"
  ".config/autostart/cronos-steam.desktop"
  ".config/autostart/cronos-discord.desktop"
  ".config/autostart/cronos-easyeffects.desktop"
  ".config/autostart/cronos-thunar-volman.desktop"
  ".config/systemd/user/hyprland-session.target.d/30-cronos-autostart.conf"
  ".config/fastfetch/config.jsonc"
  ".local/libexec/cronos/configure-thunar.sh"
  ".local/bin/cronos-acceptance"
)
declare -a modes=(
  "0644" "0644" "0644" "0644" "0644" "0644" "0644" "0644" "0644" "0644" "0644" "0755"
  "0644" "0644" "0644" "0644" "0644" "0644" "0644" "0644" "0755" "0755"
)
declare -a actions=()
declare -a target_paths=()
git_blob_sha() {
  local file="$1" size
  size="$(stat -c %s -- "$file")"
  { printf 'blob %s\0' "$size"; cat -- "$file"; } | sha1sum | awk '{print $1}'
}

legacy_managed_blob_sha() {
  case "$1" in
    .config/hypr/dms/binds-user.lua)
      printf '%s\n' \
        'e5dfc4dccc296ec29fea7b3ef5e8473c119bd101' \
        'f47d3d206d42ecb614284ea7930d5a7bc9168878' \
        'b6e48884105586eeccb15cb89c6423764a608592'
      ;;
    .config/hypr/dms/layout.lua)
      printf '%s\\n' \
        'eb53328703a9e2f3bbd3cb604908e0216122846b' \
        '095a9299c5b7cb55b4a2443ba446ecacddf31d5b'
      ;;
    .local/libexec/cronos/configure-thunar.sh) printf '%s\\n' '7db4ddfae0788a1f467c43f2759260c91d945124' ;;
    .local/bin/cronos-acceptance) printf '%s\\n' 'ba36279fca05dd89cd411c11c22e4cc0cca54daa' ;;
    .config/hypr/dms/windowrules.lua)
      printf '%s\n' \
        '146fe1eea20ac0ea5bc7ea9b5b72527d20e6abdb' \
        '5298fbfe1f3f79da792b129db3dad8c3c7ce9c11' \
        'd14302a86fb910d4534e018cd2c16c60553f40c3'
      ;;
    *) return 1 ;;
  esac
}

for i in "${!sources[@]}"; do
  src="${sources[i]}"
  rel="${destinations[i]}"
  [[ -f "$src" ]] || fail "required source file is missing: $src"

  target="$HOME_REAL/$rel"
  parent_real="$(realpath -m -- "$(dirname -- "$target")")"
  case "$parent_real/" in
    "$HOME_REAL/"*) ;;
    *) fail "destination resolves outside HOME and was refused: $target" ;;
  esac

  target_paths[i]="$target"
  if [[ -L "$target" ]]; then
    actions[i]="skip-symlink"
  elif [[ -e "$target" && ! -f "$target" ]]; then
    actions[i]="skip-nonfile"
  elif [[ -f "$target" && -s "$target" ]]; then
    if cmp -s -- "$src" "$target"; then
      actions[i]="skip-current"
    else
      expected_legacy="$(legacy_managed_blob_sha "$rel" 2>/dev/null || true)"
      current_blob="$(git_blob_sha "$target")"
      if [[ -n "$expected_legacy" ]] && grep -Fxq "$current_blob" <<< "$expected_legacy" && [[ "$(stat -c %h -- "$target")" == "1" ]]; then
        actions[i]="upgrade-managed"
      else
        actions[i]="skip-nonempty"
      fi
    fi
  elif [[ -f "$target" ]]; then
    if [[ "$(stat -c %h -- "$target")" != "1" ]]; then
      actions[i]="skip-hardlink"
    else
      actions[i]="backup-empty"
    fi
  else
    actions[i]="create"
  fi
done

printf 'cronos user configuration deployment (%s)\n' "$MODE"
printf 'Target home: %s\n\n' "$HOME_REAL"
for i in "${!sources[@]}"; do
  printf '%-18s %s\n' "${actions[i]}" "${destinations[i]}"
done
printf '\n'

if [[ "$MODE" == "dry-run" ]]; then
  printf 'Preview only. No files or directories were changed.\n'
  exit 0
fi

if [[ "$CONFIRM_YES" -eq 0 ]]; then
  [[ -t 0 ]] || fail "--apply requires an interactive confirmation; no files were changed."
  printf 'Install missing cronos defaults? Existing non-empty files and symlinks will be skipped. [yes/NO] '
  IFS= read -r answer
  [[ "$answer" == "yes" ]] || {
    printf 'Cancelled. No files were changed.\n'
    exit 0
  }
fi

state_base="${XDG_STATE_HOME:-$HOME_REAL/.local/state}"
state_real="$(realpath -m -- "$state_base")"
case "$state_real/" in
  "$HOME_REAL/"*) ;;
  *) fail "XDG_STATE_HOME resolves outside HOME and was refused: $state_real" ;;
esac
state_root="$(realpath -m -- "$state_real/cronos")"
case "$state_root/" in
  "$HOME_REAL/"*) ;;
  *) fail "cronos state directory resolves outside HOME and was refused: $state_root" ;;
esac
mkdir -p -- "$state_root"
chmod 700 -- "$state_root"
exec {lock_fd}>"$state_root/config-deploy.lock"
flock -n "$lock_fd" || fail "another cronos configuration deployment is running."

backup_dir=""
declare -a changed=()
declare -a backed_up=()

rollback() {
  local index path rel backup
  local rollback_failed=0
  for ((index=${#changed[@]}-1; index>=0; index--)); do
    path="${changed[$index]}"
    rel="${backed_up[$index]}"
    if [[ -n "$rel" ]]; then
      backup="$backup_dir/$rel"
      if [[ -f "$backup" ]]; then
        cp -a -- "$backup" "$path" || rollback_failed=1
      else
        rollback_failed=1
      fi
    else
      rm -f -- "$path" || rollback_failed=1
    fi
  done
  return "$rollback_failed"
}

on_error() {
  local status=$?
  trap - ERR
  if rollback; then
    printf 'Deployment failed; files changed by this run were rolled back.\n' >&2
  else
    printf 'Deployment failed and rollback was incomplete. Inspect the affected paths and backup directory: %s\n' \
      "${backup_dir:-not-created}" >&2
  fi
  exit "$status"
}

trap on_error ERR
for i in "${!sources[@]}"; do
  action="${actions[i]}"
  [[ "$action" == "create" || "$action" == "backup-empty" || "$action" == "upgrade-managed" ]] || continue

  target="${target_paths[i]}"
  rel="${destinations[i]}"
  src="${sources[i]}"
  mode="${modes[i]}"

  # Re-check immediately before writing; do not clobber a file created since preview.
  if [[ -e "$target" || -L "$target" ]]; then
    if [[ "$action" == "backup-empty" && -f "$target" && ! -s "$target" && "$(stat -c %h -- "$target")" == "1" ]]; then
      :
    elif [[ "$action" == "upgrade-managed" && -f "$target" && ! -L "$target" && "$(stat -c %h -- "$target")" == "1" ]]; then
      expected_legacy="$(legacy_managed_blob_sha "$rel")"
      current_blob="$(git_blob_sha "$target")"
      grep -Fxq "$current_blob" <<< "$expected_legacy" || {
        printf 'SKIP (managed file changed since preview): %s\n' "$rel" >&2
        continue
      }
    else
      printf 'SKIP (changed since preview): %s\n' "$rel" >&2
      continue
    fi
  fi

  mkdir -p -- "$(dirname -- "$target")"
  if [[ "$action" == "backup-empty" || "$action" == "upgrade-managed" ]]; then
    if [[ -z "$backup_dir" ]]; then
      backup_dir="$(mktemp -d "$state_root/config-backups-XXXXXXXX")"
      chmod 700 -- "$backup_dir"
    fi
    mkdir -p -- "$backup_dir/$(dirname -- "$rel")"
    cp -a -- "$target" "$backup_dir/$rel"
    changed+=("$target")
    backed_up+=("$rel")
  else
    changed+=("$target")
    backed_up+=("")
  fi

  if ! install -D -m "$mode" -- "$src" "$target"; then
    trap - ERR
    if rollback; then
      fail "could not install $rel; files changed by this run were rolled back."
    else
      fail "could not install $rel; rollback was incomplete. Inspect $backup_dir."
    fi
  fi
  printf 'INSTALLED %s\n' "$rel"
done
trap - ERR

if [[ -n "$backup_dir" ]]; then
  printf '\nEmpty prior files were backed up to: %s\n' "$backup_dir"
fi
printf '\nConfiguration deployment completed. Non-empty existing files were preserved.\n'
