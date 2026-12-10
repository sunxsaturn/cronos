#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
MANIFEST_DIR="$ROOT/manifests"
INSTALLER="$ROOT/install.sh"

fail() { printf 'POLICY FAILURE: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

[[ -f "$INSTALLER" ]] || fail "install.sh is missing"
[[ -f "$ROOT/scripts/configure-storage-mounts.py" ]] || fail "dynamic storage configurator is missing"
[[ -f "$ROOT/scripts/install-flatpak-fallbacks.sh" ]] || fail "guarded Flathub fallback installer is missing"
[[ ! -e "$ROOT/config/storage-mounts.local.tsv" ]] || fail "obsolete single-drive storage allowlist must not return"
[[ -f "$MANIFEST_DIR/README.md" ]] || fail "manifest documentation is missing"

for file in base desktop applications audio gaming ocr runtime flatpak; do
  [[ -f "$MANIFEST_DIR/$file.tsv" ]] || fail "missing manifest: $file.tsv"
done

declare -A seen=()
for manifest in "$MANIFEST_DIR"/*.tsv; do
  [[ -f "$manifest" ]] || continue
  line_number=0
  while IFS=$'\t' read -r package repository status purpose || [[ -n "${package:-}" ]]; do
    ((line_number += 1))
    [[ -z "${package:-}" || "$package" == \#* || "$package" == package ]] && continue
    if [[ "$(basename -- "$manifest")" == "flatpak.tsv" ]]; then
      [[ "$package" =~ ^[a-z0-9]+(\.[a-z0-9-]+)+$ ]] ||
        fail "invalid Flatpak application ID at $manifest:$line_number"
      [[ "$repository" == "flathub" ]] ||
        fail "Flatpak fallback must use the Flathub remote at $manifest:$line_number"
      [[ "$status" == "required" ]] ||
        fail "Flatpak fallback applications must be explicitly required at $manifest:$line_number"
    else
      [[ "$package" =~ ^[a-z0-9][a-z0-9@._+-]*$ ]] || fail "invalid package name at $manifest:$line_number"
      case "$repository" in core|extra|multilib) ;; *) fail "non-official or unknown repository at $manifest:$line_number: $repository" ;; esac
      case "$status" in required|optional|candidate|conditional) ;; *) fail "invalid package status at $manifest:$line_number: $status" ;; esac
    fi
    [[ -n "${purpose:-}" ]] || fail "missing package purpose at $manifest:$line_number"
    [[ -z "${seen[$package]+x}" ]] || fail "duplicate package across manifests: $package"
    seen["$package"]="$manifest"
    case "$package" in
      paru|yay|trizen|aurutils|gamemode|lib32-gamemode|mangohud|hypridle|swayidle|waybar|fuzzel|swaync)
        fail "disallowed or duplicate-stack package listed: $package"
        ;;
    esac
  done < "$manifest"
done
pass "manifest structure, source labels, status fields and package uniqueness"

manifest_has() {
  local manifest="$1" package="$2" repository="$3" status="$4"
  awk -F '\t' -v p="$package" -v r="$repository" -v s="$status" \
    '$1 == p && $2 == r && $3 == s { found = 1 } END { exit !found }' \
    "$MANIFEST_DIR/$manifest.tsv"
}
manifest_has runtime python core required || fail "the required official Core Python runtime is missing from runtime.tsv"
manifest_has runtime sudo core required || fail "the required sudo privilege tool is missing from runtime.tsv"
manifest_has runtime flatpak extra required || fail "the official Flatpak runtime is required for approved Flathub fallbacks"
awk -F '\t' '$1 == "com.heroicgameslauncher.hgl" && $2 == "flathub" && $3 == "required" { heroic=1 } $1 == "com.ktechpit.whatsie" && $2 == "flathub" && $3 == "required" { whatsie=1 } END { exit !(heroic && whatsie) }' "$MANIFEST_DIR/flatpak.tsv" ||
  fail "Heroic and Whatsie must remain documented Flathub fallbacks"
manifest_has base shadow core required || fail "the required shadow account-management utilities are missing from base.tsv"
manifest_has desktop qt6-svg extra required || fail "the Qt6 SVG plugin required by the SDDM fallback is missing"
manifest_has desktop qt6-imageformats extra required || fail "the Qt6 WebP image plugin required by the SDDM snapshot workflow is missing"
manifest_has desktop nftables extra required || fail "the official nftables firewall package is missing from desktop.tsv"
pass "required Python, sudo, and Qt6 image plugins are declared in official package manifests"

grep -Fq 'curl -fsSL https://raw.githubusercontent.com/sunxsaturn/cronos/main/install.sh | bash' "$ROOT/README.md" ||
  fail "required installation command changed or is missing"
pass "required installation command preserved"

# Until implementation passes release gates, install.sh must remain a no-op
# other than printing its status. This test intentionally changes when a
# reviewed installer is introduced.
grep -Fq 'cronos is under development.' "$INSTALLER" ||
  fail "guarded installer status message missing"
if grep -Eiq '(^|[[:space:]])(pacman|systemctl|mkfs[^[:space:]]*|wipefs|parted|sgdisk|fdisk|dd)([[:space:]]|$)' "$INSTALLER"; then
  fail "guarded installer must not contain system-changing commands"
fi
set +e
bash "$INSTALLER" >/tmp/cronos-installer.stdout 2>/tmp/cronos-installer.stderr
status=$?
set -e
[[ "$status" -eq 2 ]] || fail "guarded installer should exit with status 2, got $status"
grep -Fq 'No packages, services, filesystems, or user configuration have been changed.' /tmp/cronos-installer.stderr ||
  fail "guarded installer did not clearly state that it made no changes"
for helper in \
  scripts/configure-base-services.sh \
  scripts/configure-firewall.sh \
  scripts/install-sddm-theme.sh \
  scripts/enable-sddm.sh \
  scripts/configure-timeshift.sh \
  scripts/install-packages.sh \
  scripts/configure-login-shell.sh \
  scripts/deploy-user-config.sh \
  scripts/install-flatpak-fallbacks.sh; do
  grep -Fq 'CRONOS_INSTALLER_APPROVED' "$ROOT/$helper" ||
    fail "unattended apply approval guard is missing from $helper"
done
grep -Fq 'CRONOS_INSTALLER_APPROVED' "$ROOT/scripts/configure-storage-mounts.py" ||
  fail "unattended storage apply approval guard is missing"
pass "privileged and unattended apply helpers require installer approval"

pass "installer is fail-closed and makes no system changes"

printf '\nAll cronos policy checks passed.\n'
