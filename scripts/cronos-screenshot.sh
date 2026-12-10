#!/usr/bin/env bash
set -Eeuo pipefail

fail() {
  printf 'cronos screenshot: %s\\n' "$*" >&2
  exit 1
}

command -v hyprshot >/dev/null 2>&1 || fail "Hyprshot is not installed."
command -v wl-copy >/dev/null 2>&1 || fail "wl-clipboard is not installed."
command -v mktemp >/dev/null 2>&1 || fail "mktemp is not installed."
command -v ln >/dev/null 2>&1 || fail "ln is not installed."
command -v rm >/dev/null 2>&1 || fail "rm is not installed."
[[ -n "${HOME:-}" ]] || fail "HOME is not set."

pictures_dir="${XDG_PICTURES_DIR:-}"
if [[ -z "$pictures_dir" ]] && command -v xdg-user-dir >/dev/null 2>&1; then
  pictures_dir="$(xdg-user-dir PICTURES 2>/dev/null || true)"
fi
[[ -n "$pictures_dir" ]] || pictures_dir="$HOME/Pictures"
output_dir="$pictures_dir/Screenshots"

umask 077
mkdir -p -- "$output_dir" || fail "could not create $output_dir"
[[ -d "$output_dir" && ! -L "$output_dir" ]] || fail "screenshot directory is not a real directory."

stamp="${CRONOS_SCREENSHOT_TIMESTAMP:-$(date '+%Y%m%d-%H%M%S')}"
[[ "$stamp" =~ ^[0-9]{8}-[0-9]{6}$ ]] || fail "screenshot timestamp is invalid."
temporary_file="$(mktemp "$output_dir/.cronos-screenshot.XXXXXXXX")" ||
  fail "could not create a private screenshot staging file."
cleanup() {
  [[ -z "$temporary_file" || ! -e "$temporary_file" ]] || rm -f -- "$temporary_file"
}
trap cleanup EXIT

pipeline_status=0
hyprshot --mode region --raw | tee -- "$temporary_file" | wl-copy --type image/png || pipeline_status=$?
[[ -s "$temporary_file" ]] || fail "region capture did not produce a PNG (exit $pipeline_status)."

# ln commits without following or replacing a pre-existing path, including a
# dangling symlink. A timestamp collision simply selects the next suffix.
suffix=0
while :; do
  if (( suffix == 0 )); then
    candidate="$output_dir/cronos-$stamp.png"
  else
    candidate="$output_dir/cronos-$stamp-$suffix.png"
  fi
  if ln -- "$temporary_file" "$candidate" 2>/dev/null; then
    output_file="$candidate"
    break
  fi
  [[ -e "$candidate" || -L "$candidate" ]] ||
    fail "could not commit the screenshot to $candidate."
  suffix=$((suffix + 1))
done
rm -f -- "$temporary_file"
temporary_file=""

if (( pipeline_status == 0 )); then
  printf 'Screenshot saved and copied to clipboard:\\n%s\\n' "$output_file"
else
  printf 'Screenshot saved at %s, but capture or clipboard copying failed (exit %s).\\n' "$output_file" "$pipeline_status" >&2
  exit "$pipeline_status"
fi
