#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/configure-firewall.sh"
RULES="$ROOT/config/nftables/cronos-firewall.nft"
UNIT="$ROOT/config/systemd/system/cronos-firewall.service"
fail() { printf 'Firewall setup test: FAIL: %s\\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\\n' "$*"; }
if [[ "$EUID" -eq 0 ]]; then
  RUNUSER_BIN="$(command -v runuser || true)"
  [[ -n "$RUNUSER_BIN" ]] || fail "root invocation requires runuser to execute isolated tests without privileges."
  exec "$RUNUSER_BIN" -u nobody -- env PATH="$PATH" TMPDIR=/tmp bash "$0" "$@"
fi

# Drop privileges before creating the workspace; otherwise it is root-owned.
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cronos-firewall-test.XXXXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT

BIN="$TMP/bin"
mkdir -p "$BIN"
cat > "$BIN/nft" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf 'nft %s\n' "$*" >> "$MOCK_CALLS"
case "$*" in
  "list ruleset") printf '%s' "${MOCK_NFT_RULESET:-}" ;;
  "--check --file "*) [[ "${MOCK_NFT_CHECK_FAIL:-0}" != 1 ]] || exit 2 ;;
  *) printf 'unexpected nft invocation: %s\n' "$*" >&2; exit 91 ;;
esac
MOCK
cat > "$BIN/systemctl" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf 'systemctl %s\n' "$*" >> "$MOCK_CALLS"
case "$1" in
  is-active|is-enabled)
    unit="${3:-}"
    if [[ -n "${MOCK_CONFLICT_UNIT:-}" && "$unit" == "$MOCK_CONFLICT_UNIT" ]]; then exit 0; fi
    if [[ "$unit" == cronos-firewall.service && -f "$MOCK_ACTIVE" ]]; then exit 0; fi
    exit 3
    ;;
  daemon-reload) exit 0 ;;
  enable)
    [[ "$*" == "enable --now cronos-firewall.service" ]] || exit 92
    [[ "${MOCK_ENABLE_FAIL:-0}" != 1 ]] || exit 2
    : > "$MOCK_ACTIVE"
    exit 0
    ;;
  disable)
    [[ "$*" == "disable --now cronos-firewall.service" ]] || exit 93
    rm -f "$MOCK_ACTIVE"
    exit 0
    ;;
  *) printf 'unexpected systemctl invocation: %s\n' "$*" >&2; exit 94 ;;
esac
MOCK
cat > "$BIN/systemd-analyze" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf 'systemd-analyze %s\n' "$*" >> "$MOCK_CALLS"
[[ "$1" == verify && "$2" == "$MOCK_UNIT_SOURCE" ]] || exit 95
[[ "${MOCK_SYSTEMD_VERIFY_FAIL:-0}" != 1 ]] || exit 2
MOCK
chmod +x "$BIN/nft" "$BIN/systemctl" "$BIN/systemd-analyze"

export PATH="$BIN:$PATH"
run_firewall() {
  local name="$1"
  shift
  local root="$TMP/$name"
  local -a runner=(env)
  mkdir -p "$root/systemd"
  [[ "${MOCK_ROOT_NAMESPACE:-0}" != 1 ]] || runner=(unshare --user --map-root-user -- env)
  "${runner[@]}" \
    PATH="$BIN:$PATH" \
    MOCK_CALLS="$TMP/$name-calls.log" \
    MOCK_ACTIVE="$TMP/$name.active" \
    MOCK_UNIT_SOURCE="$UNIT" \
    MOCK_NFT_RULESET="${MOCK_NFT_RULESET:-}" \
    MOCK_NFT_CHECK_FAIL="${MOCK_NFT_CHECK_FAIL:-0}" \
    MOCK_CONFLICT_UNIT="${MOCK_CONFLICT_UNIT:-}" \
    MOCK_SYSTEMD_VERIFY_FAIL="${MOCK_SYSTEMD_VERIFY_FAIL:-0}" \
    MOCK_ENABLE_FAIL="${MOCK_ENABLE_FAIL:-0}" \
    CRONOS_FIREWALL_CONFIG_DIR="${MOCK_CONFIG_DIR:-$root/cronos}" \
    CRONOS_FIREWALL_CONFIG_FILE="${MOCK_CONFIG_FILE:-$root/cronos/firewall.nft}" \
    CRONOS_FIREWALL_UNIT_FILE="$root/systemd/cronos-firewall.service" \
    CRONOS_FIREWALL_NFT="$BIN/nft" \
    CRONOS_FIREWALL_SYSTEMCTL="$BIN/systemctl" \
    CRONOS_FIREWALL_SYSTEMD_ANALYZE="$BIN/systemd-analyze" \
    CRONOS_FIREWALL_ALLOW_TEST_PATHS="${MOCK_ALLOW_TEST_PATHS:-1}" \
    CRONOS_FIREWALL_TEST_MODE=1 bash "$SCRIPT" "$@"
}

preview="$(run_firewall dry-run --dry-run)" || fail "safe firewall dry-run failed"
grep -Fq 'Input: drop unsolicited inbound traffic' <<< "$preview" || fail "dry-run omitted the inbound policy"
grep -Fq 'Open inbound service ports: none' <<< "$preview" || fail "dry-run omitted the no-open-ports status"
[[ ! -e "$TMP/dry-run/cronos" ]] || fail "dry-run created a config directory"
[[ ! -e "$TMP/dry-run/systemd/cronos-firewall.service" ]] || fail "dry-run created a systemd unit"
[[ ! -s "$TMP/dry-run-calls.log" ]] || fail "dry-run queried live firewall/systemd state"
pass "default preview is read-only and opens no inbound service ports"

if env -u CRONOS_INSTALLER_APPROVED -u CRONOS_FIREWALL_TEST_MODE -u CRONOS_FIREWALL_ALLOW_TEST_PATHS bash "$SCRIPT" --apply --yes > "$TMP/unapproved-yes.log" 2>&1; then
  fail "--yes bypassed the explicit installer approval gate"
fi
grep -Fq -- "--yes is reserved for the top-level installer" "$TMP/unapproved-yes.log" ||
  fail "unattended firewall approval refusal was not reported"
if CRONOS_FIREWALL_ALLOW_TEST_PATHS=1 bash "$SCRIPT" --dry-run > "$TMP/unapproved-paths.log" 2>&1; then
  fail "test path overrides were accepted outside isolated test mode"
fi
grep -Fq "test destination overrides are unavailable" "$TMP/unapproved-paths.log" ||
  fail "production test-path refusal was not reported"
pass "unattended firewall apply and test destination overrides fail closed"

if run_firewall unprivileged --apply > "$TMP/unprivileged.log" 2>&1; then
  fail "unprivileged firewall apply unexpectedly succeeded"
fi
grep -Fq -- '--apply requires root' "$TMP/unprivileged.log" || fail "root-only apply guard was not enforced"
pass "firewall apply requires root"

if MOCK_ALLOW_TEST_PATHS=0 MOCK_CONFIG_DIR="$TMP/untrusted" MOCK_CONFIG_FILE="$TMP/untrusted/firewall.nft" run_firewall unsafe-path --dry-run > "$TMP/unsafe-path.log" 2>&1; then
  fail "a production destination override was accepted"
fi
grep -Fq 'production firewall destinations are fixed' "$TMP/unsafe-path.log" || fail "production destination refusal was not reported"
pass "production firewall destinations and system binaries are fixed outside test mode"

if env CRONOS_FIREWALL_NFT="$BIN/nft" bash "$SCRIPT" --dry-run > "$TMP/unsafe-tool.log" 2>&1; then
  fail "a production firewall executable override was accepted"
fi
grep -Fq 'production firewall tools must use the verified Arch system binaries' "$TMP/unsafe-tool.log" || fail "production tool-path refusal was not reported"

if command -v unshare >/dev/null 2>&1 && unshare --user --map-root-user true >/dev/null 2>&1; then
  if MOCK_ROOT_NAMESPACE=1 MOCK_NFT_RULESET=$'table inet existing {\n}\n' run_firewall occupied --apply --yes > "$TMP/occupied.log" 2>&1; then
    fail "an existing nftables ruleset was accepted"
  fi
  grep -Fq 'current nftables ruleset is not empty' "$TMP/occupied.log" || fail "existing ruleset refusal was not reported"
  [[ ! -e "$TMP/occupied/cronos/firewall.nft" ]] || fail "ruleset conflict created a Cronos config file"
  pass "non-empty nftables rulesets are preserved"

  if MOCK_ROOT_NAMESPACE=1 MOCK_CONFLICT_UNIT=firewalld.service run_firewall other-firewall --apply --yes > "$TMP/other-firewall.log" 2>&1; then
    fail "active firewalld was not detected"
  fi
  grep -Fq 'firewalld.service is active' "$TMP/other-firewall.log" || fail "firewall-manager conflict was not reported"
  [[ ! -e "$TMP/other-firewall/cronos/firewall.nft" ]] || fail "firewall-manager conflict created a config file"
  pass "existing firewall managers are not layered over"

  if MOCK_ROOT_NAMESPACE=1 MOCK_NFT_CHECK_FAIL=1 run_firewall invalid-nft --apply --yes > "$TMP/invalid-nft.log" 2>&1; then
    fail "nftables syntax-check failure was ignored"
  fi
  grep -Fq 'nftables rejected the proposed rules' "$TMP/invalid-nft.log" || fail "nftables validation failure was not reported"
  [[ ! -e "$TMP/invalid-nft/cronos/firewall.nft" ]] || fail "nftables validation failure installed files"

  if MOCK_ROOT_NAMESPACE=1 MOCK_SYSTEMD_VERIFY_FAIL=1 run_firewall invalid-unit --apply --yes > "$TMP/invalid-unit.log" 2>&1; then
    fail "systemd unit validation failure was ignored"
  fi
  grep -Fq 'systemd rejected the Cronos firewall service' "$TMP/invalid-unit.log" || fail "systemd validation failure was not reported"
  [[ ! -e "$TMP/invalid-unit/cronos/firewall.nft" ]] || fail "systemd validation failure installed files"
  pass "nftables and systemd validation failures stop before installation"

  if ! MOCK_ROOT_NAMESPACE=1 run_firewall namespace-success --apply --yes > "$TMP/success.log"; then
    fail "confirmed install failed in an isolated namespace"
  fi
  SUCCESS="$TMP/namespace-success"
  SUCCESS_CONFIG="$SUCCESS/cronos/firewall.nft"
  SUCCESS_UNIT="$SUCCESS/systemd/cronos-firewall.service"
  [[ -f "$SUCCESS_CONFIG" && ! -L "$SUCCESS_CONFIG" ]] || fail "rules file was not installed"
  [[ -f "$SUCCESS_UNIT" && ! -L "$SUCCESS_UNIT" ]] || fail "systemd unit was not installed"
  [[ "$(stat -c %a "$SUCCESS_CONFIG")" == 644 ]] || fail "rules file permissions are not 0644"
  [[ "$(stat -c %a "$SUCCESS_UNIT")" == 644 ]] || fail "unit permissions are not 0644"
  cmp -s "$RULES" "$SUCCESS_CONFIG" || fail "installed rules differ from the source"
  cmp -s "$UNIT" "$SUCCESS_UNIT" || fail "installed unit differs from the source"
  [[ -f "$TMP/namespace-success.active" ]] || fail "service did not become active"
  grep -Fq 'Cronos firewall installed and active' "$TMP/success.log" || fail "success was not reported"
  pass "confirmed apply installs and activates only Cronos-owned files"

  before_config="$(sha256sum "$SUCCESS_CONFIG" | awk '{print $1}')"
  before_unit="$(sha256sum "$SUCCESS_UNIT" | awk '{print $1}')"
  if MOCK_ROOT_NAMESPACE=1 run_firewall namespace-success --apply --yes > "$TMP/repeat.log" 2>&1; then
    fail "repeat apply silently accepted existing files"
  fi
  [[ "$before_config" == "$(sha256sum "$SUCCESS_CONFIG" | awk '{print $1}')" ]] || fail "repeat setup modified rules"
  [[ "$before_unit" == "$(sha256sum "$SUCCESS_UNIT" | awk '{print $1}')" ]] || fail "repeat setup modified unit"
  pass "repeat setup refuses to overwrite existing Cronos files"

  if MOCK_ROOT_NAMESPACE=1 MOCK_ENABLE_FAIL=1 run_firewall namespace-failed --apply --yes > "$TMP/rollback.log" 2>&1; then
    fail "failed service activation unexpectedly succeeded"
  fi
  [[ ! -e "$TMP/namespace-failed/cronos/firewall.nft" ]] || fail "failed activation left config behind"
  [[ ! -e "$TMP/namespace-failed/systemd/cronos-firewall.service" ]] || fail "failed activation left unit behind"
  [[ ! -e "$TMP/namespace-failed.active" ]] || fail "failed activation left the service active"
  pass "failed activation rolls back only new Cronos files"
else
  printf 'SKIP: unprivileged user namespaces are unavailable; successful root-only apply remains a fresh-install acceptance gate.\n'
fi

if grep -Eiq 'flush[[:space:]]+ruleset|policy[[:space:]]+accept;.*input|tcp dport' "$RULES"; then
  fail "static policy contains a destructive or unsolicited inbound allowance"
fi
while IFS= read -r rule; do
  case "$rule" in
    *"udp sport 67 udp dport 68 accept"*|*"udp sport 547 udp dport 546 accept"*) ;;
    *) fail "unexpected inbound UDP allowance: $rule" ;;
  esac
done < <(grep -E 'udp dport' "$RULES" || true)
grep -Fq 'udp sport 67 udp dport 68 accept' "$RULES" || fail "DHCPv4 replies to clients are not permitted"
grep -Fq 'udp sport 547 udp dport 546 accept' "$RULES" || fail "DHCPv6 replies to clients are not permitted"
pass "managed firewall has no open inbound service ports and permits only DHCP client replies"
printf '\nFirewall setup tests: PASS\n'
