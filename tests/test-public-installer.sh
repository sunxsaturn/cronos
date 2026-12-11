#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
TMP="$(mktemp -d /tmp/cronos-public-installer-test.XXXXXXXX)"
trap 'rm -rf -- "$TMP"' EXIT
EXPECTED_SHA="0123456789abcdef0123456789abcdef01234567"
MAIN_SHA="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
MOCK_REPO="$TMP/cronos-$EXPECTED_SHA"
BIN="$TMP/bin"
ARCHIVE="$TMP/cronos-test.tar.gz"
LOG="$TMP/installer.log"
REQUESTS="$TMP/requests.log"
mkdir -p "$MOCK_REPO/scripts" "$BIN" "$TMP/home"
fail() { printf 'Cronos public installer test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }
cat > "$MOCK_REPO/scripts/install-cronos.sh" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ "$#" -eq 2 && "$1" == "--apply" && "$2" == "--yes" ]] || exit 87
[[ "${CRONOS_INSTALLER_APPROVED:-0}" == "1" ]] || exit 88
[[ -t 0 && -t 1 ]] || exit 89
[[ "$CRONOS_SOURCE_REVISION" == "$CRONOS_PUBLIC_TEST_EXPECTED_SHA" || "$CRONOS_SOURCE_REVISION" == "$CRONOS_PUBLIC_TEST_MAIN_SHA" ]] || exit 89
REVISION_PATH="$(/usr/bin/dirname "$0")/../.cronos-source-revision"
[[ -f "$REVISION_PATH" && ! -L "$REVISION_PATH" ]] || exit 90
[[ "$(<"$REVISION_PATH")" == "$CRONOS_SOURCE_REVISION" ]] || exit 91
printf 'ARGS:%s REVISION:%s\n' "$*" "$CRONOS_SOURCE_REVISION" > "$CRONOS_PUBLIC_TEST_LOG"
printf 'MOCK_PUBLIC_INSTALLER_REACHED\n'
MOCK
: > "$MOCK_REPO/scripts/install-packages.sh"
cat > "$BIN/curl" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
output=""
url=""
while (($#)); do
  case "$1" in
    -o) output="$2"; shift 2 ;;
    http://*|https://*) url="$1"; shift ;;
    *) shift ;;
  esac
done
printf '%s\n' "$url" >> "$CRONOS_PUBLIC_TEST_REQUESTS"
[[ -n "$output" && -n "$url" ]] || exit 22
case "$url" in
  https://api.github.com/repos/sunxsaturn/cronos/commits/main)
    printf '{"sha":"%s"}\n' "$CRONOS_PUBLIC_TEST_MAIN_SHA" > "$output"
    ;;
  https://api.github.com/repos/sunxsaturn/cronos/actions/runs?*)
    cat > "$output" <<JSON
{"workflow_runs":[{"path":".github/workflows/ci.yml","head_branch":"main","head_sha":"$CRONOS_PUBLIC_TEST_MAIN_SHA","event":"push","status":"completed","conclusion":"$CRONOS_PUBLIC_TEST_CI_CONCLUSION","run_attempt":1,"run_number":999,"created_at":"2026-12-10T18:00:00Z","updated_at":"2026-12-10T18:00:00Z"}]}
JSON
    ;;
  https://codeload.github.com/sunxsaturn/cronos/tar.gz/$CRONOS_PUBLIC_TEST_EXPECTED_SHA)
    cp -- "$CRONOS_PUBLIC_TEST_ARCHIVE" "$output"
    ;;
  https://codeload.github.com/sunxsaturn/cronos/tar.gz/$CRONOS_PUBLIC_TEST_MAIN_SHA)
    cp -- "$CRONOS_PUBLIC_TEST_MAIN_ARCHIVE" "$output"
    ;;
  *) printf 'unexpected URL: %s\n' "$url" >&2; exit 23 ;;
esac
MOCK
chmod +x "$BIN/curl"
tar -czf "$ARCHIVE" -C "$TMP" "cronos-$EXPECTED_SHA"
mkdir -p "$TMP/cronos-$MAIN_SHA"
cp -a "$MOCK_REPO/." "$TMP/cronos-$MAIN_SHA/"
tar -czf "$TMP/cronos-main-test.tar.gz" -C "$TMP" "cronos-$MAIN_SHA"
export PATH="$BIN:$PATH"
export HOME="$TMP/home"
unset XDG_STATE_HOME || true
export CRONOS_PUBLIC_TEST_ARCHIVE="$ARCHIVE"
export CRONOS_PUBLIC_TEST_MAIN_ARCHIVE="$TMP/cronos-main-test.tar.gz"
export CRONOS_PUBLIC_TEST_LOG="$LOG"
export CRONOS_PUBLIC_TEST_REQUESTS="$REQUESTS"
export CRONOS_PUBLIC_TEST_EXPECTED_SHA="$EXPECTED_SHA"
export CRONOS_PUBLIC_TEST_MAIN_SHA="$EXPECTED_SHA"
PYTHON_FOR_TEST="$(command -v python)"
run_in_pty() {
  local expected="$1"
  local input="${2:-}"
  "$PYTHON_FOR_TEST" - "$ROOT/install.sh" "$expected" "$input" <<'PY'
import os, pty, select, signal, sys, time
script, expected, input_data = sys.argv[1], int(sys.argv[2]), sys.argv[3]
pid, terminal = pty.fork()
if pid == 0:
    os.execvpe("bash", ["bash", script], os.environ)
output = bytearray()
input_sent = not bool(input_data)
deadline = time.monotonic() + 30
while True:
    ready, _, _ = select.select([terminal], [], [], 0.25)
    if not ready:
        if time.monotonic() >= deadline:
            try:
                os.kill(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            raise SystemExit("installer PTY timed out; captured output:\\n" + output.decode("utf-8", errors="replace"))
        continue
    try:
        chunk = os.read(terminal, 4096)
    except OSError:
        break
    if not chunk:
        break
    output.extend(chunk)
    if not input_sent and b"Install the missing bootstrap tools?" in output:
        os.write(terminal, (input_data + "\n").encode("utf-8"))
        input_sent = True
_, status = os.waitpid(pid, 0)
text = output.decode("utf-8", errors="replace")
print(text, end="")
actual = os.WEXITSTATUS(status) if os.WIFEXITED(status) else 128
if actual != expected:
    raise SystemExit(f"expected exit status {expected}, got {actual}")
if expected == 0 and "MOCK_PUBLIC_INSTALLER_REACHED" not in text:
    raise SystemExit("staged installer was not reached")
PY
}
if bash "$ROOT/install.sh" >"$TMP/non-tty.out" 2>&1; then
  fail "a non-interactive invocation unexpectedly proceeded"
fi
grep -Fq "requires a terminal" "$TMP/non-tty.out" || fail "the non-interactive invocation did not explain the TTY requirement"
[[ ! -e "$LOG" ]] || fail "the staged installer ran without a terminal"
pass "non-interactive execution is refused before GitHub or installer access"
export CRONOS_PUBLIC_TEST_CI_CONCLUSION=failure
run_in_pty 1 > "$TMP/ci-fail.out" 2>&1 ||
  fail "the public installer did not fail closed for a revision without successful CI"
grep -Fq "latest CI attempt" "$TMP/ci-fail.out" || fail "CI failure was not reported"
! grep -Fq "codeload.github.com" "$REQUESTS" || fail "source archive was downloaded before CI verification"
[[ ! -e "$LOG" ]] || fail "the staged installer ran despite failed CI"
pass "the public installer blocks revisions without successful exact-commit CI"
export CRONOS_PUBLIC_TEST_CI_CONCLUSION=success
if ! run_in_pty 0 > "$TMP/success.out" 2>&1; then
  cat "$TMP/success.out" >&2
  fail "verified public installer invocation failed"
fi
grep -Fq "Verified successful Cronos CI run #999" "$TMP/success.out" || fail "successful exact-revision CI was not reported"
grep -Fq "Pinned and CI-verified source revision: $EXPECTED_SHA" "$TMP/success.out" || fail "pinned source revision was not reported"
grep -Fq "CRONOS INSTALLATION COMPLETE" "$TMP/success.out" || fail "the installer did not show a clear completion message"
grep -Fq "You may now safely reboot your computer" "$TMP/success.out" || fail "the installer did not tell the user they can reboot"
grep -Fq "REVISION:$EXPECTED_SHA" "$LOG" || fail "the exact source revision was not passed to the staged installer"
grep -Fq "codeload.github.com/sunxsaturn/cronos/tar.gz/$EXPECTED_SHA" "$REQUESTS" ||
  fail "the source archive was not downloaded by immutable commit SHA"
pass "the public entry point verifies CI, downloads the pinned archive, and passes the revision to the orchestrator"

mkdir -p "$HOME/.local/state/cronos/installer"
printf '%s\n' "$EXPECTED_SHA" > "$HOME/.local/state/cronos/installer/source-revision"
export CRONOS_PUBLIC_TEST_MAIN_SHA="$EXPECTED_SHA"
: > "$REQUESTS"
run_in_pty 0 > "$TMP/resume.out" 2>&1 || fail "resume with the original pinned commit failed"
grep -Fq "Found an installation pinned to the current main revision $EXPECTED_SHA" "$TMP/resume.out" || fail "the original source revision was not selected for resume"
grep -Fq "commits/main" "$REQUESTS" || fail "resume did not verify whether a newer main revision is available"
grep -Fq "codeload.github.com/sunxsaturn/cronos/tar.gz/$EXPECTED_SHA" "$REQUESTS" ||
  fail "resume did not download the original immutable source archive"
pass "resume automatically reuses the original SHA after main advances"

# A newer verified revision may safely repair a system whose install stages
# already completed. Known markers are preserved; unknown markers still fail.
mkdir -p "$HOME/.local/state/cronos/installer/completed"
for marker in packages runtime-packages timeshift-config pre-desktop-snapshot base-services storage firewall sddm-theme user-config dms-session flatpak sddm-enable complete; do
  : > "$HOME/.local/state/cronos/installer/completed/$marker.done"
done
export CRONOS_PUBLIC_TEST_MAIN_SHA="$MAIN_SHA"
: > "$REQUESTS"
run_in_pty 0 > "$TMP/migration.out" 2>&1 || {
  cat "$TMP/migration.out" >&2
  fail "migration with completed system stages was refused"
}
grep -Fq "All recognized completed stages will be preserved and skipped" "$TMP/migration.out" ||
  fail "stage-preserving migration was not reported"
grep -Fq "codeload.github.com/sunxsaturn/cronos/tar.gz/$MAIN_SHA" "$REQUESTS" ||
  fail "new immutable source archive was not retrieved"
[[ "$(<"$HOME/.local/state/cronos/installer/source-revision")" == "$MAIN_SHA" ]] ||
  fail "the verified revision was not recorded after migration"
for marker in packages runtime-packages timeshift-config pre-desktop-snapshot base-services storage firewall sddm-theme user-config dms-session flatpak sddm-enable complete; do
  [[ -f "$HOME/.local/state/cronos/installer/completed/$marker.done" ]] ||
    fail "completed stage marker was deleted during migration: $marker"
done
pass "existing install stages remain intact while a verified newer revision can run targeted recovery"

# Exercise the install.sh-owned bootstrap with tar and Python absent from PATH.
MINIMAL_BIN="$TMP/minimal-bin"
mkdir -p "$MINIMAL_BIN"
for tool in bash env cat chmod cp grep ln mkdir mktemp rm dirname mv gzip; do
  ln -s "$(command -v "$tool")" "$MINIMAL_BIN/$tool"
done
ln -s "$BIN/curl" "$MINIMAL_BIN/curl"
cat > "$MINIMAL_BIN/sudo" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
case "${1:-}" in
  -v) printf 'MOCK_SUDO_VALIDATE\\n' >&2; exit 0 ;;
  pacman) shift; exec "${CRONOS_PUBLIC_TEST_MINIMAL_BIN:?}/pacman" "$@" ;;
  *) printf 'unexpected mocked sudo invocation: %s\\n' "$*" >&2; exit 88 ;;
esac
MOCK
cat > "$MINIMAL_BIN/pacman" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf 'MOCK_PACMAN_ARGS:%s\\n' "$*" >&2
[[ "$1" == "--config" && -r "$2" ]] || exit 80
config="$2"
shift 2
[[ "$*" == "--sync --refresh --sysupgrade --needed --noconfirm tar python" ]] || exit 81
for repo in core extra multilib; do
  grep -Fqx "[$repo]" "$config" || exit 82
  grep -Fqx "Include = /etc/pacman.d/mirrorlist" "$config" || exit 83
done
ln -s "$CRONOS_PUBLIC_TEST_REAL_TAR" "$CRONOS_PUBLIC_TEST_MINIMAL_BIN/tar"
ln -s "$CRONOS_PUBLIC_TEST_REAL_PYTHON" "$CRONOS_PUBLIC_TEST_MINIMAL_BIN/python"
printf 'mock official-only prerequisite transaction passed\\n'
MOCK
chmod +x "$MINIMAL_BIN/sudo" "$MINIMAL_BIN/pacman"
export CRONOS_PUBLIC_TEST_MINIMAL_BIN="$MINIMAL_BIN"
export CRONOS_PUBLIC_TEST_REAL_TAR="$(command -v tar)"
export CRONOS_PUBLIC_TEST_REAL_PYTHON="$PYTHON_FOR_TEST"
export CRONOS_PUBLIC_TEST_MAIN_SHA="$EXPECTED_SHA"
if ! PATH="$MINIMAL_BIN" run_in_pty 0 > "$TMP/bootstrap-missing-tools.out" 2>&1; then
  cat "$TMP/bootstrap-missing-tools.out" >&2
  fail "install.sh did not bootstrap tar/Python on a minimal PATH"
fi
grep -Fq "tar and/or Python is missing" "$TMP/bootstrap-missing-tools.out" ||
  fail "missing prerequisite bootstrap was not reported"
! grep -Fq "Install the missing bootstrap tools?" "$TMP/bootstrap-missing-tools.out" ||
  fail "the bootstrap still requested manual confirmation"
[[ -L "$MINIMAL_BIN/tar" && -L "$MINIMAL_BIN/python" ]] ||
  fail "Pacman bootstrap did not provide tar and Python"
grep -Fq "MOCK_PUBLIC_INSTALLER_REACHED" "$TMP/bootstrap-missing-tools.out" ||
  fail "installer did not continue after prerequisite bootstrap"
pass "missing tar/Python are bootstrapped through an official-only full-upgrade transaction before extraction"

printf '\nCronos public installer tests: PASS\n'
