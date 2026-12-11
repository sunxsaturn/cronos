#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
fail() { printf 'cronos public installer: ERROR: %s\n' "$*" >&2; exit 1; }
say() { printf 'cronos public installer: %s\n' "$*"; }

[[ "$EUID" -ne 0 ]] || fail "run as the intended desktop user, not root."
[[ -t 1 && -r /dev/tty ]] || fail "the public installer requires a terminal. Run the command directly in your terminal."
for required in curl mktemp mkdir rm chmod dirname mv; do
  command -v "$required" >/dev/null 2>&1 || fail "required bootstrap command '$required' is missing. curl is inherently required to retrieve install.sh; use the documented Pacman wrapper when curl is absent."
done

# curl is required to start curl|bash. Bootstrap all later prerequisites.
if ! command -v tar >/dev/null 2>&1 || ! command -v python >/dev/null 2>&1; then
  command -v pacman >/dev/null 2>&1 || fail "pacman is unavailable; cannot bootstrap tar/Python."
  [[ -r /etc/pacman.d/mirrorlist ]] || fail "the official Arch mirrorlist is missing or unreadable."
  if ! command -v sudo >/dev/null 2>&1 && ! command -v su >/dev/null 2>&1; then
    fail "neither sudo nor su is available to bootstrap tar/Python."
  fi
  BOOTSTRAP_CONF="$(mktemp /tmp/cronos-bootstrap-pacman.XXXXXXXX)" ||
    fail "could not create a temporary official-only Pacman configuration."
  trap 'rm -f -- "$BOOTSTRAP_CONF"' EXIT
  cat > "$BOOTSTRAP_CONF" <<'PACMAN'
[options]
Architecture = auto
SigLevel = Required DatabaseOptional
LocalFileSigLevel = Optional

[core]
Include = /etc/pacman.d/mirrorlist

[extra]
Include = /etc/pacman.d/mirrorlist

[multilib]
Include = /etc/pacman.d/mirrorlist
PACMAN
  chmod 0644 "$BOOTSTRAP_CONF"
  say "tar and/or Python is missing. Automatically bootstrapping it with a full official-repository Arch upgrade."
  if command -v sudo >/dev/null 2>&1 && sudo -v; then
    sudo pacman --config "$BOOTSTRAP_CONF" --sync --refresh --sysupgrade --needed --noconfirm tar python ||
      fail "official tar/Python bootstrap failed."
  elif command -v su >/dev/null 2>&1; then
    su -c "pacman --config '$BOOTSTRAP_CONF' --sync --refresh --sysupgrade --needed --noconfirm tar python" root ||
      fail "official tar/Python bootstrap failed."
  else
    fail "no working root-authentication path is available."
  fi
  rm -f -- "$BOOTSTRAP_CONF"
  trap - EXIT
fi
for required in tar python; do
  command -v "$required" >/dev/null 2>&1 || fail "the prerequisite transaction completed but '$required' is still unavailable."
done

WORK_DIR="$(mktemp -d /tmp/cronos-public-installer.XXXXXXXX)"
cleanup() { rm -rf -- "$WORK_DIR"; }
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
SOURCE_DIR="$WORK_DIR/source"
ARCHIVE="$WORK_DIR/cronos-main.tar.gz"
COMMIT_JSON="$WORK_DIR/commit.json"
RUNS_JSON="$WORK_DIR/runs.json"
mkdir -m 700 -- "$SOURCE_DIR"

# A failed install must resume the original source even after main advances.
REVISION_FILE="$(python - <<'PY'
import os
home = os.path.realpath(os.environ.get("HOME", ""))
if not home:
    raise SystemExit("HOME is unavailable.")
state = os.environ.get("XDG_STATE_HOME") or os.path.join(home, ".local", "state")
if not os.path.isabs(state):
    raise SystemExit("XDG_STATE_HOME must be absolute.")
state = os.path.realpath(state)
try:
    if os.path.commonpath((home, state)) != home:
        raise SystemExit("XDG_STATE_HOME resolves outside HOME.")
except ValueError:
    raise SystemExit("XDG_STATE_HOME resolves outside HOME.")
print(os.path.join(state, "cronos", "installer", "source-revision"))
PY
)" || fail "could not resolve the safe installer state path."

STORED_REVISION=""
if [[ -e "$REVISION_FILE" || -L "$REVISION_FILE" ]]; then
  [[ -f "$REVISION_FILE" && ! -L "$REVISION_FILE" ]] ||
    fail "the stored installer source revision is not a regular file; it was preserved."
  STORED_REVISION="$(<"$REVISION_FILE")"
  [[ "$STORED_REVISION" =~ ^[0-9a-f]{40}$ ]] ||
    fail "the stored installer source revision is invalid; it was preserved."
fi

say "Resolving the current main-branch commit from GitHub."
if ! curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 15 --max-time 120 \
  -H 'Accept: application/vnd.github+json' -H 'X-GitHub-Api-Version: 2022-11-28' \
  -o "$COMMIT_JSON" "https://api.github.com/repos/sunxsaturn/cronos/commits/main"; then
  fail "could not resolve the Cronos main-branch commit."
fi
LATEST_REVISION="$(python - "$COMMIT_JSON" <<'PY'
import json, re, sys
try:
    with open(sys.argv[1], encoding="utf-8") as stream:
        value = json.load(stream)
    sha = value.get("sha", "")
except (OSError, json.JSONDecodeError) as exc:
    raise SystemExit(f"invalid GitHub commit metadata: {exc}")
if not isinstance(sha, str) or not re.fullmatch(r"[0-9a-f]{40}", sha):
    raise SystemExit("GitHub did not return a valid 40-character commit SHA.")
print(sha)
PY
)" || fail "GitHub returned invalid commit metadata."

SOURCE_REVISION="$LATEST_REVISION"
MIGRATE_INSTALL_STATE=0
if [[ -n "$STORED_REVISION" && "$STORED_REVISION" != "$LATEST_REVISION" ]]; then
  STATE_DIR="$(dirname -- "$REVISION_FILE")"
  MARKER_DIR="$STATE_DIR/completed"
  [[ ! -L "$STATE_DIR" && ! -L "$MARKER_DIR" ]] ||
    fail "installer state contains a symlink; it was preserved."
  if [[ -e "$MARKER_DIR" ]]; then
    [[ -d "$MARKER_DIR" ]] || fail "installer completion-marker path is not a directory; it was preserved."
    shopt -s nullglob
    existing_markers=("$MARKER_DIR"/*.done)
    shopt -u nullglob
    for marker in "${existing_markers[@]}"; do
      [[ -f "$marker" && ! -L "$marker" ]] ||
        fail "installer completion marker is not a regular file; it was preserved: $marker"
      marker_name="${marker##*/}"
      case "$marker_name" in
        packages.done|runtime-packages.done|timeshift-config.done|pre-desktop-snapshot.done|base-services.done|storage.done|firewall.done|sddm-theme.done|user-config.done|dms-session.done|flatpak.done|sddm-enable.done|sddm-repair.done|complete.done) ;;
        *) fail "unknown installer completion marker under $STORED_REVISION; it was preserved: $marker" ;;
      esac
    done
  fi
  say "A newer Cronos revision is available. All recognized completed stages will be preserved and skipped; only new stages and the guarded graphical-boot repair will run after exact-commit CI verification."
  MIGRATE_INSTALL_STATE=1
elif [[ -n "$STORED_REVISION" ]]; then
  say "Found an installation pinned to the current main revision $STORED_REVISION."
fi

say "Verifying that this exact revision has a successful owner-machine CI run: $SOURCE_REVISION"
if ! curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 15 --max-time 120 \
  -H 'Accept: application/vnd.github+json' -H 'X-GitHub-Api-Version: 2022-11-28' \
  -o "$RUNS_JSON" "https://api.github.com/repos/sunxsaturn/cronos/actions/runs?head_sha=$SOURCE_REVISION&per_page=100"; then
  fail "could not verify CI for the pinned Cronos revision; installation is blocked."
fi
if ! python - "$RUNS_JSON" "$SOURCE_REVISION" <<'PY'
import json, sys
path, expected = sys.argv[1:3]
try:
    with open(path, encoding="utf-8") as stream:
        payload = json.load(stream)
except (OSError, json.JSONDecodeError) as exc:
    raise SystemExit(f"invalid GitHub Actions response: {exc}")
runs = payload.get("workflow_runs") if isinstance(payload, dict) else None
if not isinstance(runs, list):
    raise SystemExit("GitHub Actions response has no workflow_runs list.")
matches = [
    run for run in runs
    if isinstance(run, dict)
    and run.get("head_sha") == expected
    and run.get("path") == ".github/workflows/ci.yml"
    and run.get("head_branch") == "main"
    and run.get("event") in {"push", "workflow_dispatch"}
    and run.get("status") == "completed"
]
if not matches:
    raise SystemExit("no completed Cronos CI run exists for this exact main-branch commit.")
latest = max(matches, key=lambda run: (str(run.get("created_at") or ""), int(run.get("run_attempt") or 0), str(run.get("updated_at") or "")))
if latest.get("conclusion") != "success":
    raise SystemExit("the latest CI attempt for this exact commit did not succeed; installation is blocked.")
print(f"Verified successful Cronos CI run #{latest.get('run_number')} (attempt {latest.get('run_attempt')}).")
PY
then
  fail "the exact Cronos revision has not passed CI; no installation stage was started."
fi

if [[ "$MIGRATE_INSTALL_STATE" -eq 1 ]]; then
  STATE_DIR="$(dirname -- "$REVISION_FILE")"
  MARKER_DIR="$STATE_DIR/completed"
  revision_temp="$(mktemp "$STATE_DIR/.source-revision.XXXXXXXX")" ||
    fail "could not stage the verified revision migration."
  printf '%s\n' "$SOURCE_REVISION" > "$revision_temp"
  chmod 0600 "$revision_temp"
  mv -fT -- "$revision_temp" "$REVISION_FILE" ||
    { rm -f -- "$revision_temp"; fail "could not atomically update the installer revision."; }
  say "Safely migrated installer state to $SOURCE_REVISION. Existing successful stages and their markers remain untouched."
fi

say "Downloading the immutable source archive for the verified commit."
ARCHIVE_URL="https://codeload.github.com/sunxsaturn/cronos/tar.gz/$SOURCE_REVISION"
if ! curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 15 --max-time 900 \
  --max-filesize 25000000 -o "$ARCHIVE" "$ARCHIVE_URL"; then
  fail "could not download the pinned Cronos source archive from GitHub."
fi

python - "$ARCHIVE" "$SOURCE_REVISION" <<'PY'
import pathlib, sys, tarfile
archive, sha = sys.argv[1:3]
root = f"cronos-{sha}"
prefix = root + "/"
try:
    with tarfile.open(archive, "r:gz") as stream:
        members = stream.getmembers()
except (OSError, tarfile.TarError) as exc:
    raise SystemExit(f"invalid GitHub source archive: {exc}")
if not members:
    raise SystemExit("GitHub source archive is empty.")
for member in members:
    name = pathlib.PurePosixPath(member.name)
    if member.name.startswith("/") or ".." in name.parts:
        raise SystemExit(f"unsafe source archive path: {member.name!r}")
    is_root = member.name.rstrip("/") == root
    if is_root:
        if not member.isdir():
            raise SystemExit(f"archive root is not a directory: {member.name!r}")
    elif not member.name.startswith(prefix):
        raise SystemExit(f"archive member escaped its expected root: {member.name!r}")
    if not (member.isdir() or member.isfile()):
        raise SystemExit(f"unsupported link or special file in source archive: {member.name!r}")
PY
tar -tzf "$ARCHIVE" >/dev/null 2>&1 || fail "the downloaded GitHub archive is not a valid gzip tar archive."
if ! tar --extract --gzip --file "$ARCHIVE" --directory "$SOURCE_DIR" --strip-components=1 --no-same-owner --no-same-permissions; then
  fail "could not safely extract the pinned Cronos source archive."
fi
printf '%s\n' "$SOURCE_REVISION" > "$SOURCE_DIR/.cronos-source-revision"
chmod 0400 "$SOURCE_DIR/.cronos-source-revision"
INSTALLER="$SOURCE_DIR/scripts/install-cronos.sh"
[[ -f "$INSTALLER" && ! -L "$INSTALLER" ]] || fail "the staged Cronos orchestrator is missing or unsafe."
[[ -f "$SOURCE_DIR/scripts/install-packages.sh" && ! -L "$SOURCE_DIR/scripts/install-packages.sh" ]] || fail "the staged official package bootstrap is missing or unsafe."

say "Development/pre-release installer: clean-install and graphical acceptance remain release gates."
say "Pinned and CI-verified source revision: $SOURCE_REVISION"
say "All fixed installation confirmations are automatic; administrator authentication may still request your password."
say "Completed-stage markers are bound to this exact revision; resume automatically reuses the stored SHA."
if CRONOS_INSTALLER_APPROVED=1 CRONOS_SOURCE_REVISION="$SOURCE_REVISION" bash "$INSTALLER" --apply --yes </dev/tty; then
  say "the staged Cronos installer completed successfully."
  printf '\n============================================================\n'
  printf ' CRONOS INSTALLATION COMPLETE\n'
  printf ' You may now safely reboot your computer to enter Cronos.\n'
  printf '============================================================\n\n'
  exit 0
else
  status=$?
  say "the staged installer exited with status $status; its log and revision-bound completed-stage markers are retained under your user state directory."
  exit "$status"
fi
