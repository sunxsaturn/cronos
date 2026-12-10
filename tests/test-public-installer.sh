#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
TMP="$(mktemp -d /tmp/cronos-public-installer-test.XXXXXXXX)"
trap 'rm -rf -- "$TMP"' EXIT
MOCK_REPO="$TMP/cronos-main"
BIN="$TMP/bin"
ARCHIVE="$TMP/cronos-test.tar.gz"
LOG="$TMP/installer.log"
mkdir -p "$MOCK_REPO/scripts" "$BIN"
: > "$MOCK_REPO/scripts/install-packages.sh"
fail() { printf 'Cronos public installer test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }
cat > "$MOCK_REPO/scripts/install-cronos.sh" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ "$#" -eq 1 && "$1" == "--apply" ]] || exit 87
[[ -t 0 && -t 1 ]] || exit 88
printf 'ARGS:%s\n' "$*" > "$CRONOS_PUBLIC_TEST_LOG"
printf 'MOCK_PUBLIC_INSTALLER_REACHED\n'
MOCK
cat > "$BIN/curl" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
output=""
while (($#)); do
  case "$1" in
    -o) output="$2"; shift 2 ;;
    *) shift ;;
  esac
done
[[ -n "$output" && -f "$CRONOS_PUBLIC_TEST_ARCHIVE" ]] || exit 22
cp -- "$CRONOS_PUBLIC_TEST_ARCHIVE" "$output"
MOCK
chmod +x "$BIN/curl"
tar -czf "$ARCHIVE" -C "$TMP" cronos-main
export PATH="$BIN:$PATH"
export CRONOS_PUBLIC_TEST_ARCHIVE="$ARCHIVE"
export CRONOS_PUBLIC_TEST_LOG="$LOG"
if bash "$ROOT/install.sh" >"$TMP/non-tty.out" 2>&1; then
  fail "a non-interactive invocation unexpectedly proceeded"
fi
grep -Fq "requires a terminal" "$TMP/non-tty.out" || fail "the non-interactive invocation did not explain the TTY requirement"
[[ ! -e "$LOG" ]] || fail "the staged installer ran without a terminal"
pass "non-interactive execution is refused before the staged installer is invoked"
set +e
python - "$ROOT/install.sh" <<'PY'
import os
import pty
import sys
script = sys.argv[1]
pid, terminal = pty.fork()
if pid == 0:
    os.execvpe("bash", ["bash", script], os.environ)
output = bytearray()
while True:
    try:
        chunk = os.read(terminal, 4096)
    except OSError:
        break
    if not chunk:
        break
    output.extend(chunk)
_, status = os.waitpid(pid, 0)
print(output.decode("utf-8", errors="replace"), end="")
if not os.WIFEXITED(status) or os.WEXITSTATUS(status) != 0:
    raise SystemExit(1)
if b"MOCK_PUBLIC_INSTALLER_REACHED" not in output:
    raise SystemExit("staged installer was not reached")
PY
python_status=$?
set -e
[[ "$python_status" -eq 0 ]] || fail "the public installer did not complete its mocked TTY bootstrap"
[[ -f "$LOG" ]] || fail "the staged installer did not write its test marker"
grep -Fq "ARGS:--apply" "$LOG" || fail "the public entry point did not invoke the staged installer in apply mode"
pass "the public entry point downloads, extracts, and invokes the staged installer through the controlling TTY"
printf '\nCronos public installer tests: PASS\n'
