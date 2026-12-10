#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/configure-firewall.sh"
RULES="$ROOT/config/nftables/cronos-firewall.nft"
UNIT="$ROOT/config/systemd/system/cronos-firewall.service"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cronos-firewall-test.XXXXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT

fail() { printf 'Firewall setup test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }
[[ "$EUID" -ne 0 ]] || fail "run as an unprivileged user."

BIN="$TMP/bin"
mkdir -p "$BIN"
cat > "$BIN/nft" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf 'nft %s\n' "$*" >> "$MOCK_CALLS"
case "$*" in
  "list ruleset")
    printf '%s' "${MOCK_NFT_RULESET:-}"
    ;;
  "--check --file "*)
    [[ "${MOCK_NFT_CHECK_FAIL:-0}" != 1 ]] || exit 2
    ;;
  *)
    printf 'unexpected nft invocation: %s\n' "$*" >&2
    exit 91
    ;;
esac
MOCK
cat > "$BIN/systemctl" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf 'systemctl %s\n' "$*" >> "$MOCK_CALLS"
case "$1" in
  is-active|is-enabled)
    unit="${3:-}"
    if [[ -n "${MOCK_CONFLICT_UNIT:-}" && "$unit" == "$MOCK_CONFLICT_UNIT" ]]; then
      exit 0
    fi
    if [[ "$unit" == cronos-firewall.service && -f "$MOCK_ACTIVE" ]]; then
      exit 0
    fi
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
  *)
    printf 'unexpected systemctl invocation: %s\n' "$*" >&2
    exit 94
    ;;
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
: > "$TMP/calls.log"

run_firewall() {
  local name="$1"
  shift
  local root="$TMP/$name"
  local -a runner=(env)
  mkdir -p "$root/systemd"
  if [[ "${MOCK_ROOT_NAMESPACE:-0}" == "1" ]]; then
    runner=(unshare --user --map-root-user -- env)
  fi
  "${runner[@]}" \
    MOCK_CALLS="$TMP/$name-calls.log" \
    MOCK_ACTIVE="$TMP/$name.active" \
    MOCK_UNIT_SOURCE="$UNIT" \
    MOCK_NFT_RULESET="${MOCK_NFT_RULESET:-}" \
    MOCK_NFT_CHECK_FAIL="${MOCK_NFT_CHECK_FAIL:-0}" \
    MOCK_CONFLICT_UNIT="${MOCK_CONFLICT_UNIT:-}" \
    MOCK_SYSTEMD_VERIFY_FAIL="${MOCK_SYSTEMD_VERIFY_FAIL:-0}" \
    MOCK_ENABLE_FAIL="${MOCK_ENABLE_FAIL:-0}" \
    CRONOS_FIREWALL_CONFIG_DIR="$root/cronos" \
    CRONOS_FIREWALL_CONFIG_FILE="$root/cronos/firewall.nft" \
    CRONOS_FIREWALL_UNIT_FILE="$root/systemd/cronos-firewall.service" \
    CRONOS_FIREWALL_NFT="$BIN/nft" \
    CRONOS_FIREWALL_SYSTEMCTL="$BIN/systemctl" \
    CRONOS_FIREWALL_SYSTEMD_ANALYZE="$BIN/systemd-analyze" \
    CRONOS_FIREWALL_ALLOW_TEST_PATHS=1 \
    bash "$SCRIPT" "$@"
}

# The default preview must not create config/systemd paths or query/apply rules.
preview="$(run_firewall dry-run --dry-run)" || fail "safe firewall dry-run failed"
grep -Fq 'Input: drop unsolicited inbound traffic' <<< "$preview" || fail "dry-run did not describe the inbound policy"
grep -Fq 'Open inbound service ports: none' <<< "$preview" || fail "dry-run did not state that no inbound ports are opened"
[[ ! -e "$TMP/dry-run/cronos" ]] || fail "dry-run created a config directory"
[[ ! -e "$TMP/dry-run/systemd/cronos-firewall.service" ]] || fail "dry-run created a systemd unit"
[[ ! -s "$TMP/dry-run-calls.log" ]] || fail "dry-run queried or changed live firewall/systemd state"
pass "default firewall preview is read-only and opens no inbound service ports"

if run_firewall unprivileged --apply --yes > "$TMP/unprivileged.log" 2>&1; then
  fail "unprivileged firewall apply unexpectedly succeeded"
fi
grep -Fq -- '--apply requires root' "$TMP/unprivileged.log" || fail "root-only firewall apply guard was not enforced"
[[ ! -e "$TMP/unprivileged/cronos/firewall.nft" ]] || fail "unprivileged apply created firewall config"
pass "firewall apply requires root"

if command -v unshare >/dev/null 2>&1 && unshare --user --map-root-user true >/dev/null 2>&1; then
  # All apply tests execute only inside a rootless user namespace. Every file
  # destination is below this temporary test directory and all system tools
  # are mocks.
  : 
  if MOCK_NFT_RULESET=$'table inet existing {\n}\n' MOCK_ROOT_NAMESPACE=1 run_firewall occupied --apply --yes > "$TMP/occupied.log" 2>&1; then
    fail "an existing nftables ruleset was accepted"
  fi
  grep -Fq 'current nftables ruleset is not empty' "$TMP/occupied.log" || fail "existing ruleset refusal was not reported"
  [[ ! -e "$TMP/occupied/cronos/firewall.nft" ]] || fail "existing ruleset conflict left a Cronos config file"
  pass "non-empty user nftables rulesets are preserved and block setup"

  if MOCK_CONFLICT_UNIT=firewalld.service MOCK_ROOT_NAMESPACE=1 run_firewall other-firewall --apply --yes > "$TMP/other-firewall.log" 2>&1; then
    fail "an active firewalld service was not detected"
  fi
  grep -Fq 'firewalld.service is active' "$TMP/other-firewall.log" || fail "active firewall conflict was not reported"
  [[ ! -e "$TMP/other-firewall/cronos/firewall.nft" ]] || fail "other firewall conflict created Cronos config"
  pass "active/enabled third-party firewall services are not layered over"

  if MOCK_NFT_CHECK_FAIL=1 MOCK_ROOT_NAMESPACE=1 run_firewall invalid-nft --apply --yes > "$TMP/invalid-nft.log" 2>&1; then
    fail "nftables syntax-check failure was ignored"
  fi
  grep -Fq 'nftables rejected the proposed rules' "$TMP/invalid-nft.log" || fail "nft syntax failure was not reported"
  [[ ! -e "$TMP/invalid-nft/cronos/firewall.nft" ]] || fail "nft syntax failure installed files"
  if MOCK_SYSTEMD_VERIFY_FAIL=1 MOCK_ROOT_NAMESPACE=1 run_firewall invalid-unit --apply --yes > "$TMP/invalid-unit.log" 2>&1; then
    fail "systemd unit verification failure was ignored"
  fi
  grep -Fq 'systemd rejected the Cronos firewall service' "$TMP/invalid-unit.log" || fail "unit verification failure was not reported"
  [[ ! -e "$TMP/invalid-unit/cronos/firewall.nft" ]] || fail "unit verification failure installed files"
  pass "nftables and systemd validation both gate installation"

  if ! MOCK_ROOT_NAMESPACE=1 run_firewall namespace-success --apply --yes > "$TMP/success.log"; then
    fail "confirmed firewall installation failed in an isolated namespace"
  fi
  SUCCESS="$TMP/namespace-success"
  SUCCESS_CONFIG="$SUCCESS/cronos/firewall.nft"
  SUCCESS_UNIT="$SUCCESS/systemd/cronos-firewall.service"
  [[ -f "$SUCCESS_CONFIG" && ! -L "$SUCCESS_CONFIG" ]] || fail "firewall rules were not installed"
  [[ -f "$SUCCESS_UNIT" && ! -L "$SUCCESS_UNIT" ]] || fail "firewall systemd unit was not installed"
  [[ "$(stat -c %a "$SUCCESS_CONFIG")" == 644 ]] || fail "firewall config permissions are not 0644"
  [[ "$(stat -c %a "$SUCCESS_UNIT")" == 644 ]] || fail "firewall unit permissions are not 0644"
  cmp -s "$RULES" "$SUCCESS_CONFIG" || fail "installed firewall config differs from the reviewed source"
  cmp -s "$UNIT" "$SUCCESS_UNIT" || fail "installed firewall unit differs from the reviewed source"
  [[ -f "$TMP/namespace-success.active" ]] || fail "systemctl did not report the firewall enabled and active"
  grep -Fq 'Cronos firewall installed and active' "$TMP/success.log" || fail "successful activation was not reported"
  pass "confirmed firewall installation creates only Cronos files and activates its service in isolation"

  before_config="$(sha256sum "$SUCCESS_CONFIG" | awk '{print $1}')"
  before_unit="$(sha256sum "$SUCCESS_UNIT" | awk '{print $1}')"
  if MOCK_ROOT_NAMESPACE=1 run_firewall namespace-success --apply --yes > "$TMP/repeat.log" 2>&1; then
    fail "repeat firewall apply silently accepted existing files"
  fi
  [[ "$before_config" == "$(sha256sum "$SUCCESS_CONFIG" | awk '{print $1}')" ]] || fail "repeat firewall setup modified existing rules"
  [[ "$before_unit" == "$(sha256sum "$SUCCESS_UNIT" | awk '{print $1}')" ]] || fail "repeat firewall setup modified existing service"
  pass "repeat setup refuses to overwrite existing Cronos firewall files"

  if MOCK_ENABLE_FAIL=1 MOCK_ROOT_NAMESPACE=1 run_firewall namespace-failed --apply --yes > "$TMP/rollback.log" 2>&1; then
    fail "a failed service activation unexpectedly returned success"
  fi
  [[ ! -e "$TMP/namespace-failed/cronos/firewall.nft" ]] || fail "failed activation left a firewall config behind"
  [[ ! -e "$TMP/namespace-failed/systemd/cronos-firewall.service" ]] || fail "failed activation left a systemd unit behind"
  [[ ! -e "$TMP/namespace-failed.active" ]] || fail "failed activation left the service active"
  pass "failed service activation rolls back the new Cronos-only files"
else
  printf 'SKIP: unprivileged user namespaces are unavailable; successful root-only firewall apply remains a fresh-install acceptance gate.\n'
fi

if grep -Eiq 'flush[[:space:]]+ruleset|policy[[:space:]]+accept;.*input|tcp dport|udp dport' "$RULES"; then
  fail "the static firewall policy contains a destructive or unsolicited inbound allowance"
fi
pass "the managed firewall contains no ruleset flush or open inbound service ports"

printf '\nFirewall setup tests: PASS\n'
table inet existing {\n}\n' MOCK_ROOT_NAMESPACE=1 run_firewall occupied --apply --yes > "$TMP/occupied.log" 2>&1; then
    fail "an existing nftables ruleset was accepted"
  fi
  grep -Fq 'current nftables ruleset is not empty' "$TMP/occupied.log" || fail "existing ruleset refusal was not reported"
  [[ ! -e "$TMP/occupied/cronos/firewall.nft" ]] || fail "existing ruleset conflict left a Cronos config file"
  pass "non-empty user nftables rulesets are preserved and block setup"

  if MOCK_CONFLICT_UNIT=firewalld.service run_firewall other-firewall --apply --yes > "$TMP/other-firewall.log" 2>&1; then
    fail "an active firewalld service was not detected"
  fi
  grep -Fq 'firewalld.service is active' "$TMP/other-firewall.log" || fail "active firewall conflict was not reported"
  [[ ! -e "$TMP/other-firewall/cronos/firewall.nft" ]] || fail "other firewall conflict created Cronos config"
  pass "active/enabled third-party firewall services are not layered over"

  if MOCK_NFT_CHECK_FAIL=1 run_firewall invalid-nft --apply --yes > "$TMP/invalid-nft.log" 2>&1; then
    fail "nftables syntax-check failure was ignored"
  fi
  grep -Fq 'nftables rejected the proposed rules' "$TMP/invalid-nft.log" || fail "nft syntax failure was not reported"
  [[ ! -e "$TMP/invalid-nft/cronos/firewall.nft" ]] || fail "nft syntax failure installed files"
  if MOCK_SYSTEMD_VERIFY_FAIL=1 run_firewall invalid-unit --apply --yes > "$TMP/invalid-unit.log" 2>&1; then
    fail "systemd unit verification failure was ignored"
  fi
  grep -Fq 'systemd rejected the Cronos firewall service' "$TMP/invalid-unit.log" || fail "unit verification failure was not reported"
  [[ ! -e "$TMP/invalid-unit/cronos/firewall.nft" ]] || fail "unit verification failure installed files"
  pass "nftables and systemd validation both gate installation"

  if ! run_firewall namespace-success --apply --yes > "$TMP/success.log"; then
    fail "confirmed firewall installation failed in an isolated namespace"
  fi
  SUCCESS="$TMP/namespace-success"
  SUCCESS_CONFIG="$SUCCESS/cronos/firewall.nft"
  SUCCESS_UNIT="$SUCCESS/systemd/cronos-firewall.service"
  [[ -f "$SUCCESS_CONFIG" && ! -L "$SUCCESS_CONFIG" ]] || fail "firewall rules were not installed"
  [[ -f "$SUCCESS_UNIT" && ! -L "$SUCCESS_UNIT" ]] || fail "firewall systemd unit was not installed"
  [[ "$(stat -c %a "$SUCCESS_CONFIG")" == 644 ]] || fail "firewall config permissions are not 0644"
  [[ "$(stat -c %a "$SUCCESS_UNIT")" == 644 ]] || fail "firewall unit permissions are not 0644"
  cmp -s "$RULES" "$SUCCESS_CONFIG" || fail "installed firewall config differs from the reviewed source"
  cmp -s "$UNIT" "$SUCCESS_UNIT" || fail "installed firewall unit differs from the reviewed source"
  [[ -f "$TMP/namespace-success.active" ]] || fail "systemctl did not report the firewall enabled and active"
  grep -Fq 'Cronos firewall installed and active' "$TMP/success.log" || fail "successful activation was not reported"
  pass "confirmed firewall installation creates only Cronos files and activates its service in isolation"

  before_config="$(sha256sum "$SUCCESS_CONFIG" | awk '{print $1}')"
  before_unit="$(sha256sum "$SUCCESS_UNIT" | awk '{print $1}')"
  if run_firewall namespace-success --apply --yes > "$TMP/repeat.log" 2>&1; then
    fail "repeat firewall apply silently accepted existing files"
  fi
  [[ "$before_config" == "$(sha256sum "$SUCCESS_CONFIG" | awk '{print $1}')" ]] || fail "repeat firewall setup modified existing rules"
  [[ "$before_unit" == "$(sha256sum "$SUCCESS_UNIT" | awk '{print $1}')" ]] || fail "repeat firewall setup modified existing service"
  pass "repeat setup refuses to overwrite existing Cronos firewall files"

  if MOCK_ENABLE_FAIL=1 run_firewall namespace-failed --apply --yes > "$TMP/rollback.log" 2>&1; then
    fail "a failed service activation unexpectedly returned success"
  fi
  [[ ! -e "$TMP/namespace-failed/cronos/firewall.nft" ]] || fail "failed activation left a firewall config behind"
  [[ ! -e "$TMP/namespace-failed/systemd/cronos-firewall.service" ]] || fail "failed activation left a systemd unit behind"
  [[ ! -e "$TMP/namespace-failed.active" ]] || fail "failed activation left the service active"
  pass "failed service activation rolls back the new Cronos-only files"
else
  printf 'SKIP: unprivileged user namespaces are unavailable; successful root-only firewall apply remains a fresh-install acceptance gate.\n'
fi

if grep -Eiq 'flush[[:space:]]+ruleset|policy[[:space:]]+accept;.*input|tcp dport|udp dport' "$RULES"; then
  fail "the static firewall policy contains a destructive or unsolicited inbound allowance"
fi
pass "the managed firewall contains no ruleset flush or open inbound service ports"

printf '\nFirewall setup tests: PASS\n'
