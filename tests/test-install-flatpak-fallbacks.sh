#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/scripts/install-flatpak-fallbacks.sh"
TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT
BIN="$TMP/bin"
mkdir -p "$BIN"
fail() { printf 'Flatpak fallback test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }
[[ "$EUID" -ne 0 ]] || fail "run as the unprivileged desktop user"

cat > "$BIN/flatpak" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf '%s\n' "$*" >> "$MOCK_CALLS"
command_name="${1:-}"
shift || true
case "$command_name" in
  --version)
    printf 'Flatpak test mock 1.0\n'
    ;;
  list)
    [[ "$*" == "--user --app --columns=application" ]] || exit 91
    cat "$MOCK_INSTALLED"
    ;;
  remotes)
    [[ "$*" == "--user --columns=name,url" ]] || exit 92
    cat "$MOCK_REMOTES"
    ;;
  remote-add)
    [[ "$*" == "--user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo" ]] || exit 93
    if ! grep -q '^flathub[[:space:]]' "$MOCK_REMOTES"; then
      printf 'flathub\thttps://dl.flathub.org/repo/\n' >> "$MOCK_REMOTES"
    fi
    ;;
  remote-info)
    [[ "$1" == "--user" && "$2" == "flathub" ]] || exit 94
    [[ -n "$(awk '$1=="flathub"{print $2}' "$MOCK_REMOTES")" ]] || exit 95
    [[ "$(awk '$1=="flathub"{print $2}' "$MOCK_REMOTES")" == "https://dl.flathub.org/repo/" ]] || exit 96
    case "$3" in com.heroicgameslauncher.hgl|com.ktechpit.whatsie) ;; *) exit 97 ;; esac
    ;;
  install)
    [[ "$1" == "--user" && "$2" == "--assumeyes" && "$3" == "flathub" ]] || exit 98
    shift 3
    (("$#" > 0)) || exit 99
    for app in "$@"; do
      grep -Fxq -- "$app" "$MOCK_INSTALLED" || printf '%s\n' "$app" >> "$MOCK_INSTALLED"
    done
    ;;
  *)
    printf 'unexpected Flatpak command: %s\n' "$command_name" >&2
    exit 100
    ;;
esac
MOCK
chmod +x "$BIN/flatpak"

reset_state() {
  local name="$1"
  export HOME="$TMP/$name/home"
  export XDG_STATE_HOME="$HOME/.local/state"
  export MOCK_REMOTES="$TMP/$name/remotes"
  export MOCK_INSTALLED="$TMP/$name/installed"
  export MOCK_CALLS="$TMP/$name/calls"
  mkdir -p "$HOME" "$TMP/$name"
  : > "$MOCK_REMOTES"
  : > "$MOCK_INSTALLED"
  : > "$MOCK_CALLS"
}
run_flatpak() {
  CRONOS_FLATPAK_TEST_MODE=1 \
  CRONOS_FLATPAK_BIN="$BIN/flatpak" \
  MOCK_REMOTES="$MOCK_REMOTES" \
  MOCK_INSTALLED="$MOCK_INSTALLED" \
  MOCK_CALLS="$MOCK_CALLS" \
  bash "$SCRIPT" "$@"
}

reset_state fresh
preview="$(run_flatpak --dry-run)"
grep -Fq 'com.heroicgameslauncher.hgl' <<< "$preview" || fail "dry-run omitted Heroic"
grep -Fq 'com.ktechpit.whatsie' <<< "$preview" || fail "dry-run omitted Whatsie"
grep -Fq 'ADD per-user remote flathub' <<< "$preview" || fail "dry-run omitted the official Flathub remote plan"
[[ ! -s "$MOCK_REMOTES" ]] || fail "dry-run changed Flatpak remotes"
[[ ! -s "$MOCK_INSTALLED" ]] || fail "dry-run installed an application"
[[ ! -e "$XDG_STATE_HOME" ]] || fail "dry-run created Cronos state directories"
pass "dry-run previews only the approved Flathub IDs without changing the user installation"

if env -u CRONOS_INSTALLER_APPROVED HOME="$HOME" XDG_STATE_HOME="$XDG_STATE_HOME" \
  bash "$SCRIPT" --apply --yes > "$TMP/unapproved.log" 2>&1; then
  fail "unapproved unattended Flatpak installation unexpectedly succeeded"
fi
grep -Fq -- "--yes is reserved for the top-level installer" "$TMP/unapproved.log" ||
  fail "unattended Flatpak approval refusal was not reported"
pass "unattended Flatpak installation requires prior installer approval"

reset_state malicious
printf 'flathub\thttps://example.invalid/repo/\n' > "$MOCK_REMOTES"
if run_flatpak --dry-run > "$TMP/wrong-remote.log" 2>&1; then
  fail "a non-official Flathub URL was accepted"
fi
grep -Fq 'different URL; it was preserved' "$TMP/wrong-remote.log" ||
  fail "wrong remote URL refusal was not reported"
grep -Fq 'https://example.invalid/repo/' "$MOCK_REMOTES" ||
  fail "the pre-existing remote was modified"
[[ ! -s "$MOCK_INSTALLED" ]] || fail "wrong remote caused an application install"
pass "a pre-existing remote with a different URL is preserved and rejected"

reset_state fresh-apply
run_flatpak --apply --yes > "$TMP/apply.log"
awk '$1 == "flathub" && $2 == "https://dl.flathub.org/repo/" { found=1 } END { exit !found }' "$MOCK_REMOTES" ||
  fail "the official per-user Flathub remote was not added"
for app in com.heroicgameslauncher.hgl com.ktechpit.whatsie; do
  grep -Fxq "$app" "$MOCK_INSTALLED" || fail "approved application was not installed: $app"
done
grep -Fq -- 'remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo' "$MOCK_CALLS" ||
  fail "remote-add did not use the documented official Flathub descriptor"
grep -Fq -- 'install --user --assumeyes flathub com.heroicgameslauncher.hgl com.ktechpit.whatsie' "$MOCK_CALLS" ||
  fail "applications were not installed in one per-user transaction"
pass "approved fallback apps are installed per-user from the verified Flathub remote"

before_install="$(grep -c '^install ' "$MOCK_CALLS" || true)"
before_remote="$(grep -c '^remote-add ' "$MOCK_CALLS" || true)"
run_flatpak --apply --yes > "$TMP/repeat.log"
after_install="$(grep -c '^install ' "$MOCK_CALLS" || true)"
after_remote="$(grep -c '^remote-add ' "$MOCK_CALLS" || true)"
[[ "$before_install" -eq "$after_install" && "$before_remote" -eq "$after_remote" ]] ||
  fail "repeat apply repeated a remote-add or installation transaction"
grep -Fq 'all approved Flatpak fallback applications are already installed' "$TMP/repeat.log" ||
  fail "repeat apply did not report the installed state"
pass "repeat apply is idempotent and does not reinstall existing apps"

printf '\nFlatpak fallback tests: PASS\n'
flathub\thttps://dl.flathub.org/repo/' "$MOCK_REMOTES" ||
  fail "the official per-user Flathub remote was not added"
for app in com.heroicgameslauncher.hgl com.ktechpit.whatsie; do
  grep -Fxq "$app" "$MOCK_INSTALLED" || fail "approved application was not installed: $app"
done
grep -Fq -- 'remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo' "$MOCK_CALLS" ||
  fail "remote-add did not use the documented official Flathub descriptor"
grep -Fq -- 'install --user --assumeyes flathub com.heroicgameslauncher.hgl com.ktechpit.whatsie' "$MOCK_CALLS" ||
  fail "applications were not installed in one per-user transaction"
pass "approved fallback apps are installed per-user from the verified Flathub remote"

before="$(wc -l < "$MOCK_CALLS")"
run_flatpak --apply --yes > "$TMP/repeat.log"
after="$(wc -l < "$MOCK_CALLS")"
[[ "$before" -eq "$after" ]] || fail "repeat apply repeated remote or installation commands"
grep -Fq 'all approved Flatpak fallback applications are already installed' "$TMP/repeat.log" ||
  fail "repeat apply did not report the installed state"
pass "repeat apply is idempotent and does not reinstall existing apps"

printf '\nFlatpak fallback tests: PASS\n'
