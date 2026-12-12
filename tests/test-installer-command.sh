#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cronos-installer-command-test.XXXXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT
BIN="$TMP/bin"
mkdir -m 0700 -- "$BIN"

fail() { printf 'Canonical installer test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

EXPECTED='curl -fsSL https://raw.githubusercontent.com/sunxsaturn/cronos/main/install.sh | bash'
COMMAND_FILE="$TMP/canonical-command"

python3 - "$ROOT/README.md" "$ROOT/docs/INSTALLATION.md" "$ROOT/docs/PROJECT_SPEC.md" "$COMMAND_FILE" <<'PY'
import pathlib
import sys

readme, guide, spec, output = map(pathlib.Path, sys.argv[1:])
expected = "curl -fsSL https://raw.githubusercontent.com/sunxsaturn/cronos/main/install.sh | bash"

text = readme.read_text(encoding="utf-8")
heading = "## Install Cronos (development/pre-release)"
start = text.find(heading)
if start < 0:
    raise SystemExit("README has no canonical Cronos installation section.")
fence = "```bash"
begin = text.find(fence, start)
if begin < 0:
    raise SystemExit("README installation section has no Bash command block.")
begin = text.find("\n", begin) + 1
end = text.find("\n```", begin)
if end < 0:
    raise SystemExit("README installation command block is not closed.")
command = text[begin:end].strip()
if command != expected:
    raise SystemExit(f"README must contain only the canonical command; found: {command!r}")

for path in (guide, spec):
    source = path.read_text(encoding="utf-8")
    if expected not in source:
        raise SystemExit(f"{path.name} is missing the canonical install command.")

pathlib.Path(output).write_text(command + "\n", encoding="utf-8")
PY

cat > "$BIN/curl" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ "$*" == "-fsSL https://raw.githubusercontent.com/sunxsaturn/cronos/main/install.sh" ]] || {
  printf 'unexpected curl invocation: %s\n' "$*" >&2
  exit 90
}
printf '%s\n' 'printf "MOCK_CANONICAL_INSTALLER_EXECUTED\\n"'
MOCK
chmod 0755 "$BIN/curl"
ln -s "$(command -v bash)" "$BIN/bash"

PATH="$BIN" "$BIN/bash" -c "$(<"$COMMAND_FILE")" >"$TMP/output" 2>&1 ||
  fail "the exact README command did not execute successfully."
grep -Fq 'MOCK_CANONICAL_INSTALLER_EXECUTED' "$TMP/output" ||
  fail "the canonical curl transport did not pipe its installer payload to Bash."

! grep -Fq 'documented Pacman wrapper' "$ROOT/install.sh" ||
  fail "the public installer still recommends an alternate install entry point."
grep -Fq 'The canonical one-line installer requires curl to retrieve install.sh.' "$ROOT/install.sh" ||
  fail "the public installer does not explain its curl prerequisite."

pass "README, installation guide and project specification use the same single command"
pass "the exact canonical curl-to-Bash command executes through the mocked transport"
pass "the public installer reports missing curl without suggesting an alternative wrapper"
printf '\nCanonical installer command tests: PASS\n'
