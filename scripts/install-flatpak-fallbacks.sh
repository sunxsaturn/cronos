#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

MODE="dry-run"
CONFIRM_YES=0
TEST_MODE="${CRONOS_FLATPAK_TEST_MODE:-0}"

fail() { printf 'cronos Flatpak setup: ERROR: %s\n' "$*" >&2; exit 1; }
say() { printf 'cronos Flatpak setup: %s\n' "$*"; }
usage() {
  cat <<'USAGE'
Usage: scripts/install-flatpak-fallbacks.sh [--dry-run | --apply [--yes]]

Installs only required application IDs listed in manifests/flatpak.tsv,
per-user from the official Flathub remote. The default is read-only preview.
Direct --apply asks for confirmation; the trusted top-level installer uses
--apply --yes after the user's automatic-confirmation instruction.

No system-wide installation, AUR package, repository override, or auto-update
is performed. Existing Flathub remotes with a different URL are preserved and
cause a safe refusal.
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

[[ "$MODE" == "apply" || "$CONFIRM_YES" -eq 0 ]] || fail "--yes is only valid with --apply."
[[ "$TEST_MODE" == "0" || "$TEST_MODE" == "1" ]] || fail "the test-mode flag is invalid."
if [[ "$CONFIRM_YES" -eq 1 && "$TEST_MODE" != "1" && "${CRONOS_INSTALLER_APPROVED:-0}" != "1" ]]; then
  fail "--yes is reserved for the top-level installer after explicit user approval."
fi

[[ "$EUID" -ne 0 ]] || fail "run as the desktop user, not root."
[[ -n "${HOME:-}" && -d "$HOME" ]] || fail "HOME must exist."
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
MANIFEST="$ROOT/manifests/flatpak.tsv"
FLATPAK_BIN="${CRONOS_FLATPAK_BIN:-/usr/bin/flatpak}"
CURL_BIN="${CRONOS_FLATPAK_CURL:-/usr/bin/curl}"
BASE64_BIN="${CRONOS_FLATPAK_BASE64:-/usr/bin/base64}"
FLATHUB_REMOTE="flathub"
FLATHUB_URL="https://dl.flathub.org/repo/"
FLATHUB_REPO_FILE="https://dl.flathub.org/repo/flathub.flatpakrepo"

[[ -f "$MANIFEST" && ! -L "$MANIFEST" ]] || fail "the Flatpak fallback manifest is missing or unsafe."
if [[ "$TEST_MODE" != "1" ]]; then
  [[ "$FLATPAK_BIN" == "/usr/bin/flatpak" &&
     "$CURL_BIN" == "/usr/bin/curl" &&
     "$BASE64_BIN" == "/usr/bin/base64" ]] ||
    fail "production Flatpak, curl and base64 executable paths are fixed."
fi
for executable in "$FLATPAK_BIN" "$CURL_BIN" "$BASE64_BIN"; do
  [[ -x "$executable" ]] || fail "required official executable is not installed: $executable"
done

HOME_REAL="$(realpath -e -- "$HOME")"
STATE_BASE="${XDG_STATE_HOME:-$HOME_REAL/.local/state}"
STATE_REAL="$(realpath -m -- "$STATE_BASE")"
case "$STATE_REAL/" in
  "$HOME_REAL/"*) ;;
  *) fail "XDG_STATE_HOME resolves outside HOME and was refused." ;;
esac
STATE_ROOT="$(realpath -m -- "$STATE_REAL/cronos")"
case "$STATE_ROOT/" in
  "$HOME_REAL/"*) ;;
  *) fail "Cronos Flatpak state path resolves outside HOME and was refused." ;;
esac

declare -a app_ids=()
declare -a pending_apps=()
declare -A installed=()
while IFS=$'\t' read -r application_id remote status purpose || [[ -n "${application_id:-}" ]]; do
  [[ -n "${application_id:-}" && "$application_id" != package && "$application_id" != \#* ]] || continue
  [[ "$application_id" =~ ^[a-z0-9]+(\.[a-z0-9-]+)+$ ]] || fail "invalid Flatpak application ID: $application_id"
  [[ "$remote" == "$FLATHUB_REMOTE" ]] || fail "$application_id is not assigned to the approved Flathub remote."
  [[ "$status" == required ]] || fail "$application_id is not marked required in the fallback manifest."
  [[ -n "${purpose:-}" ]] || fail "$application_id has no manifest rationale."
  app_ids+=("$application_id")
done < "$MANIFEST"
(("${#app_ids[@]}" > 0)) || {
  say "no Flathub fallbacks are declared; nothing to do."
  exit 0
}

installed_output="$("$FLATPAK_BIN" list --user --app --columns=application)" ||
  fail "could not inspect the current per-user Flatpak installation."
while IFS= read -r app; do
  [[ -n "$app" ]] && installed["$app"]=1
done <<< "$installed_output"

for app in "${app_ids[@]}"; do
  if [[ -z "${installed[$app]+x}" ]]; then
    pending_apps+=("$app")
  fi
done

say "per-user Flatpak fallback plan:"
for app in "${app_ids[@]}"; do
  if [[ -n "${installed[$app]+x}" ]]; then
    say "KEEP $app: already installed for this user."
  else
    say "INSTALL $app from Flathub: $(awk -F '\t' -v id="$app" '$1 == id { print $4 }' "$MANIFEST")"
  fi
done

if (("${#pending_apps[@]}" == 0)); then
  say "all approved Flatpak fallback applications are already installed."
  exit 0
fi

remote_list="$("$FLATPAK_BIN" remotes --user --columns=name,url)" ||
  fail "could not inspect the per-user Flatpak remotes."
existing_remote_url="$(awk -v name="$FLATHUB_REMOTE" '$1 == name { print $2; found=1; exit }' <<< "$remote_list")"
if [[ -n "$existing_remote_url" && "$existing_remote_url" != "$FLATHUB_URL" ]]; then
  fail "a per-user Flathub remote exists with a different URL; it was preserved: $existing_remote_url"
fi

if [[ -z "$existing_remote_url" ]]; then
  say "ADD per-user remote $FLATHUB_REMOTE ($FLATHUB_URL)."
else
  say "KEEP per-user remote $FLATHUB_REMOTE ($FLATHUB_URL)."
fi
say "Scope: this desktop user only; no system-wide Flatpak remotes or apps will be changed."

if [[ "$MODE" == "dry-run" ]]; then
  say "preview only; no remote, application, or user configuration was changed."
  exit 0
fi

if [[ "$CONFIRM_YES" -eq 0 ]]; then
  [[ -t 0 && -t 1 && -r /dev/tty ]] || fail "--apply requires an interactive terminal and explicit approval."
  printf '\nInstall the listed Flatpak fallback apps for this user from Flathub? [yes/NO] '
  IFS= read -r answer </dev/tty || fail "could not read explicit approval."
  [[ "$answer" == "yes" ]] || { say "cancelled; no Flatpak changes were made."; exit 0; }
fi

mkdir -p -- "$STATE_ROOT"
chmod 700 -- "$STATE_ROOT"
[[ ! -L "$STATE_ROOT" ]] || fail "Cronos state directory is a symlink."
exec {lock_fd}>"$STATE_ROOT/flatpak-install.lock"
flock -n "$lock_fd" || fail "another Cronos Flatpak transaction is running."

# Refresh discovery after approval and lock acquisition.
remote_list="$("$FLATPAK_BIN" remotes --user --columns=name,url)" ||
  fail "could not recheck the per-user Flatpak remotes."
existing_remote_url="$(awk -v name="$FLATHUB_REMOTE" '$1 == name { print $2; found=1; exit }' <<< "$remote_list")"
if [[ -n "$existing_remote_url" && "$existing_remote_url" != "$FLATHUB_URL" ]]; then
  fail "Flathub remote changed during setup; it was preserved."
fi
if [[ -z "$existing_remote_url" ]]; then
  say "Importing the signing key included in Flathub's official repository descriptor."
  descriptor_dir="$(mktemp -d /tmp/cronos-flathub.XXXXXXXX)" ||
    fail "could not create a private temporary directory for Flathub's signing key."
  trap 'rm -rf -- "$descriptor_dir"' EXIT
  descriptor_file="$descriptor_dir/flathub.flatpakrepo"
  gpg_key_file="$descriptor_dir/flathub.gpg"
  "$CURL_BIN" -fsSL --proto '=https' --proto-redir '=https' --retry 3 \
    --connect-timeout 15 --max-time 120 -o "$descriptor_file" "$FLATHUB_REPO_FILE" ||
    fail "could not retrieve Flathub's official repository descriptor."
  descriptor_values="$(
    awk -F= '
      /^\[Flatpak Repo\]$/ { in_repo = 1; next }
      /^\[/ { in_repo = 0 }
      in_repo && $1 == "Url" {
        value = substr($0, index($0, "=") + 1)
        sub(/\r$/, "", value)
        url = value
        url_count++
      }
      in_repo && $1 == "GPGKey" {
        value = substr($0, index($0, "=") + 1)
        sub(/\r$/, "", value)
        key = value
        key_count++
      }
      END {
        if (url_count != 1 || key_count != 1) exit 1
        print url
        print key
      }
    ' "$descriptor_file"
  )" || fail "Flathub's descriptor is missing a unique repository URL or GPG key."
  mapfile -t descriptor_fields <<< "$descriptor_values"
  [[ "${#descriptor_fields[@]}" -eq 2 && "${descriptor_fields[0]}" == "$FLATHUB_URL" ]] ||
    fail "Flathub's descriptor contains an unexpected repository URL."
  key_b64="${descriptor_fields[1]}"
  [[ "$key_b64" =~ ^[A-Za-z0-9+/]+={0,2}$ ]] ||
    fail "Flathub's descriptor contains an invalid GPG-key encoding."
  printf '%s' "$key_b64" | "$BASE64_BIN" --decode > "$gpg_key_file" ||
    fail "could not decode Flathub's official GPG key."
  [[ -s "$gpg_key_file" ]] || fail "Flathub's official GPG key is empty."
  "$FLATPAK_BIN" remote-add --user --if-not-exists --gpg-import="$gpg_key_file" \
    "$FLATHUB_REMOTE" "$FLATHUB_URL" ||
    fail "could not add Flathub with its descriptor-provided GPG key."
fi

remote_list="$("$FLATPAK_BIN" remotes --user --columns=name,url)" ||
  fail "could not verify the Flathub remote."
verified_url="$(awk -v name="$FLATHUB_REMOTE" '$1 == name { print $2; found=1; exit }' <<< "$remote_list")"
[[ "$verified_url" == "$FLATHUB_URL" ]] || fail "Flathub remote URL verification failed; no application install was started."

for app in "${pending_apps[@]}"; do
  "$FLATPAK_BIN" remote-info --user "$FLATHUB_REMOTE" "$app" >/dev/null ||
    fail "Flathub could not resolve $app; no package manager or AUR fallback was attempted."
done

"$FLATPAK_BIN" install --user --assumeyes "$FLATHUB_REMOTE" "${pending_apps[@]}" ||
  fail "the per-user Flatpak installation failed; inspect Flatpak's transaction output before retrying."

installed_output="$("$FLATPAK_BIN" list --user --app --columns=application)" ||
  fail "could not verify the installed per-user Flatpak applications."
for app in "${app_ids[@]}"; do
  grep -Fxq -- "$app" <<< "$installed_output" ||
    fail "post-install verification did not find $app in this user's Flatpak installation."
done
say "all approved Flathub fallback applications are installed and verified for this user."
