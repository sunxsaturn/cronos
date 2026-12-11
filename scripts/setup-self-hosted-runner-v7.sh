#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

readonly REPO="sunxsaturn/cronos"
readonly RUNNER_LABEL="cronos-arch"
readonly SERVICE_NAME="cronos-actions-runner.service"
readonly API_BASE="https://api.github.com"

fail() {
  printf 'cronos runner setup: ERROR: %s\n' "$*" >&2
  exit 1
}

note() {
  printf 'cronos runner setup: %s\n' "$*"
}

for command_name in curl tar sha256sum awk sed grep head cut tr mktemp chmod cp mkdir rm uname ldd install systemctl realpath stat; do
  command -v "$command_name" >/dev/null 2>&1 ||
    fail "required command '$command_name' is missing. No runner files were created."
done

[[ "$EUID" -ne 0 ]] || fail "run this command as your normal desktop user, not root."
[[ "$(uname -s)" == "Linux" ]] || fail "Linux is required."
[[ "$(uname -m)" == "x86_64" ]] || fail "this setup currently supports x86_64 only."
[[ -r /etc/os-release ]] || fail "/etc/os-release is unavailable."
# shellcheck disable=SC1091
source /etc/os-release
[[ "${ID:-unknown}" == "arch" ]] || fail "this setup is intended for Arch Linux; detected ID='${ID:-unknown}'."
command -v pacman >/dev/null 2>&1 || fail "pacman is unavailable."
[[ -n "$HOME" && -d "$HOME" && -w "$HOME" ]] ||
  fail "the current home directory is not writable."
HOME_REAL="$(realpath -e -- "$HOME")" || fail "could not resolve the current home directory."
[[ -d "$HOME_REAL" && "$HOME_REAL" != "/" ]] || fail "the resolved home directory is invalid."

# Never let a configured parent redirect runner code, credentials, or the
# user service outside the actual home directory.
for guarded_dir in \
  "$HOME_REAL/.local" \
  "$HOME_REAL/.local/share" \
  "$HOME_REAL/.local/share/cronos" \
  "$HOME_REAL/.config" \
  "$HOME_REAL/.config/systemd" \
  "$HOME_REAL/.config/systemd/user"; do
  [[ ! -L "$guarded_dir" ]] || fail "runner path component is a symlink and was preserved: $guarded_dir"
  [[ ! -e "$guarded_dir" || -d "$guarded_dir" ]] || fail "runner path component is not a directory: $guarded_dir"
done
RUNNER_DIR="$HOME_REAL/.local/share/cronos/actions-runner"
SERVICE_DIR="$HOME_REAL/.config/systemd/user"
SERVICE_FILE="$SERVICE_DIR/cronos-actions-runner.service"
[[ ! -L "$RUNNER_DIR" ]] || fail "the runner destination is a symlink; it was preserved."
[[ ! -e "$RUNNER_DIR" || -d "$RUNNER_DIR" ]] || fail "the runner destination is not a directory; it was preserved."
[[ ! -L "$SERVICE_FILE" ]] || fail "the runner service destination is a symlink; it was preserved."

[[ -r /dev/tty && -w /dev/tty ]] ||
  fail "an interactive terminal is required to enter the runner token securely."

systemctl --user show-environment >/dev/null 2>&1 ||
  fail "the systemd user manager is not reachable from this session. No runner files were created."

if [[ -e "$RUNNER_DIR/.runner" || -L "$RUNNER_DIR/.runner" ]]; then
  [[ -f "$RUNNER_DIR/.runner" && ! -L "$RUNNER_DIR/.runner" && -s "$RUNNER_DIR/.runner" ]] ||
    fail "the existing runner registration marker is not a regular file; it was preserved."
  [[ -f "$RUNNER_DIR/run.sh" && ! -L "$RUNNER_DIR/run.sh" && -x "$RUNNER_DIR/run.sh" ]] ||
    fail "the existing runner executable is missing or unsafe; it was preserved."
  [[ "$(stat -c %u -- "$RUNNER_DIR")" == "$EUID" ]] ||
    fail "the existing runner directory is not owned by the current user; it was preserved."
  [[ -f "$SERVICE_FILE" && ! -L "$SERVICE_FILE" ]] ||
    fail "the existing runner registration has no trusted user service file; it was preserved."
  [[ "$(stat -c %u -- "$SERVICE_FILE")" == "$EUID" && "$(stat -c %a -- "$SERVICE_FILE")" == "600" ]] ||
    fail "the existing runner service ownership or permissions are unsafe; it was preserved."
  grep -Fqx 'WorkingDirectory=%h/.local/share/cronos/actions-runner' "$SERVICE_FILE" ||
    fail "the existing runner service has an unexpected working directory; it was preserved."
  grep -Fqx 'ExecStart=%h/.local/share/cronos/actions-runner/run.sh' "$SERVICE_FILE" ||
    fail "the existing runner service has an unexpected executable; it was preserved."
  note "A validated runner registration already exists at $RUNNER_DIR."
  systemctl --user enable --now "$SERVICE_NAME" ||
    fail "the existing runner is registered, but its user service could not be enabled and started."
  systemctl --user is-active --quiet "$SERVICE_NAME" ||
    fail "the existing runner service is not active. Check: systemctl --user status $SERVICE_NAME"
  note "The existing runner is active locally; no registration or runner files were changed."
  exit 0
fi
[[ ! -e "$RUNNER_DIR" && ! -L "$RUNNER_DIR" ]] ||
  fail "$RUNNER_DIR already exists but is not a recognized completed setup. It was left untouched."
[[ ! -e "$SERVICE_FILE" && ! -L "$SERVICE_FILE" ]] ||
  fail "$SERVICE_FILE already exists. It was left untouched."

host_name="$(uname -n)"
safe_host="$(printf '%s' "$host_name" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9-]+/-/g; s/^-+//; s/-+$//')"
[[ -n "$safe_host" ]] || safe_host="arch-host"
runner_name="cronos-arch-$safe_host"

printf '\nFirst generate a temporary runner token in GitHub:\n'
printf 'Repository: https://github.com/%s/settings/actions/runners/new\n' "$REPO"
printf 'Choose Linux and x64, then copy ONLY the token shown in the config command.\n'
printf 'The token expires after one hour and is entered invisibly below.\n\n'
registration_token=""
printf 'Paste the temporary runner token (input hidden): ' >/dev/tty
IFS= read -r -s registration_token </dev/tty
printf '\n' >/dev/tty
[[ -n "$registration_token" ]] || fail "no runner token was entered."

temp_dir="$(mktemp -d "${TMPDIR:-/tmp}/cronos-runner-setup.XXXXXXXX")"
cleanup() { rm -rf -- "$temp_dir"; }
trap cleanup EXIT

note "Resolving the latest stable official GitHub Actions runner release."
release_json="$(curl --fail --silent --show-error "$API_BASE/repos/actions/runner/releases/latest")" ||
  fail "could not retrieve the official runner release metadata."
release_tag="$(sed -nE 's/^[[:space:]]*"tag_name":[[:space:]]*"(v[0-9]+\.[0-9]+\.[0-9]+)".*/\1/p' <<<"$release_json" | head -n1)"
[[ "$release_tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] ||
  fail "the official runner release tag was missing or had an unexpected format."
release_version="${release_tag#v}"
asset_name="actions-runner-linux-x64-$release_version.tar.gz"

asset_digest="$(
  printf '%s\n' "$release_json" | awk -v wanted="$asset_name" '
    { json = json $0 }
    END {
      depth = 0
      in_string = 0
      escaped = 0
      for (i = 1; i <= length(json); i++) {
        ch = substr(json, i, 1)
        if (in_string) {
          if (escaped) escaped = 0
          else if (ch == "\\") escaped = 1
          else if (ch == "\"") in_string = 0
          continue
        }
        if (ch == "\"") {
          in_string = 1
        } else if (ch == "{") {
          depth++
          object_start[depth] = i
        } else if (ch == "}") {
          object_text = substr(json, object_start[depth], i - object_start[depth] + 1)
          name_match = 0
          if (match(object_text, /"name"[[:space:]]*:[[:space:]]*"[^"]+"/)) {
            name_value = substr(object_text, RSTART, RLENGTH)
            sub(/^.*:[[:space:]]*"/, "", name_value)
            sub(/"$/, "", name_value)
            name_match = (name_value == wanted)
          }
          if (name_match &&
              match(object_text, /"digest"[[:space:]]*:[[:space:]]*"sha256:[[:xdigit:]]+/)) {
            digest = substr(object_text, RSTART, RLENGTH)
            sub(/^.*sha256:/, "", digest)
            sub(/".*$/, "", digest)
            print digest
            exit
          }
          delete object_start[depth]
          depth--
        }
      }
    }
  '
)"
unset release_json
[[ "$asset_digest" =~ ^[[:xdigit:]]{64}$ ]] ||
  fail "GitHub did not publish a SHA-256 digest for $asset_name. Refusing an unverified download."

asset_path="$temp_dir/$asset_name"
asset_url="https://github.com/actions/runner/releases/download/$release_tag/$asset_name"
note "Downloading $asset_name."
curl --fail --location --proto '=https' --proto-redir '=https' --tlsv1.2 --connect-timeout 15 --max-time 900 --max-filesize 250000000 --silent --show-error "$asset_url" --output "$asset_path" ||
  fail "could not download the official runner archive."
printf '%s  %s\n' "$asset_digest" "$asset_path" | sha256sum --check --status ||
  fail "the runner archive SHA-256 did not match GitHub's published digest."

mkdir "$temp_dir/extracted"
tar -xzf "$asset_path" -C "$temp_dir/extracted" ||
  fail "the verified runner archive could not be extracted."
[[ -x "$temp_dir/extracted/config.sh" && -x "$temp_dir/extracted/run.sh" ]] ||
  fail "the verified runner archive is missing required setup files."

note "Checking runner runtime libraries."
if ldd "$temp_dir/extracted/bin/Runner.Listener" 2>&1 | grep -q 'not found'; then
  fail "the runner is missing one or more system libraries. Install the missing official Arch libraries and retry."
fi

note "Installing runner files into $RUNNER_DIR."
install -d -m 0700 "$RUNNER_DIR"
cp -a "$temp_dir/extracted/." "$RUNNER_DIR/"

note "Registering $runner_name with $REPO using label '$RUNNER_LABEL'."
if ! "$RUNNER_DIR/config.sh" \
  --unattended \
  --url "https://github.com/$REPO" \
  --token "$registration_token" \
  --name "$runner_name" \
  --labels "$RUNNER_LABEL" \
  --replace \
  --work "_work"; then
  unset registration_token
  fail "runner registration failed. The new runner directory was preserved; generate a fresh token in GitHub and retry after reviewing the error."
fi
unset registration_token

note "Creating the user-level systemd service."
install -d -m 0700 "$SERVICE_DIR"
service_temp="$temp_dir/$SERVICE_NAME"
cat >"$service_temp" <<'UNIT'
[Unit]
Description=cronos Arch GitHub Actions runner
After=default.target

[Service]
Type=simple
WorkingDirectory=%h/.local/share/cronos/actions-runner
ExecStart=%h/.local/share/cronos/actions-runner/run.sh
Restart=always
RestartSec=10
UMask=0077
NoNewPrivileges=yes

[Install]
WantedBy=default.target
UNIT
install -m 0600 "$service_temp" "$SERVICE_FILE"

systemctl --user daemon-reload ||
  fail "runner is registered, but systemd could not reload the user service manager."
systemctl --user enable --now "$SERVICE_NAME" ||
  fail "runner is registered, but its user service could not be enabled and started. Check: systemctl --user status $SERVICE_NAME"
systemctl --user is-active --quiet "$SERVICE_NAME" ||
  fail "runner service was enabled but is not active. Check: systemctl --user status $SERVICE_NAME"

note "Setup completed. '$runner_name' is active with label '$RUNNER_LABEL'."
note "This runner operates as your signed-in desktop account; jobs can access files readable by that account."
note "Only trusted pushes to main and manual dispatch use this machine. Pull-request workflows are intentionally disabled; never run untrusted pull-request code on this persistent desktop runner."
note "Service status: systemctl --user status $SERVICE_NAME"
