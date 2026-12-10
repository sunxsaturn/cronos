#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
TMP="$(mktemp -d /tmp/cronos-bootstrap-wrapper-test.XXXXXXXX)"
trap 'rm -rf -- "$TMP"' EXIT
MINIMAL_BIN="$TMP/bin"
WRAPPER="$TMP/README-bootstrap.sh"
mkdir -m 0700 -- "$MINIMAL_BIN"

fail() { printf 'Outer bootstrap test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

# Extract and execute the exact documented command rather than a copied variant.
python - "$ROOT/README.md" "$WRAPPER" <<'PY'
import pathlib, sys
readme = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
start = readme.index("## Installation command (development/pre-release)")
fence = chr(96) * 3 + "bash"
begin = readme.index(fence, start) + len(fence) + 1
end = readme.index("\n" + chr(96) * 3, begin)
command = readme[begin:end]
if not command.startswith("bash -c '") or not command.endswith("'"):
    raise SystemExit("README installation command is not the expected one-command wrapper")
pathlib.Path(sys.argv[2]).write_text(command + "\n", encoding="utf-8")
PY

for tool in bash env cat chmod dirname grep ln mkdir mktemp rm; do
  ln -s "$(command -v "$tool")" "$MINIMAL_BIN/$tool"
done

cat > "$TMP/mock-curl" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ "$*" == "-fsSL https://raw.githubusercontent.com/sunxsaturn/cronos/main/install.sh" ]] || {
  printf 'unexpected curl invocation: %s\n' "$*" >&2
  exit 90
}
printf 'printf "MOCK_OUTER_INSTALLER_EXECUTED\\n"\n'
MOCK

cat > "$MINIMAL_BIN/pacman" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ "$1" == "--config" && -r "$2" ]] || exit 91
config="$2"
shift 2
[[ "$*" == "--sync --refresh --sysupgrade --needed curl tar python" ]] || exit 92
for repository in core extra multilib; do
  grep -Fqx "[$repository]" "$config" || exit 93
done
[[ "$(grep -Fc 'Include = /etc/pacman.d/mirrorlist' "$config")" == 3 ]] || exit 94
ln -s "$CRONOS_BOOTSTRAP_TEST_CURL" "$CRONOS_BOOTSTRAP_TEST_BIN/curl"
ln -s "$CRONOS_BOOTSTRAP_TEST_TAR" "$CRONOS_BOOTSTRAP_TEST_BIN/tar"
ln -s "$CRONOS_BOOTSTRAP_TEST_PYTHON" "$CRONOS_BOOTSTRAP_TEST_BIN/python"
printf 'MOCK_OFFICIAL_BOOTSTRAP_SUCCEEDED\n'
MOCK

cat > "$MINIMAL_BIN/sudo" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
case "$1" in
  -v) exit 0 ;;
  pacman) shift; exec "$CRONOS_BOOTSTRAP_TEST_BIN/pacman" "$@" ;;
  *) printf 'unexpected mocked sudo invocation: %s\n' "$*" >&2; exit 95 ;;
esac
MOCK
chmod 0755 "$TMP/mock-curl" "$MINIMAL_BIN/pacman" "$MINIMAL_BIN/sudo"

export CRONOS_BOOTSTRAP_TEST_BIN="$MINIMAL_BIN"
export CRONOS_BOOTSTRAP_TEST_CURL="$TMP/mock-curl"
export CRONOS_BOOTSTRAP_TEST_TAR="$(command -v tar)"
export CRONOS_BOOTSTRAP_TEST_PYTHON="$(command -v python)"
[[ -r /etc/pacman.d/mirrorlist ]] || fail "the designated Arch runner has no official mirrorlist"

PYTHON_FOR_TEST="$(command -v python)"
PATH="$MINIMAL_BIN" "$PYTHON_FOR_TEST" - "$WRAPPER" <<'PY'
import os, pty, select, signal, sys, time
wrapper = sys.argv[1]
pid, terminal = pty.fork()
if pid == 0:
    os.execvpe("bash", ["bash", wrapper], os.environ)
output = bytearray()
approved = False
deadline = time.monotonic() + 20
prompt = b"This performs a full system upgrade. Continue? [yes/NO]"
while True:
    ready, _, _ = select.select([terminal], [], [], 0.2)
    if not ready:
        if time.monotonic() >= deadline:
            try:
                os.kill(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            raise SystemExit("outer bootstrap PTY timed out:\n" + output.decode("utf-8", errors="replace"))
        continue
    try:
        chunk = os.read(terminal, 4096)
    except OSError:
        break
    if not chunk:
        break
    output.extend(chunk)
    if not approved and prompt in output:
        os.write(terminal, b"yes\n")
        approved = True
_, status = os.waitpid(pid, 0)
actual = os.WEXITSTATUS(status) if os.WIFEXITED(status) else 128
print(output.decode("utf-8", errors="replace"), end="")
if not approved:
    raise SystemExit("outer bootstrap did not request explicit approval")
if actual != 0:
    raise SystemExit(f"outer bootstrap exited with status {actual}")
if b"MOCK_OFFICIAL_BOOTSTRAP_SUCCEEDED" not in output:
    raise SystemExit("official-only mocked Pacman bootstrap did not run")
if b"MOCK_OUTER_INSTALLER_EXECUTED" not in output:
    raise SystemExit("documented curl transport did not execute the staged installer")
PY

[[ -L "$MINIMAL_BIN/curl" && -L "$MINIMAL_BIN/tar" && -L "$MINIMAL_BIN/python" ]] ||
  fail "the outer wrapper did not install all three missing prerequisites"
pass "the exact README one-command wrapper bootstraps missing curl/tar/Python from official repositories, requires approval, and then invokes the installer"
printf '\nOuter bootstrap wrapper tests: PASS\n'
