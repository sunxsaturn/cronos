#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/configure-thunar.sh"
TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT
fail() { printf 'Thunar test: FAIL: %s\n' "$*" >&2; exit 1; }
assert_eq() { [[ "$1" == "$2" ]] || fail "$3"; }
[[ "$EUID" -ne 0 ]] || fail "run as an unprivileged desktop user"
BIN="$TMP/bin"; DB="$TMP/db"; HOME_DIR="$TMP/home"
mkdir -p "$BIN" "$DB" "$HOME_DIR"
printf '#!/usr/bin/env bash\nexit 0\n' >"$BIN/thunar"
cat >"$BIN/xfconf-query" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
channel= property= action= new_type= new_value= create=0
while (($#)); do
  case "$1" in
    --channel) channel="$2"; shift 2 ;;
    --property) property="$2"; shift 2 ;;
    --list) action=list; shift ;;
    --create) create=1; shift ;;
    --type) new_type="$2"; shift 2 ;;
    --set) new_value="$2"; action=set; shift 2 ;;
    --reset) action=reset; shift ;;
    *) exit 2 ;;
  esac
done
[[ "$channel" == thunar || "$channel" == thunar-volman ]] || exit 2
if [[ "$action" == list ]]; then
  [[ "$MOCK_FAIL_LIST" != 1 ]] || exit 3
  exit 0
fi
key="$(printf '%s' "$property" | tr -c 'A-Za-z0-9' '_')"
value_file="$MOCK_DB/$key.value"; type_file="$MOCK_DB/$key.type"
case "$action" in
  "") [[ -f "$value_file" ]] || exit 1; cat "$value_file"; printf '\n' ;;
  set)
    if [[ -n "$MOCK_FAIL_PROPERTY" && "$property" == "$MOCK_FAIL_PROPERTY" && ! -e "$MOCK_FAIL_MARKER" ]]; then
      : >"$MOCK_FAIL_MARKER"; exit 17
    fi
    if [[ "$create" == 1 && -f "$value_file" ]]; then exit 1; fi
    if [[ "$create" == 0 && ! -f "$value_file" ]]; then exit 1; fi
    printf '%s' "$new_value" >"$value_file"
    if [[ "$create" == 1 ]]; then printf '%s' "$new_type" >"$type_file"; fi
    ;;
  reset) rm -f "$value_file" "$type_file" ;;
  *) exit 2 ;;
esac
MOCK
chmod +x "$BIN/thunar" "$BIN/xfconf-query"
reset_case() {
  rm -rf "$DB" "$HOME_DIR"; mkdir -p "$DB" "$HOME_DIR"
  export HOME="$HOME_DIR" XDG_STATE_HOME="$HOME_DIR/.local/state"
  export MOCK_DB="$DB" PATH="$BIN:/usr/bin:/bin" CRONOS_XFCONF_QUERY="$BIN/xfconf-query"
  export MOCK_FAIL_PROPERTY='' MOCK_FAIL_MARKER="$TMP/fail-once" MOCK_FAIL_LIST=0
}
seed() {
  local key
  key="$(printf '%s' "$1" | tr -c 'A-Za-z0-9' '_')"
  printf '%s' "$2" >"$DB/$key.value"; printf '%s' "$3" >"$DB/$key.type"
}
if grep -Fq -- '--property "$path" --get' "$SCRIPT" || grep -Fq -- '--property "$path" --get-type' "$SCRIPT"; then
  fail "the Thunar helper invokes unsupported xfconf-query read options"
fi
reset_case
"$SCRIPT" --dry-run >"$TMP/dry-run.log"
grep -q 'Detailed list view' "$TMP/dry-run.log" || fail "dry-run omitted detailed view"
grep -q 'Mount removable drives when connected' "$TMP/dry-run.log" || fail "dry-run omitted removable-drive automount"
grep -q 'Mount removable media when inserted' "$TMP/dry-run.log" || fail "dry-run omitted inserted-media automount"
[[ ! -d "$XDG_STATE_HOME" ]] || fail "dry-run created state directory"
"$SCRIPT" --apply --yes >"$TMP/apply.log"
key="$(printf '%s' '/last-view' | tr -c 'A-Za-z0-9' '_')"
assert_eq "ThunarDetailsView" "$(cat "$DB/$key.value")" "detailed view value"
key="$(printf '%s' '/last-sort-order' | tr -c 'A-Za-z0-9' '_')"
assert_eq "GTK_SORT_ASCENDING" "$(cat "$DB/$key.value")" "sort order"
key="$(printf '%s' '/misc-folders-first' | tr -c 'A-Za-z0-9' '_')"
assert_eq "true" "$(cat "$DB/$key.value")" "folders-first value"
key="$(printf '%s' '/automount-drives/enabled' | tr -c 'A-Za-z0-9' '_')"
assert_eq "true" "$(cat "$DB/$key.value")" "removable-drive automount value"
key="$(printf '%s' '/automount-media/enabled' | tr -c 'A-Za-z0-9' '_')"
assert_eq "true" "$(cat "$DB/$key.value")" "inserted-media automount value"
key="$(printf '%s' '/autobrowse/enabled' | tr -c 'A-Za-z0-9' '_')"
assert_eq "false" "$(cat "$DB/$key.value")" "automatic browse should remain disabled"
key="$(printf '%s' '/autoopen/enabled' | tr -c 'A-Za-z0-9' '_')"
assert_eq "false" "$(cat "$DB/$key.value")" "automatic open should remain disabled"
key="$(printf '%s' '/autorun/enabled' | tr -c 'A-Za-z0-9' '_')"
assert_eq "false" "$(cat "$DB/$key.value")" "automatic command execution should remain disabled"
backup_root="$XDG_STATE_HOME/cronos/thunar"
backup_dir="$(find "$backup_root" -mindepth 1 -maxdepth 1 -type d -name 'backup-*' | head -n 1)"
assert_eq "thunar" "$(cat "$backup_dir/0.channel")" "backup did not record the Thunar channel"
assert_eq "thunar-volman" "$(cat "$backup_dir/10.channel")" "backup did not record the Thunar Volman channel"
before="$(find "$backup_root" -mindepth 1 -maxdepth 1 -type d -name 'backup-*' | wc -l)"
"$SCRIPT" --apply --yes >"$TMP/repeat.log"
grep -q 'already correct' "$TMP/repeat.log" || fail "repeat apply was not idempotent"
after="$(find "$backup_root" -mindepth 1 -maxdepth 1 -type d -name 'backup-*' | wc -l)"
assert_eq "$before" "$after" "repeat apply created redundant backup"
reset_case
seed "/last-view" "ThunarIconView" string
seed "/automount-drives/enabled" "false" bool
export MOCK_FAIL_PROPERTY="/automount-media/enabled"
"$SCRIPT" --apply --yes >"$TMP/rollback.log" 2>&1 && fail "injected failure unexpectedly succeeded"
key="$(printf '%s' '/last-view' | tr -c 'A-Za-z0-9' '_')"
assert_eq "ThunarIconView" "$(cat "$DB/$key.value")" "rollback did not restore original"
key="$(printf '%s' '/last-details-view-visible-columns' | tr -c 'A-Za-z0-9' '_')"
[[ ! -f "$DB/$key.value" ]] || fail "rollback left a new property behind"
key="$(printf '%s' '/automount-drives/enabled' | tr -c 'A-Za-z0-9' '_')"
assert_eq "false" "$(cat "$DB/$key.value")" "rollback did not restore the previous Thunar Volman value"
key="$(printf '%s' '/automount-media/enabled' | tr -c 'A-Za-z0-9' '_')"
[[ ! -f "$DB/$key.value" ]] || fail "rollback left a new Thunar Volman property behind"
grep -q 'rolled back' "$TMP/rollback.log" || fail "rollback was not reported"
reset_case
export MOCK_FAIL_LIST=1
"$SCRIPT" --dry-run >"$TMP/unavailable.log" 2>&1 && fail "unavailable Xfconf was accepted"
grep -q 'could not access the Thunar Xfconf channel' "$TMP/unavailable.log" || fail "Xfconf failure message missing"
printf 'Thunar configurator tests: PASS\n'
