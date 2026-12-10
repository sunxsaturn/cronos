#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
export LC_ALL=C
MODE="--dry-run"
CONFIRM_YES=0
TEST_MODE="${CRONOS_PACMAN_NORMALIZE_TEST_MODE:-0}"
PACMAN_CONF_FILE="${CRONOS_PACMAN_CONF_FILE:-/etc/pacman.conf}"
PACMAN_CONF_BIN="${CRONOS_PACMAN_CONF_BIN:-/usr/bin/pacman-conf}"
fail() { printf 'cronos repository normalizer: ERROR: %s\n' "$*" >&2; exit 1; }
say() { printf 'cronos repository normalizer: %s\n' "$*"; }
while (($#)); do
  case "$1" in
    --dry-run) MODE="--dry-run"; shift ;;
    --apply) MODE="--apply"; shift ;;
    --yes) CONFIRM_YES=1; shift ;;
    -h|--help) printf 'Usage: normalize-pacman-conf.sh [--dry-run | --apply [--yes]]\n'; exit 0 ;;
    *) fail "unknown argument: $1" ;;
  esac
done
[[ "$MODE" == "--apply" || "$CONFIRM_YES" -eq 0 ]] || fail "--yes is valid only with --apply."
[[ "$TEST_MODE" == 0 || "$TEST_MODE" == 1 ]] || fail "invalid test mode."
if [[ "$CONFIRM_YES" -eq 1 && "$TEST_MODE" != 1 && "${CRONOS_INSTALLER_APPROVED:-0}" != 1 ]]; then
  fail "--yes is reserved for the already-approved Cronos installer transaction."
fi
for command_name in "$PACMAN_CONF_BIN" awk cmp cp chmod chown mktemp mv rm dirname; do
  command -v "$command_name" >/dev/null 2>&1 || fail "required command '$command_name' is missing."
done
[[ -f "$PACMAN_CONF_FILE" && ! -L "$PACMAN_CONF_FILE" && -r "$PACMAN_CONF_FILE" ]] ||
  fail "pacman.conf is missing, unreadable, or a symlink; it was preserved."
repo_output="$(awk '
/^[[:space:]]*\[[^]]+\][[:space:]]*(#.*)?$/ {
  name = $0
  sub(/^[[:space:]]*\[/, "", name)
  sub(/\].*$/, "", name)
  if (name != "options") print name
}' "$PACMAN_CONF_FILE")" ||
  fail "cannot inspect the configured repository sections: $PACMAN_CONF_FILE"
declare -a unsupported=()
while IFS= read -r repo; do
  [[ -n "$repo" ]] || continue
  case "$repo" in core|extra|multilib) ;; *) unsupported+=("$repo") ;; esac
done <<< "$repo_output"
say "Official repository policy: core, extra and multilib only."
if (("${#unsupported[@]}" > 0)); then
  printf 'Repositories that will be disabled: %s\n' "$(IFS=', '; printf '%s' "${unsupported[*]}")"
else
  say "No unsupported active repository sections were detected."
fi
say "Custom Server/Include sources will be replaced by /etc/pacman.d/mirrorlist."
[[ "$MODE" == "--apply" ]] || { say "dry-run only; pacman.conf was not changed."; exit 0; }
[[ "$EUID" -eq 0 ]] || fail "--apply requires root."
if [[ "$CONFIRM_YES" -eq 0 ]]; then
  [[ -t 0 && -t 1 && -r /dev/tty ]] || fail "--apply requires exact interactive confirmation yes."
  printf 'Normalize pacman.conf to official Arch repositories only? [yes/NO] '
  IFS= read -r answer </dev/tty || fail "could not read approval."
  [[ "$answer" == yes ]] || { say "cancelled; no changes were made."; exit 0; }
fi
directory="$(dirname -- "$PACMAN_CONF_FILE")"
temporary="$(mktemp "$directory/.pacman.conf.cronos.XXXXXXXX")" || fail "could not stage the normalized configuration."
backup_file=""
cleanup() { [[ -z "$temporary" || ! -e "$temporary" ]] || rm -f -- "$temporary"; }
trap cleanup EXIT

# Rebuild a single explicit config, so transitive Include files cannot re-enable
# a third-party repository. Preserve global options and repo signature settings.
if ! awk '
function add_body(value) {
  if (current == "options") options = options value "\n"
  else if (current == "disabled") disabled = disabled "# [cronos-disabled] " value "\n"
  else body[current] = body[current] value "\n"
}
/^[[:space:]]*\[[^]]+\][[:space:]]*(#.*)?$/ {
  section = $0
  sub(/^[[:space:]]*\[/, "", section)
  sub(/\].*$/, "", section)
  if (section == "options" || section == "core" || section == "extra" || section == "multilib") {
    current = section
  } else {
    current = "disabled"
    disabled = disabled "# [cronos] disabled unsupported repository section [" section "]\n"
  }
  next
}
{
  line = $0
  if (line ~ /^[[:space:]]*$/) next
  if (line == "# Cronos preserved but disabled the following unsupported configuration:") next
  if (line ~ /^[[:space:]]*#[[:space:]]*\[cronos/) {
    disabled = disabled line "\n"
    next
  }
  lower = tolower(line)
  if (current == "options") {
    if (lower ~ /^[[:space:]]*include[[:space:]]*=/)
      disabled = disabled "# [cronos-disabled] disabled options Include: " line "\n"
    else if (lower ~ /^[[:space:]]*siglevel[[:space:]]*=/) {
      if (lower !~ /^[[:space:]]*siglevel[[:space:]]*=[[:space:]]*required[[:space:]]+databaseoptional[[:space:]]*$/)
        disabled = disabled "# [cronos-disabled-security-override] replaced global signature policy: " line "\n"
    }
    else add_body(line)
  } else if (current == "core" || current == "extra" || current == "multilib") {
    if (lower ~ /^[[:space:]]*server[[:space:]]*=/)
      disabled = disabled "# [cronos-disabled-source] [" current "] " line "\n"
    else if (lower ~ /^[[:space:]]*include[[:space:]]*=/) {
      if (lower !~ /^[[:space:]]*include[[:space:]]*=[[:space:]]*\/etc\/pacman[.]d\/mirrorlist[[:space:]]*$/)
        disabled = disabled "# [cronos-disabled-source] [" current "] " line "\n"
    } else if (lower ~ /^[[:space:]]*siglevel[[:space:]]*=/)
      disabled = disabled "# [cronos-disabled-security-override] [" current "] " line "\n"
    else if (lower ~ /^[[:space:]]*usage[[:space:]]*=/ || line ~ /^[[:space:]]*($|#)/)
      add_body(line)
    else
      disabled = disabled "# [cronos-disabled] unsupported directive in [" current "]: " line "\n"
  } else {
    add_body(line)
  }
}
END {
  print "[options]"
  printf "%s", options
  print "SigLevel = Required DatabaseOptional"
  count = split("core extra multilib", repos, " ")
  for (i = 1; i <= count; i++) {
    current = repos[i]
    printf "\n[%s]\n", current
    printf "%s", body[current]
    print "Include = /etc/pacman.d/mirrorlist"
  }
  if (disabled != "") {
    print ""
    print "# Cronos preserved but disabled the following unsupported configuration:"
    printf "%s", disabled
  }
}' "$PACMAN_CONF_FILE" > "$temporary"; then
  fail "could not construct a safe official-only pacman.conf."
fi
if cmp -s -- "$PACMAN_CONF_FILE" "$temporary"; then
  rm -f -- "$temporary"
  temporary=""
  say "pacman.conf already uses only the canonical official repositories and mirrorlist."
  exit 0
fi
backup_file="$(mktemp "$PACMAN_CONF_FILE.cronos-backup.XXXXXXXX")" ||
  fail "could not create a private original-config backup."
cp -a -- "$PACMAN_CONF_FILE" "$backup_file" ||
  { rm -f -- "$backup_file"; fail "could not preserve the original pacman.conf."; }
chmod 0600 -- "$backup_file" || fail "could not secure the pacman.conf backup."
chown --reference="$PACMAN_CONF_FILE" "$temporary"
chmod --reference="$PACMAN_CONF_FILE" "$temporary"
mv -fT -- "$temporary" "$PACMAN_CONF_FILE"
temporary=""
repo_after="$("$PACMAN_CONF_BIN" --config "$PACMAN_CONF_FILE" --repo-list 2>&1)" ||
  { cp -a -- "$backup_file" "$PACMAN_CONF_FILE"; fail "pacman could not parse normalized config; original restored."; }
[[ "$repo_after" == $'core\nextra\nmultilib' ]] ||
  { cp -a -- "$backup_file" "$PACMAN_CONF_FILE"; fail "normalized repositories were not exactly core/extra/multilib; original restored."; }
say "Disabled every unsupported repository and normalized all official sources."
printf 'Original pacman.conf backup: %s\n' "$backup_file"
