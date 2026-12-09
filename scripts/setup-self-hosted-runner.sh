#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

readonly REPO="sunxsaturn/cronos"
readonly RUNNER_USER="cronos-runner"
readonly RUNNER_HOME="/var/lib/cronos-runner"
readonly RUNNER_DIR="/opt/cronos-actions-runner"
readonly RUNNER_LABEL="cronos-arch"
readonly API_BASE="https://api.github.com"
readonly API_VERSION="2026-03-10"

fail() {
  printf 'cronos runner setup: ERROR: %s\n' "$*" >&2
  exit 1
}

note() {
  printf 'cronos runner setup: %s\n' "$*"
}

for command_name in curl tar sha256sum awk sed grep head cut tr mktemp chmod cp hostname getent useradd install systemctl sudo ldd; do
  command -v "$command_name" >/dev/null 2>&1 || fail "required command '$command_name' is missing. No runner files or accounts were created."
done

[[ "$EUID" -ne 0 ]] || fail "run this command as your normal desktop user, not root."
[[ "$(uname -s)" == "Linux" ]] || fail "Linux is required."
[[ "$(uname -m)" == "x86_64" ]] || fail "this setup currently supports x86_64 only."
[[ -r /etc/os-release ]] || fail "/etc/os-release is unavailable."
# shellcheck disable=SC1091
source /etc/os-release
[[ "${ID:-}" == "arch" ]] || fail "this setup is intended for Arch Linux; detected ID='${ID:-unknown}'."
command -v pacman >/dev/null 2>&1 || fail "pacman is unavailable."
command -v systemctl >/dev/null 2>&1 || fail "systemd is required."

if [[ -f "$RUNNER_DIR/.runner" ]]; then
  note "A runner is already configured at $RUNNER_DIR."
  sudo "$RUNNER_DIR/svc.sh" status || true
  note "No files, accounts, or runner registrations were changed."
  exit 0
fi
[[ ! -e "$RUNNER_DIR" && ! -L "$RUNNER_DIR" ]] ||
  fail "$RUNNER_DIR already exists but is not a recognized completed setup. It was left untouched."
[[ ! -e /etc/systemd/system/actions.runner.sunxsaturn-cronos.*.service ]] ||
  fail "a cronos runner service already exists. Inspect it before attempting another registration."

sudo -v || fail "sudo authentication failed."

host_name="$(hostname -s 2>/dev/null || hostname)"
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
if [[ ! -r /dev/tty ]]; then
  fail "an interactive terminal is required to enter the GitHub token securely."
fi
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
)" || fail "GitHub rejected the registration-token request. Check that the fine-grained token has Administration: Read and write for $REPO and that your account has repository admin access."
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
  fail "GitHub did not publish a SHA-256 digest for $asset_name. Refusing an unverified runner download."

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
[[ -x "$temp_dir/extracted/config.sh" && -x "$temp_dir/extracted/svc.sh" ]] ||
  fail "the verified runner archive is missing required setup files."

note "Checking runtime libraries before installation."
if ldd "$temp_dir/extracted/bin/Runner.Listener" 2>&1 | grep -q 'not found'; then
  fail "the runner is missing one or more system libraries. No runner service was installed; install the missing official Arch libraries and retry."
fi

if getent passwd "$RUNNER_USER" >/dev/null 2>&1; then
  account_record="$(getent passwd "$RUNNER_USER")"
  account_home="$(cut -d: -f6 <<<"$account_record")"
  account_shell="$(cut -d: -f7 <<<"$account_record")"
  [[ "$account_home" == "$RUNNER_HOME" && "$account_shell" == "/usr/bin/nologin" ]] ||
    fail "the existing '$RUNNER_USER' account does not match the expected isolated service account. It was left untouched."
else
  note "Creating a restricted service account ($RUNNER_USER) with no login shell and no sudo access."
  sudo useradd --system --user-group --create-home --home-dir "$RUNNER_HOME" --shell /usr/bin/nologin "$RUNNER_USER"
  sudo chmod 0750 "$RUNNER_HOME"
fi

note "Installing the runner files in a project-specific directory. Existing runner directories are not touched."
sudo install -d -o "$RUNNER_USER" -g "$RUNNER_USER" -m 0750 "$RUNNER_DIR"
sudo cp -a "$temp_dir/extracted/." "$RUNNER_DIR/"
sudo chown -R "$RUNNER_USER:$RUNNER_USER" "$RUNNER_DIR"

note "Registering $runner_name with $REPO using the custom label '$RUNNER_LABEL'."
if ! sudo -u "$RUNNER_USER" -- "$RUNNER_DIR/config.sh" \
  --unattended \
  --url "https://github.com/$REPO" \
  --token "$registration_token" \
  --name "$runner_name" \
  --labels "$RUNNER_LABEL" \
  --work "_work"; then
  unset registration_token
  fail "runner registration failed. The runner directory was preserved for inspection; no existing runner was changed."
fi
unset registration_token

note "Installing and starting the systemd service as the unprivileged $RUNNER_USER account."
sudo "$RUNNER_DIR/svc.sh" install "$RUNNER_USER" ||
  fail "runner registration succeeded, but systemd service installation failed. The registration and files were preserved."
sudo "$RUNNER_DIR/svc.sh" start ||
  fail "runner service installation succeeded, but the service did not start. Check 'sudo $RUNNER_DIR/svc.sh status'."

note "Setup completed. The machine is registered as '$runner_name' with label '$RUNNER_LABEL'."
note "The runner service has no sudo access and cannot read your normal home directory."
note "Pull-request workflows remain on GitHub-hosted runners; only trusted pushes to main use this machine."
note "To inspect later: sudo $RUNNER_DIR/svc.sh status"
