#!/usr/bin/env bash
set -Eeuo pipefail

fail() {
  printf 'cronos screenshot: %s\n' "$*" >&2
  exit 1
}

command -v hyprshot >/dev/null 2>&1 || fail "Hyprshot is not installed."
command -v wl-copy >/dev/null 2>&1 || fail "wl-clipboard is not installed."
[[ -n "${HOME:-}" ]] || fail "HOME is not set."

pictures_dir="${XDG_PICTURES_DIR:-}"
if [[ -z "$pictures_dir" ]] && command -v xdg-user-dir >/dev/null 2>&1; then
  pictures_dir="$(xdg-user-dir PICTURES 2>/dev/null || true)"
fi
[[ -n "$pictures_dir" ]] || pictures_dir="$HOME/Pictures"
output_dir="$pictures_dir/Screenshots"

umask 077
mkdir -p -- "$output_dir" || fail "could not create $output_dir"

stamp="$(date '+%Y%m%d-%H%M%S')"
output_file="$output_dir/cronos-$stamp.png"
suffix=1
while [[ -e "$output_file" ]]; do
  output_file="$output_dir/cronos-$stamp-$suffix.png"
  suffix=$((suffix + 1))
done

if hyprshot --mode region --raw | tee -- "$output_file" | wl-copy --type image/png; then
  [[ -s "$output_file" ]] || fail "Hyprshot returned no image data."
  printf 'Screenshot saved and copied to clipboard:\n%s\n' "$output_file"
else
  status=$?
  if [[ ! -s "$output_file" ]]; then
    rm -f -- "$output_file"
    fail "region capture did not produce a PNG (exit $status)."
  fi
  printf 'Screenshot saved at %s, but clipboard copying failed (exit %s).\n' "$output_file" "$status" >&2
  exit "$status"
fi
