#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/configure-login-shell.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cronos-login-shell-test.XXXXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT

fail() { printf 'Login-shell test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }
[[ "$EUID" -ne 0 ]] || fail "run as an unprivileged user."

BIN="$TMP/bin"
HOME_DIR="$TMP/home"
LOCK_DIR="$TMP/run/lock"
ETC="$TMP/etc"
PASSWD="$TMP/passwd"
SHELLS="$ETC/shells"
MOCK_ZSH="$BIN/zsh"
mkdir -p "$BIN" "$HOME_DIR" "$LOCK_DIR" "$ETC"
printf '#!/usr/bin/env bash\nexit 0\n' > "$MOCK_ZSH"
chmod 0755 "$MOCK_ZSH"
printf '%s\n' "$MOCK_ZSH" > "$SHELLS"
printf 'cronos-test:x:1000:1000:Cronos Test:%s:/bin/bash\n' "$HOME_DIR" > "$PASSWD"

cat > "$BIN/getent" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ "$#" -eq 2 && "$1" == passwd ]] || exit 91
awk -F: -v user="$2" '$1 == user { print; found = 1 } END { exit !found }' "$MOCK_PASSWD_FILE"
MOCK
cat > "$BIN/usermod" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ "$#" -eq 3 && "$1" == --shell ]] || exit 92
printf 'usermod %s %s %s\n' "$1" "$2" "$3" >> "$MOCK_USERMOD_LOG"
[[ "${MOCK_USERMOD_FAIL:-0}" != 1 ]] || exit 2
requested="$2"
if [[ "${MOCK_USERMOD_MISSET_FIRST:-0}" == 1 && ! -e "${MOCK_USERMOD_FIRST_DONE:-/nonexistent-cronos-test-marker}" ]]; then
  : > "$MOCK_USERMOD_FIRST_DONE"
  requested="/bin/sh"
fi
tmp="${MOCK_PASSWD_FILE}.tmp"
awk -F: -v user="$3" -v shell="$requested" 'BEGIN { OFS = ":" } $1 == user { $NF = shell; found = 1 } { print } END { if (!found) exit 1 }' "$MOCK_PASSWD_FILE" > "$tmp"
mv -f -- "$tmp" "$MOCK_PASSWD_FILE"
MOCK
chmod +x "$BIN/getent" "$BIN/usermod"

run_helper() {
  local log="$1"
  shift
  env PATH="$BIN:/usr/bin:/bin" \
    CRONOS_LOGIN_SHELL_TEST_MODE=1 \
    CRONOS_LOGIN_SHELL_GETENT="$BIN/getent" \
    CRONOS_LOGIN_SHELL_USERMOD="$BIN/usermod" \
    CRONOS_LOGIN_SHELL_ZSH="$MOCK_ZSH" \
    CRONOS_LOGIN_SHELLS_FILE="$SHELLS" \
    CRONOS_LOGIN_SHELL_LOCK="$LOCK_DIR/cronos-login-shell.lock" \
    CRONOS_LOGIN_SHELL_USER=cronos-test \
    MOCK_PASSWD_FILE="$PASSWD" \
    MOCK_USERMOD_LOG="$TMP/$log-usermod.log" \
    bash "$SCRIPT" "$@"
}

preview="$(run_helper preview --dry-run)" || fail "safe dry-run preview failed"
grep -Fq "current shell: /bin/bash" <<< "$preview" || fail "preview omitted the current shell"
grep -Fq "planned shell: $MOCK_ZSH" <<< "$preview" || fail "preview omitted the Zsh path"
grep -Fq 'preview only' <<< "$preview" || fail "preview did not report read-only behavior"
[[ ! -s "$TMP/preview-usermod.log" ]] || fail "dry-run invoked usermod"
[[ ! -e "$LOCK_DIR/cronos-login-shell.lock" ]] || fail "dry-run created a lock file"
grep -q ':/bin/bash$' "$PASSWD" || fail "dry-run changed the account record"
pass "dry-run previews the Zsh change without account modifications"

printf '/bin/bash\n' > "$ETC/not-listed"
if CRONOS_LOGIN_SHELL_TEST_MODE=1 CRONOS_LOGIN_SHELL_USER=cronos-test \
   CRONOS_LOGIN_SHELL_GETENT="$BIN/getent" CRONOS_LOGIN_SHELL_USERMOD="$BIN/usermod" \
   CRONOS_LOGIN_SHELL_ZSH="$MOCK_ZSH" CRONOS_LOGIN_SHELLS_FILE="$ETC/not-listed" \
   CRONOS_LOGIN_SHELL_LOCK="$LOCK_DIR/not-listed.lock" PATH="$BIN:/usr/bin:/bin" \
   MOCK_PASSWD_FILE="$PASSWD" bash "$SCRIPT" --dry-run > "$TMP/not-listed.log" 2>&1; then
  fail "Zsh absent from /etc/shells was accepted"
fi
grep -Fq 'not listed' "$TMP/not-listed.log" || fail "shell-list refusal was not reported"
pass "Zsh must already be listed in the shell allowlist"

printf 'system-user:x:999:999:System User:%s:/bin/bash\n' "$TMP/nonexistent" > "$TMP/system-user.passwd"
if env PATH="$BIN:/usr/bin:/bin" CRONOS_LOGIN_SHELL_TEST_MODE=1 \
   CRONOS_LOGIN_SHELL_USER=system-user CRONOS_LOGIN_SHELL_GETENT="$BIN/getent" \
   CRONOS_LOGIN_SHELL_USERMOD="$BIN/usermod" CRONOS_LOGIN_SHELL_ZSH="$MOCK_ZSH" \
   CRONOS_LOGIN_SHELLS_FILE="$SHELLS" CRONOS_LOGIN_SHELL_LOCK="$LOCK_DIR/system.lock" \
   MOCK_PASSWD_FILE="$TMP/system-user.passwd" bash "$SCRIPT" --dry-run > "$TMP/system-user.log" 2>&1; then
  fail "system account was accepted"
fi
grep -Fq 'not a regular desktop user' "$TMP/system-user.log" || fail "system-account refusal was not reported"
pass "system/service account UIDs are rejected"

if run_helper unprivileged --apply --yes > "$TMP/unprivileged.log" 2>&1; then
  fail "unprivileged apply unexpectedly succeeded"
fi
grep -Fq -- '--apply requires root' "$TMP/unprivileged.log" || fail "root-only guard was not enforced"
grep -q ':/bin/bash$' "$PASSWD" || fail "unprivileged apply changed the account"
pass "login-shell changes require root"

# Apply/rollback tests execute only in an isolated unprivileged user namespace.
if command -v unshare >/dev/null 2>&1 && unshare --user --map-root-user true >/dev/null 2>&1; then
  namespace_run() {
    local label="$1"
    shift
    unshare --user --map-root-user -- env PATH="$BIN:/usr/bin:/bin" \
      CRONOS_LOGIN_SHELL_TEST_MODE=1 \
      CRONOS_LOGIN_SHELL_GETENT="$BIN/getent" \
      CRONOS_LOGIN_SHELL_USERMOD="$BIN/usermod" \
      CRONOS_LOGIN_SHELL_ZSH="$MOCK_ZSH" \
      CRONOS_LOGIN_SHELLS_FILE="$SHELLS" \
      CRONOS_LOGIN_SHELL_LOCK="$LOCK_DIR/$label.lock" \
      CRONOS_LOGIN_SHELL_USER=cronos-test \
      MOCK_PASSWD_FILE="$PASSWD" \
      MOCK_USERMOD_LOG="$TMP/$label-usermod.log" \
      "$@"
  }

  namespace_run apply bash "$SCRIPT" --apply --yes > "$TMP/apply.log" ||
    fail "approved apply failed in an isolated namespace"
  grep -q ":$MOCK_ZSH$" "$PASSWD" || fail "approved apply did not set Zsh"
  grep -Fq 'login shell for cronos-test is now' "$TMP/apply.log" || fail "successful apply was not reported"
  grep -Fq "usermod --shell $MOCK_ZSH cronos-test" "$TMP/apply-usermod.log" || fail "unexpected usermod call"
  pass "approved apply changes only the selected account shell"

  sed -i 's#:'"$MOCK_ZSH"'$#:/bin/bash#' "$PASSWD"
  if namespace_run rollback env MOCK_USERMOD_MISSET_FIRST=1 MOCK_USERMOD_FIRST_DONE="$TMP/rollback-first" \
       bash "$SCRIPT" --apply --yes > "$TMP/rollback.log" 2>&1; then
    fail "incorrect shell verification unexpectedly succeeded"
  fi
  grep -Fq 'previous shell was restored' "$TMP/rollback.log" || fail "rollback was not reported"
  grep -q ':/bin/bash$' "$PASSWD" || fail "original shell was not restored"
  [[ "$(wc -l < "$TMP/rollback-usermod.log")" -eq 2 ]] || fail "expected one change and one rollback"
  pass "post-change verification failure restores the previous shell"

  if namespace_run failure env MOCK_USERMOD_FAIL=1 bash "$SCRIPT" --apply --yes > "$TMP/failure.log" 2>&1; then
    fail "usermod failure unexpectedly succeeded"
  fi
  grep -Fq 'could not set the Zsh login shell' "$TMP/failure.log" || fail "usermod failure was not reported"
  grep -q ':/bin/bash$' "$PASSWD" || fail "failed usermod changed the account shell"
  pass "failed usermod leaves the previous shell unchanged"
else
  printf 'SKIP: unprivileged user namespaces are unavailable; apply/rollback remain a fresh-install acceptance gate.\n'
fi

printf '\nLogin-shell tests: PASS\n'
