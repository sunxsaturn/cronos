#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

MODE="dry-run"
CONFIRM_YES=0
TEST_MODE="${CRONOS_FIREWALL_TEST_MODE:-0}"
fail() { printf 'cronos firewall setup: ERROR: %s\n' "$*" >&2; exit 1; }
say() { printf 'cronos firewall setup: %s\n' "$*"; }

usage() {
  cat <<'USAGE'
Usage: scripts/configure-firewall.sh [--dry-run | --apply [--yes]]

The default is a read-only preview. --apply installs a dedicated nftables
table and systemd unit after exact confirmation. It refuses to replace any
existing Cronos files, active firewall manager, or non-empty nftables ruleset.

--apply --yes is reserved for a main installer transaction that has already
received the user's explicit approval. It must not be used unattended.
USAGE
}
while (($#)); do
  case "$1" in
    --dry-run) MODE="dry-run"; shift ;;
    --apply) MODE="apply"; shift ;;
    --yes) CONFIRM_YES=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) fail "unknown argument: $1 (try --help)" ;;
  esac
done
[[ "$MODE" == "apply" || "$CONFIRM_YES" -eq 0 ]] || fail "--yes is valid only with --apply."

[[ "$TEST_MODE" == "0" || "$TEST_MODE" == "1" ]] || fail "the test-mode flag is invalid."
if [[ "$CONFIRM_YES" -eq 1 && "$TEST_MODE" != "1" && "${CRONOS_INSTALLER_APPROVED:-0}" != "1" ]]; then
  fail "--yes is reserved for the top-level installer after explicit user approval."
fi

[[ "$TEST_MODE" == "0" || "$TEST_MODE" == "1" ]] || fail "the test-mode flag is invalid."
if [[ "$CONFIRM_YES" -eq 1 && "$TEST_MODE" != "1" && "${CRONOS_INSTALLER_APPROVED:-0}" != "1" ]]; then
  fail "--yes is reserved for the top-level installer after explicit user approval."
fi

ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
RULES_SOURCE="$ROOT/config/nftables/cronos-firewall.nft"
UNIT_SOURCE="$ROOT/config/systemd/system/cronos-firewall.service"
CONFIG_DIR="${CRONOS_FIREWALL_CONFIG_DIR:-/etc/cronos}"
CONFIG_FILE="${CRONOS_FIREWALL_CONFIG_FILE:-$CONFIG_DIR/firewall.nft}"
UNIT_FILE="${CRONOS_FIREWALL_UNIT_FILE:-/etc/systemd/system/cronos-firewall.service}"
NFT_BIN="${CRONOS_FIREWALL_NFT:-/usr/bin/nft}"
SYSTEMCTL_BIN="${CRONOS_FIREWALL_SYSTEMCTL:-/usr/bin/systemctl}"
SYSTEMD_ANALYZE_BIN="${CRONOS_FIREWALL_SYSTEMD_ANALYZE:-/usr/bin/systemd-analyze}"

for path in "$CONFIG_DIR" "$CONFIG_FILE" "$UNIT_FILE"; do
  [[ "$path" == /* ]] || fail "system paths must be absolute."
done
[[ "$CONFIG_FILE" == "$CONFIG_DIR/firewall.nft" ]] ||
  fail "the managed firewall path must be firewall.nft inside the Cronos config directory."
ALLOW_TEST_PATHS="${CRONOS_FIREWALL_ALLOW_TEST_PATHS:-0}"
[[ "$ALLOW_TEST_PATHS" == "0" || "$ALLOW_TEST_PATHS" == "1" ]] || fail "the test-path flag is invalid."
if [[ "$TEST_MODE" != "1" && "$ALLOW_TEST_PATHS" == "1" ]]; then
  fail "test destination overrides are unavailable outside isolated test mode."
fi
if [[ "$ALLOW_TEST_PATHS" != "1" ]]; then
  [[ "$CONFIG_DIR" == "/etc/cronos" &&
     "$CONFIG_FILE" == "/etc/cronos/firewall.nft" &&
     "$UNIT_FILE" == "/etc/systemd/system/cronos-firewall.service" ]] ||
    fail "production firewall destinations are fixed to /etc/cronos and /etc/systemd/system."
  [[ "$NFT_BIN" == "/usr/bin/nft" &&
     "$SYSTEMCTL_BIN" == "/usr/bin/systemctl" &&
     "$SYSTEMD_ANALYZE_BIN" == "/usr/bin/systemd-analyze" ]] ||
    fail "production firewall tools must use the verified Arch system binaries."
fi

for command_name in realpath install mktemp ln rm mkdir rmdir cmp grep dirname; do
  command -v "$command_name" >/dev/null 2>&1 || fail "required command '$command_name' is missing."
done
command -v "$NFT_BIN" >/dev/null 2>&1 || fail "nftables is unavailable; no firewall settings were changed."
command -v "$SYSTEMCTL_BIN" >/dev/null 2>&1 || fail "systemctl is unavailable."
command -v "$SYSTEMD_ANALYZE_BIN" >/dev/null 2>&1 || fail "systemd-analyze is unavailable."

[[ -f "$RULES_SOURCE" && ! -L "$RULES_SOURCE" ]] || fail "the Cronos nftables source is missing or is a symlink."
[[ -f "$UNIT_SOURCE" && ! -L "$UNIT_SOURCE" ]] || fail "the Cronos firewall unit source is missing or is a symlink."
grep -Fq 'table inet cronos_filter {' "$RULES_SOURCE" || fail "the firewall rules do not define the Cronos-owned table."
grep -Fq 'policy drop;' "$RULES_SOURCE" || fail "the firewall must default to drop inbound and forwarded traffic."
grep -Fq 'policy accept;' "$RULES_SOURCE" || fail "outbound traffic must remain allowed."
grep -Fq 'ExecStop=/usr/bin/nft delete table inet cronos_filter' "$UNIT_SOURCE" ||
  fail "the systemd unit must stop only the Cronos-owned firewall table."

[[ ! -L "$CONFIG_DIR" ]] || fail "the Cronos configuration directory is a symlink; it was preserved."
if [[ -e "$CONFIG_DIR" ]]; then
  [[ -d "$CONFIG_DIR" ]] || fail "the Cronos configuration path is not a directory; it was preserved."
fi
[[ ! -e "$CONFIG_FILE" && ! -L "$CONFIG_FILE" ]] ||
  fail "an existing firewall configuration was found; it was preserved."
UNIT_DIR="$(dirname -- "$UNIT_FILE")"
[[ ! -L "$UNIT_DIR" ]] || fail "the systemd unit directory is a symlink; no files were changed."
[[ -e "$UNIT_DIR" && -d "$UNIT_DIR" ]] || fail "the systemd unit directory is unavailable."
[[ ! -e "$UNIT_FILE" && ! -L "$UNIT_FILE" ]] ||
  fail "an existing Cronos firewall service file was found; it was preserved."

say "planned firewall policy:"
printf '  Input: drop unsolicited inbound traffic; accept loopback, established traffic, essential ICMP errors and IPv6 neighbour/router discovery.\n'
printf '  Forward: drop all forwarded traffic.\n'
printf '  Output: allow outbound traffic.\n'
printf '  Open inbound service ports: none.\n'
printf '  Dedicated table: inet cronos_filter\n'
printf '  Config: %s\n' "$CONFIG_FILE"
printf '  Service: %s\n' "$UNIT_FILE"
printf '  Conflict handling: refuse active/enabled firewall managers and any existing nftables ruleset.\n'

if [[ "$MODE" == "dry-run" ]]; then
  say "preview only; no firewall rules, systemd units, packages or files were changed."
  exit 0
fi

[[ "$EUID" -eq 0 ]] || fail "--apply requires root; no firewall changes were made."
if [[ "$CONFIRM_YES" -eq 0 ]]; then
  [[ -t 0 && -t 1 && -r /dev/tty ]] ||
    fail "--apply requires an interactive terminal; no firewall changes were made."
  printf '\nInstall and enable the Cronos default-deny inbound firewall? Existing firewall rules will not be replaced. [yes/NO] '
  IFS= read -r answer </dev/tty || fail "could not read explicit approval."
  [[ "$answer" == "yes" ]] || { say "cancelled; no firewall changes were made."; exit 0; }
fi

# Never layer this policy over another active/enabled firewall manager.
for unit in ufw.service firewalld.service nftables.service iptables.service ip6tables.service; do
  if "$SYSTEMCTL_BIN" is-active --quiet "$unit"; then
    fail "$unit is active; the existing firewall was preserved."
  fi
  if "$SYSTEMCTL_BIN" is-enabled --quiet "$unit"; then
    fail "$unit is enabled; the existing firewall was preserved."
  fi
done

# Cronos only installs on an empty ruleset. This avoids overriding a user's
# current rules, container networking, VPN rules, or other firewall services.
ruleset="$("$NFT_BIN" list ruleset 2>&1)" ||
  fail "could not read the current nftables ruleset: $ruleset"
if [[ -n "${ruleset//[[:space:]]/}" ]]; then
  fail "the current nftables ruleset is not empty; it was preserved for manual review."
fi

"$NFT_BIN" --check --file "$RULES_SOURCE" ||
  fail "nftables rejected the proposed rules; no files or live rules were changed."
"$SYSTEMD_ANALYZE_BIN" verify "$UNIT_SOURCE" ||
  fail "systemd rejected the Cronos firewall service; no files or live rules were changed."

created_config=0
created_unit=0
config_dir_created=0
service_attempted=0
config_temp=""
unit_temp=""
rollback() {
  if [[ "$service_attempted" -eq 1 ]]; then
    "$SYSTEMCTL_BIN" disable --now cronos-firewall.service >/dev/null 2>&1 || true
  fi
  [[ -z "$config_temp" || ! -e "$config_temp" ]] || rm -f -- "$config_temp"
  [[ -z "$unit_temp" || ! -e "$unit_temp" ]] || rm -f -- "$unit_temp"
  if [[ "$created_unit" -eq 1 && -f "$UNIT_FILE" && ! -L "$UNIT_FILE" ]] &&
     cmp -s -- "$UNIT_SOURCE" "$UNIT_FILE"; then
    rm -f -- "$UNIT_FILE"
  fi
  if [[ "$created_config" -eq 1 && -f "$CONFIG_FILE" && ! -L "$CONFIG_FILE" ]] &&
     cmp -s -- "$RULES_SOURCE" "$CONFIG_FILE"; then
    rm -f -- "$CONFIG_FILE"
  fi
  "$SYSTEMCTL_BIN" daemon-reload >/dev/null 2>&1 || true
  if [[ "$config_dir_created" -eq 1 && -d "$CONFIG_DIR" ]]; then
    rmdir -- "$CONFIG_DIR" 2>/dev/null || true
  fi
}

if [[ ! -e "$CONFIG_DIR" ]]; then
  mkdir -m 0755 -- "$CONFIG_DIR" || fail "could not create $CONFIG_DIR."
  config_dir_created=1
fi
[[ ! -L "$CONFIG_DIR" && -d "$CONFIG_DIR" ]] ||
  fail "the Cronos firewall directory changed during setup; it was preserved."
[[ ! -e "$CONFIG_FILE" && ! -L "$CONFIG_FILE" && ! -e "$UNIT_FILE" && ! -L "$UNIT_FILE" ]] ||
  fail "a managed firewall destination appeared during setup; existing files were preserved."

config_temp="$(mktemp "$CONFIG_DIR/.firewall.nft.cronos.XXXXXXXX")" ||
  { rollback; fail "could not create a staged firewall configuration."; }
unit_temp="$(mktemp "$UNIT_DIR/.cronos-firewall.service.XXXXXXXX")" ||
  { rollback; fail "could not create a staged systemd unit."; }

if ! install -m 0644 -- "$RULES_SOURCE" "$config_temp"; then
  rollback
  fail "could not stage the firewall rules."
fi
if ! install -m 0644 -- "$UNIT_SOURCE" "$unit_temp"; then
  rollback
  fail "could not stage the firewall service."
fi

if ! ln -- "$config_temp" "$CONFIG_FILE"; then
  rollback
  fail "could not install the firewall config without overwriting another file."
fi
created_config=1
if ! ln -- "$unit_temp" "$UNIT_FILE"; then
  rollback
  fail "could not install the service unit without overwriting another file."
fi
created_unit=1
rm -f -- "$config_temp" "$unit_temp"
config_temp=""
unit_temp=""

if ! "$SYSTEMCTL_BIN" daemon-reload; then
  rollback
  fail "systemd could not reload unit files; the new config was rolled back."
fi
service_attempted=1
if ! "$SYSTEMCTL_BIN" enable --now cronos-firewall.service; then
  rollback
  fail "systemd could not enable the firewall; new Cronos files were rolled back."
fi
if ! "$SYSTEMCTL_BIN" is-active --quiet cronos-firewall.service; then
  rollback
  fail "the firewall service did not become active; new Cronos files were rolled back."
fi

say "Cronos firewall installed and active."
say "No application ports were opened and no existing firewall rules were replaced."
say "To add a future inbound exception, make a separate reviewed change; do not disable the whole firewall."
