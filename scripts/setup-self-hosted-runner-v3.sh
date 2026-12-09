#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

readonly REPO="sunxsaturn/cronos"
readonly RUNNER_LABEL="cronos-arch"
readonly RUNNER_DIR="${HOME:?HOME must be set}/.local/share/cronos/actions-runner"
readonly SERVICE_DIR="${HOME:?HOME must be set}/.config/systemd/user"
readonly SERVICE_FILE="$SERVICE_DIR/cronos-actions-runner.service"
readonly SERVICE_NAME="cronos-actions-runner.service"
readonly API_BASE="https://api.github.com"
readonly API_VERSION="2026-03-10"

fail() {
  printf 'cronos runner setup: ERROR: %s\n' "$*}" >&2
  exit 1
}

note() {
  printf 'cronos runner setup: %s\n' "$*}"
}

for command_name in curl tar sha256sum awk sed grep head cut tr mktemp chmod cp mkdir rm uname id ldd install systemctl; do
  command -v "$command_name" >/dev/null 2>&1 ||
    fail "required command '$command_name' is missing. No runner files were created."
done

[[ "$EUID" -ne 0 ]] || fail "run this command as your normal desktop user, not root."
[[ "$(uname -s)" == "Linux" ]] || fail "Linux is required."
[[ "$(uname -m)" == "x86_64" ]] || fail "this setup currently supports x86_64 only."
[[ -r /etc/os-release ]] || fail "/etc/os-release is unavailable."
# shellcheck disable=SC1091
source /etc/os-release
[[ "${ID:-}" == "arch" ]] || fail "this setup is intended for Arch Linux; detected ID='${ID:-unknown}'."
command -v pacman >/dev/null 2>&1 || fail "pacman is unavailable."
[[ -n "${HOME:-}" && -d "$HOME" && -w "$HOME" ]] ||
  fail "the current home directory is not writable."
[[ -r /dev/tty && -w /dev/tty ]] ||
  fail "an interactive terminal is required to enter the GitHub token securely."

systemctl --user show-environment >/dev/null 2>&1 ||
  fail "the systemd user manager is not reachable from this session. No runner files were created."

if [[ -f "$RUNNER_DIR/.runner" ]]; then
  note "A runner registration already exists at $RUNNER_DIR."
  systemctl --user enable --now "$SERVICE_NAME" ||
    fail "the existing runner is registered, but its user service could not be enabled and started."
  systemctl --user is-active --quiet "$SERVICE_NAME" ||
    fail "the existing runner service is not active. Check: systemctl --user status $SERVICE_NAME"
  note "The existing runner is online locally; no registration or runner files were changed."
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

temp_dir="$(mktemp -d "${TMPDIR:-/tmp}/cronos-runner-setup.XXXXXXXX")"
cleanup() { rm -rf -- "$temp_dir"; }
trap cleanup EXIT

printf '\nA fine-grained GitHub token is required once to register this machine.\n'
printf 'Create a token for ONLY %s with repository permission Administration: Read and write.\n' "$REPO"
printf 'Token settings: https://github.com/settings/personal-access-tokens/new\n'
printf 'The token is entered invisibly, used only for registration, and is not saved.\n\n'

pat=""
printf 'Paste the fine-grained token (input hidden): ' >/dev/tty
IFS= read -r -s pat </dev/tty
printf '\n' >/dev/tty
[[ -n "$pat" ]] || fail "no token was entered."

api_config="$temp_dir/api.curlrc"
printf 'header = "Authorization: Bearer %s"\n' "$pat" >"$api_config"
chmod 0600 "$api_config"
unset pat

note "Requesting a short-lived repository registration token."
token_response="$(
  curl --config "$api_config" --fail --silent --show-error \
    --request POST \
    --header 'Accept: application/vnd.github+json' \
    --header "X-GitHub-Api-Version: $API_VERSION" \
    "$API_BASE/repos/$REPO/actions/runners/registration-token"
)" || fail "GitHub rejected the registration-token request. Check Administration: Read and write access for $REPO and repository administrator access."
rm -f -- "$api_config"

registration_token="$(sed -nE 's/^[[:space:]]*"token":[[:space:]]*"([^"]+)".*/\1/p' <<<"$token_response" | head -n1)"
unset token_response
[[ -n "$registration_token" && "$registration_token" != "null" ]] ||
  fail "GitHub did not return a registration token."

note "Resolving the latest stable official GitHub Actions runner release."
release_json="$(curl --fail --silent --show-error "$API_BASE/repos/actions/runner/releases/latest")" ||
  fail "could not retrieve the official runner release metadata."
release_tag="$(sed -nE 's/^[[:space:]]*"tag_name":[[:space:]]*"(v[0-9]+\.[0-9]+\.[0-9]+)".*/\1/p' <<<"$release_json" | head -n1)"
[[ "$release_tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] ||
  fail "the official runner release tag was missing or had an unexpected format."
release_version="${release_tag#v}"
asset_name="actions-runner-linux-x64-$release_version.tar.gz"

asset_metadata="$(
  awk -v wanted="$asset_name" '
    index($0, "\"name\": \"" wanted "\"") { in_asset=1; next }
    in_asset && /"digest":/ { print; exit }
    in_asset && /^[[:space:]]*},?[[:space:]]*$/ { exit }
  ' <<<"$release_json"
)"
asset_digest="$(sed -nE 's/.*"digest":[[:space:]]*"sha256:([[:xdigit:]]{64})".*/\1/p' <<<"$asset_metadata" | head -n1)"
unset asset_metadata
[[ "$asset_digest" =~ ^[[:xdigit:]]{64}$ ]] ||
  fail "GitHub did not publish a SHA-256 digest for $asset_name. Refusing an unverified download."

asset_path="$temp_dir/$asset_name"
asset_url="https://github.com/actions/runner/releases/download/$release_tag/$asset_name"
note "Downloading $asset_name."
curl --fail --location --silent --show-error "$asset_url" --output "$asset_path" ||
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
  --work "_work"; then
  unset registration_token
  fail "runner registration failed. The newly created runner directory was preserved; no existing runner was changed."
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
note "Only trusted pushes to main use this machine. Pull requests remain on GitHub-hosted runners."
note "Service status: systemctl --user status $SERVICE_NAME"
