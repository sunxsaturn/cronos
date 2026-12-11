#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/configure-base-services.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cronos-base-services-test.XXXXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT

fail() { printf 'Base service test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

BIN="$TMP/bin"
mkdir -p "$BIN"

cat > "$BIN/systemctl" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
log="$MOCK_ACTIONS"
state="$MOCK_STATE_DIR"
action="$1"
if [[ "$action" == show ]]; then
  unit="$2"
  property="$3"
  file="$state/$unit"
  case "$property" in
    --property=LoadState) key=load ;;
    --property=UnitFileState) key=enabled ;;
    --property=ActiveState) key=active ;;
    *) exit 91 ;;
  esac
  if [[ -f "$file.$key" ]]; then
    cat "$file.$key"
  else
    case "$key" in
      load) printf 'not-found\n' ;;
      enabled) printf 'disabled\n' ;;
      active) printf 'inactive\n' ;;
    esac
  fi
  exit 0
fi

printf '%s\n' "$*" >> "$log"
unit="${!#}"
file="$state/$unit"
case "$action" in
  enable)
    [[ "${MOCK_FAIL_UNIT:-}" != "$unit" ]] || exit 2
    printf 'enabled\n' > "$file.enabled"
    if [[ "${2:-}" == --now ]]; then printf 'active\n' > "$file.active"; fi
    ;;
  start)
    [[ "${MOCK_FAIL_UNIT:-}" != "$unit" ]] || exit 2
    printf 'active\n' > "$file.active"
    ;;
  stop)
    printf 'inactive\n' > "$file.active"
    ;;
  disable)
    printf 'disabled\n' > "$file.enabled"
    ;;
  *) exit 92 ;;
esac
MOCK
chmod +x "$BIN/systemctl"

make_state() {
  local name="$1"
  local dir="$TMP/$name"
  mkdir -p "$dir/state" "$dir/lock"
  for unit in NetworkManager.service bluetooth.service; do
    printf 'loaded\n' > "$dir/state/$unit.load"
    printf 'disabled\n' > "$dir/state/$unit.enabled"
    printf 'inactive\n' > "$dir/state/$unit.active"
  done
  printf 'not-found\n' > "$dir/state/systemd-networkd.service.load"
  printf 'not-found\n' > "$dir/state/connman.service.load"
  printf 'not-found\n' > "$dir/state/dhcpcd.service.load"
  printf '%s\n' "$dir"
}

run_services() {
  local name="$1"
  shift
  local dir="$TMP/$name"
  env \
    PATH="$BIN:$PATH" \
    MOCK_STATE_DIR="$dir/state" \
    MOCK_ACTIONS="$dir/actions.log" \
    CRONOS_BASE_SERVICES_TEST_MODE=1 \
    CRONOS_BASE_SERVICES_SYSTEMCTL="$BIN/systemctl" \
    CRONOS_BASE_SERVICES_LOCK="$dir/lock/services.lock" \
    bash "$SCRIPT" "$@"
}

# Both service units must be present before the setup is allowed to proceed.
DUMMY="$(make_state dry-run)"
: > "$DUMMY/actions.log"
preview="$(run_services dry-run --dry-run)" || fail "read-only service preview failed"
grep -Fq 'NetworkManager.service' <<< "$preview" || fail "NetworkManager plan was not reported"
grep -Fq 'bluetooth.service' <<< "$preview" || fail "Bluetooth plan was not reported"
[[ ! -s "$DUMMY/actions.log" ]] || fail "dry-run changed systemd state"
[[ ! -e "$DUMMY/lock/services.lock" ]] || fail "dry-run created a lock file"
pass "dry-run reports NetworkManager and Bluetooth without changing service state"

if env -u CRONOS_BASE_SERVICES_TEST_MODE -u CRONOS_INSTALLER_APPROVED bash "$SCRIPT" --apply --yes > "$TMP/unapproved-yes.log" 2>&1; then
  fail "--yes bypassed the explicit installer approval gate"
fi
grep -Fq -- "--yes is reserved for the top-level installer" "$TMP/unapproved-yes.log" ||
  { cat "$TMP/unapproved-yes.log" >&2; fail "unattended service approval refusal was not reported"; }
pass "unattended service apply requires top-level installer approval"

# An active/enabled alternate network manager blocks setup before any action.
CONFLICT="$(make_state conflict)"
printf 'loaded\n' > "$CONFLICT/state/systemd-networkd.service.load"
printf 'enabled\n' > "$CONFLICT/state/systemd-networkd.service.enabled"
printf 'active\n' > "$CONFLICT/state/systemd-networkd.service.active"
if run_services conflict --dry-run > "$TMP/conflict.log" 2>&1; then
  fail "active systemd-networkd was accepted"
fi
grep -Fq 'systemd-networkd.service is active or enabled' "$TMP/conflict.log" || fail "conflicting manager refusal was not reported"
[[ ! -s "$CONFLICT/actions.log" ]] || fail "conflict handling changed service state"
pass "active or enabled alternative network managers are preserved"

# Runtime-enabled units are active at the current boot even if the persistent
# enablement state is disabled, so they must block the Cronos network setup.
RUNTIME="$(make_state runtime-enabled)"
printf 'loaded\n' > "$RUNTIME/state/connman.service.load"
printf 'enabled-runtime\n' > "$RUNTIME/state/connman.service.enabled"
printf 'inactive\n' > "$RUNTIME/state/connman.service.active"
if run_services runtime-enabled --dry-run > "$TMP/runtime-enabled.log" 2>&1; then
  fail "runtime-enabled ConnMan was accepted"
fi
grep -Fq "connman.service is active or enabled" "$TMP/runtime-enabled.log" ||
  fail "runtime-enabled conflict was not reported"
[[ ! -s "$RUNTIME/actions.log" ]] || fail "runtime-enabled conflict changed service state"
pass "runtime-enabled and linked network managers are preserved and block installation"

# A unit masked after it was started can remain active; LoadState=masked must
# not cause the preflight to skip its active-state check.
MASKED_ACTIVE="$(make_state masked-active-conflict)"
printf 'masked\n' > "$MASKED_ACTIVE/state/systemd-networkd.service.load"
printf 'masked\n' > "$MASKED_ACTIVE/state/systemd-networkd.service.enabled"
printf 'active\n' > "$MASKED_ACTIVE/state/systemd-networkd.service.active"
if run_services masked-active-conflict --dry-run > "$TMP/masked-active.log" 2>&1; then
  fail "an active masked network manager was accepted"
fi
grep -Fq 'systemd-networkd.service is active or enabled' "$TMP/masked-active.log" ||
  fail "active masked manager was not reported"
[[ ! -s "$MASKED_ACTIVE/actions.log" ]] || fail "active masked manager changed service state"
pass "a masked-but-active network manager still blocks installation"

# Masked target units are never unmasked or modified.
MASKED="$(make_state masked)"
printf 'masked\n' > "$MASKED/state/bluetooth.service.enabled"
if run_services masked --dry-run > "$TMP/masked.log" 2>&1; then
  fail "a masked Bluetooth service was accepted"
fi
grep -Fq 'bluetooth.service is masked' "$TMP/masked.log" || fail "masked service refusal was not reported"
[[ ! -s "$MASKED/actions.log" ]] || fail "masked service handling changed service state"
pass "masked target services are preserved and cause a safe stop"

# Existing active/enabled services remain untouched.
ALREADY="$(make_state already)"
for unit in NetworkManager.service bluetooth.service; do
  printf 'enabled\n' > "$ALREADY/state/$unit.enabled"
  printf 'active\n' > "$ALREADY/state/$unit.active"
done
if ! run_services already --dry-run > "$TMP/already.log"; then
  fail "already configured services were not accepted by the read-only preview"
fi
[[ ! -s "$ALREADY/actions.log" ]] || fail "preview changed already-correct services"
grep -Eq 'NetworkManager\.service[[:space:]]+enabled=enabled[[:space:]]+active=active' "$TMP/already.log" || fail "existing service states were not reported"
pass "already enabled/active services are reported without a restart"

# Full apply paths run inside a rootless user namespace and all systemctl
# operations are mocked. Nothing touches the host service manager.
if command -v unshare >/dev/null 2>&1 && unshare --user --map-root-user true >/dev/null 2>&1; then
  run_namespace() {
    local name="$1"
    shift
    local dir="$TMP/$name"
    unshare --user --map-root-user -- env \
      PATH="$BIN:$PATH" \
      MOCK_STATE_DIR="$dir/state" \
      MOCK_ACTIONS="$dir/actions.log" \
      MOCK_FAIL_UNIT="${MOCK_FAIL_UNIT:-}" \
      CRONOS_BASE_SERVICES_TEST_MODE=1 \
      CRONOS_BASE_SERVICES_SYSTEMCTL="$BIN/systemctl" \
      CRONOS_BASE_SERVICES_LOCK="$dir/lock/services.lock" \
      bash "$SCRIPT" "$@"
  }

  if ! run_namespace already --apply --yes > "$TMP/already-apply.log"; then
    fail "already enabled/active services were not accepted by apply"
  fi
  [[ ! -s "$ALREADY/actions.log" ]] || fail "idempotent apply restarted or re-enabled an already-correct service"
  grep -Fq 'NetworkManager and Bluetooth are enabled and active' "$TMP/already-apply.log" || fail "idempotent apply success was not reported"
  pass "apply preserves already enabled/active services without restart"

  APPROVED="$(make_state namespace-success)"
  if ! run_namespace namespace-success --apply --yes > "$TMP/success.log"; then
    fail "explicitly approved service setup failed in isolated namespace"
  fi
  for unit in NetworkManager.service bluetooth.service; do
    [[ "$(cat "$APPROVED/state/$unit.enabled")" == enabled ]] || fail "$unit was not enabled"
    [[ "$(cat "$APPROVED/state/$unit.active")" == active ]] || fail "$unit was not started"
  done
  grep -Fq 'enable --now NetworkManager.service' "$APPROVED/actions.log" || fail "NetworkManager was not enabled/started"
  grep -Fq 'enable --now bluetooth.service' "$APPROVED/actions.log" || fail "Bluetooth was not enabled/started"
  pass "approved apply enables and starts both required services"

  # A failed second service rolls back NetworkManager to its exact old state.
  FAILED="$(make_state namespace-rollback)"
  if MOCK_FAIL_UNIT=bluetooth.service run_namespace namespace-rollback --apply --yes > "$TMP/rollback.log" 2>&1; then
    fail "failed Bluetooth activation unexpectedly succeeded"
  fi
  [[ "$(cat "$FAILED/state/NetworkManager.service.enabled")" == disabled ]] || fail "NetworkManager enablement was not rolled back"
  [[ "$(cat "$FAILED/state/NetworkManager.service.active")" == inactive ]] || fail "NetworkManager activity was not rolled back"
  [[ "$(cat "$FAILED/state/bluetooth.service.enabled")" == disabled ]] || fail "Bluetooth enablement changed on failed activation"
  [[ "$(cat "$FAILED/state/bluetooth.service.active")" == inactive ]] || fail "Bluetooth activity changed on failed activation"
  grep -Fq 'disable NetworkManager.service' "$FAILED/actions.log" || fail "rollback did not disable newly enabled NetworkManager"
  grep -Fq 'stop NetworkManager.service' "$FAILED/actions.log" || fail "rollback did not stop newly started NetworkManager"
  pass "partial service activation failure restores only Cronos changes"

  # If NetworkManager was running but disabled, enabling it must not stop it
  # during rollback of a later Bluetooth failure.
  PARTIAL="$(make_state namespace-partial)"
  printf 'active\n' > "$PARTIAL/state/NetworkManager.service.active"
  if MOCK_FAIL_UNIT=bluetooth.service run_namespace namespace-partial --apply --yes > "$TMP/partial.log" 2>&1; then
    fail "partial setup failure unexpectedly succeeded"
  fi
  [[ "$(cat "$PARTIAL/state/NetworkManager.service.active")" == active ]] || fail "rollback stopped a previously active NetworkManager"
  [[ "$(cat "$PARTIAL/state/NetworkManager.service.enabled")" == disabled ]] || fail "rollback did not restore disabled enablement"
  pass "rollback preserves services that were already active before Cronos setup"
else
  printf 'SKIP: unprivileged user namespaces are unavailable; root-only service apply remains a fresh-install acceptance gate.\n'
fi

printf '\nBase service setup tests: PASS\n'
