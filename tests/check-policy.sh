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
[[ -f "$ROOT/scripts/accept-cronos.sh" ]] || fail "automatic acceptance helper is missing"
[[ -x "$ROOT/scripts/create-install-snapshot.sh" ]] || fail "the pre-desktop snapshot helper must remain executable"
grep -Fq "unset CRONOS_INSTALLER_APPROVED" "$ROOT/scripts/accept-cronos.sh" || fail "automated regression tests must not inherit the installer approval capability"
grep -Fq "unset CRONOS_SOURCE_REVISION" "$ROOT/scripts/accept-cronos.sh" || fail "automated regression tests must not inherit the pinned production source revision"
for obsolete_runner in setup-self-hosted-runner.sh setup-self-hosted-runner-v2.sh setup-self-hosted-runner-v3.sh setup-self-hosted-runner-v4.sh setup-self-hosted-runner-v5.sh setup-self-hosted-runner-v6.sh; do
  [[ ! -e "$ROOT/scripts/$obsolete_runner" ]] ||
    fail "superseded runner installer must not be shipped: $obsolete_runner"
done
[[ -f "$ROOT/scripts/setup-self-hosted-runner-v7.sh" ]] ||
  fail "the single supported user-level runner installer is missing"
[[ -f "$ROOT/.github/workflows/ci.yml" ]] || fail "the owner-machine CI workflow is missing"
WORKFLOW="$ROOT/.github/workflows/ci.yml"
grep -Fq 'runs-on: [self-hosted, linux, x64, cronos-arch]' "$WORKFLOW" ||
  fail "every CI job must require the owner's registered cronos-arch runner"
! grep -Eq 'runs-on:.*(ubuntu-latest|windows-latest|macos-latest)' "$WORKFLOW" ||
  fail "GitHub-hosted runners are forbidden for Cronos CI"
grep -Fq -- '--replace' "$ROOT/scripts/setup-self-hosted-runner-v7.sh" ||
  fail "runner recovery must replace the stale registration left by the wiped OS"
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
manifest_has base curl core required || fail "the official curl bootstrap/runtime dependency is missing"
manifest_has runtime tar core required || fail "the archive extraction dependency is missing"
[[ -f "$ROOT/scripts/normalize-pacman-conf.sh" ]] || fail "the automatic Pacman repository normalizer is missing"
[[ -f "$ROOT/tests/test-normalize-pacman-conf.sh" ]] || fail "the Pacman normalizer regression test is missing"
awk -F '\t' '$1 == "com.heroicgameslauncher.hgl" && $2 == "flathub" && $3 == "required" { heroic=1 } $1 == "com.ktechpit.whatsie" && $2 == "flathub" && $3 == "required" { whatsie=1 } END { exit !(heroic && whatsie) }' "$MANIFEST_DIR/flatpak.tsv" ||
  fail "Heroic and Whatsie must remain documented Flathub fallbacks"
manifest_has base shadow core required || fail "the required shadow account-management utilities are missing from base.tsv"
manifest_has desktop qt6-svg extra required || fail "the Qt6 SVG plugin required by the SDDM fallback is missing"
manifest_has desktop qt6-imageformats extra required || fail "the Qt6 WebP image plugin required by the SDDM snapshot workflow is missing"
manifest_has desktop nftables extra required || fail "the official nftables firewall package is missing from desktop.tsv"
manifest_has desktop hyprcursor extra required || fail "the official Hyprcursor runtime/compiler package is missing from desktop.tsv"
manifest_has desktop librsvg extra required || fail "the SVG-to-PNG cursor renderer package is missing from desktop.tsv"
manifest_has desktop xorg-xcursorgen extra required || fail "the XCursor compiler package is missing from desktop.tsv"
manifest_has desktop vimix-cursors extra required || fail "the approved fallback cursor theme is missing from desktop.tsv"
[[ -f "$ROOT/scripts/generate-cronos-cursor.sh" && -f "$ROOT/tests/test-generate-cronos-cursor.sh" ]] || fail "dynamic cursor generator or regression test is missing"
grep -Fq 'HYPRCURSOR_THEME=Cronos-Dynamic-Cursor' "$ROOT/config/environment.d/90-cronos-theme.conf" || fail "Hyprcursor is not assigned the wallpaper-derived cursor theme"
grep -Fq 'XCURSOR_THEME=Cronos-Dynamic-Cursor' "$ROOT/config/environment.d/90-cronos-theme.conf" || fail "XCursor fallback is not assigned the wallpaper-derived cursor theme"
grep -Fq 'file:///var/tmp/cronos-sddm-palette.json' "$ROOT/config/sddm/cronos/Main.qml" || fail "SDDM is not wired to the persistent Matugen palette snapshot"
grep -Fqx 'QtVersion=6' "$ROOT/config/sddm/cronos/metadata.desktop" || fail "SDDM theme does not explicitly select the Qt 6 greeter"
[[ -f "$ROOT/scripts/repair-graphical-boot.sh" && -f "$ROOT/tests/test-repair-graphical-boot.sh" ]] || fail "guarded graphical boot repair or its regression test is missing"
[[ -f "$ROOT/scripts/repair-sddm-access.sh" && -f "$ROOT/tests/test-repair-sddm-access.sh" ]] || fail "guarded SDDM path-access repair or its regression test is missing"
[[ -f "$ROOT/scripts/repair-user-session.sh" && -f "$ROOT/scripts/migrate-user-bindings.py" && -f "$ROOT/tests/test-repair-user-session.sh" ]] || fail "backup-first DMS user-session migration or its regression test is missing"
[[ -f "$ROOT/scripts/configure-display.sh" && -f "$ROOT/config/systemd/user/cronos-display-setup.service" && -f "$ROOT/tests/test-configure-display.sh" ]] || fail "first-login display profile or its regression test is missing"
[[ -f "$ROOT/scripts/migrate-focus-follows-mouse.py" ]] || fail "the backup-first DMS focus-follows-mouse migration is missing"
[[ -f "$ROOT/scripts/migrate-legacy-runtime-marker.sh" && -f "$ROOT/tests/test-migrate-legacy-runtime-marker.sh" ]] || fail "the guarded interrupted-install marker recovery or its regression test is missing"
grep -Fq 'migrate-legacy-runtime-marker.sh' "$ROOT/.github/workflows/ci.yml" || fail "owner-machine CI does not perform the scoped legacy marker recovery"
# The persistent public-repository runner is main-only and never executes PR code.
grep -Fq "if: github.ref == 'refs/heads/main'" "$WORKFLOW" ||
  fail "the persistent owner-machine runner must execute main-branch code only"
! grep -Eq '^  pull_request(_target)?:' "$WORKFLOW" ||
  fail "pull-request workflows are forbidden on the persistent owner-machine runner"
grep -Fq 'bash scripts/accept-cronos.sh --automated' "$WORKFLOW" ||
  fail "CI must run the complete repository acceptance suite, not a hand-picked subset"
grep -Fq 'repair_live_desktop' "$WORKFLOW" ||
  fail "live desktop maintenance must require an explicit workflow-dispatch input"
grep -Fq 'type: boolean' "$WORKFLOW" ||
  fail "the live desktop maintenance input must be a boolean"
grep -Fq 'default: false' "$WORKFLOW" ||
  fail "live desktop maintenance must be disabled by default"
grep -Fq "github.event_name == 'workflow_dispatch' && inputs.repair_live_desktop == true" "$WORKFLOW" ||
  fail "live desktop maintenance must retain the explicit workflow-dispatch approval path"
grep -Fq "github.event_name == 'push' && contains(github.event.head_commit.message, '[cronos-deploy]')" "$WORKFLOW" ||
  fail "live desktop maintenance must require the explicit trusted-push deployment marker"
grep -Fq "github.ref == 'refs/heads/main'" "$WORKFLOW" ||
  fail "live desktop maintenance must remain restricted to the trusted main branch"
grep -Fq 'follow_mouse = 1' "$ROOT/config/hypr/dms/input.lua" || fail "the fresh DMS input profile must enable focus-follows-mouse"
grep -Fq 'focus-follows-mouse-default.done' "$ROOT/scripts/repair-user-session.sh" || fail "the first-run focus default must preserve later DMS GUI choices"
grep -Fq 'repair-sddm-access.sh' "$ROOT/scripts/install-cronos.sh" || fail "the installer does not repair restrictive Cronos-created SDDM directories"
grep -Fq 'repair-graphical-boot.sh' "$ROOT/scripts/install-cronos.sh" || fail "the installer does not apply the graphical boot repair"
grep -Fq 'repair-user-session.sh' "$ROOT/scripts/install-cronos.sh" || fail "the completed installer does not migrate stale DMS shortcuts and Thunar helpers"
grep -Fq 'complete.done' "$INSTALLER" || fail "public installer migration must preserve completed install state"
pass "required Python, sudo, curl, tar, Qt6 and dynamic cursor toolchain packages are declared in official manifests"

grep -Fq 'curl -fsSL https://raw.githubusercontent.com/sunxsaturn/cronos/main/install.sh | bash' "$ROOT/README.md" ||
  fail "required installation command changed or is missing"
pass "required installation command preserved"

grep -Fq 'https://api.github.com/repos/sunxsaturn/cronos/commits/main' "$INSTALLER" ||
  fail "public entry point must resolve the canonical main-branch commit"
grep -Fq 'https://codeload.github.com/sunxsaturn/cronos/tar.gz/$SOURCE_REVISION' "$INSTALLER" ||
  fail "public entry point must download an immutable commit-pinned source archive"
grep -Fq 'actions/runs?head_sha=$SOURCE_REVISION' "$INSTALLER" ||
  fail "public entry point must require successful CI for the exact source revision"
grep -Fq 'CRONOS_SOURCE_REVISION="$SOURCE_REVISION"' "$INSTALLER" ||
  fail "public entry point must pass the pinned revision to the staged installer"
grep -Fq 'scripts/install-cronos.sh' "$INSTALLER" ||
  fail "public entry point must invoke the staged installer"
grep -Fq 'scripts/accept-cronos.sh' "$ROOT/scripts/install-cronos.sh" ||
  fail "the staged installer must run automatic acceptance"
grep -Fq -- '--session' "$ROOT/config/systemd/user/cronos-acceptance-session.service" ||
  fail "first-login acceptance must run as a Hyprland session service"
grep -Fq -- '--apply --yes </dev/tty' "$INSTALLER" ||
  fail "public entry point must invoke the staged installer in automatic-confirmation mode"
grep -Fq 'CRONOS_INSTALLER_APPROVED=1' "$INSTALLER" ||
  fail "public entry point must mark its automatic-confirmation transaction as trusted"
grep -Fq 'pre-release' "$INSTALLER" ||
  fail "public entry point must disclose its pre-release status"
grep -Fq 'sudo pacman --config "$BOOTSTRAP_CONF" --sync --refresh --sysupgrade --needed --noconfirm tar python' "$INSTALLER" ||
  fail "the public bootstrap must automatically confirm the official tar/Python prerequisite transaction"
! grep -Fq 'documented Pacman wrapper' "$INSTALLER" ||
  fail "the public installer must not direct users to an alternate bootstrap command"
grep -Fq 'curl must already be available' "$ROOT/README.md" ||
  fail "README must disclose curl as a prerequisite to the one-line installer"

grep -Fq 'Include = /etc/pacman.d/mirrorlist' "$INSTALLER" ||
  fail "the public prerequisite bootstrap must use official Arch mirrorlist sources"
! grep -Eq 'pacman[^[:cntrl:]]*--remove' "$INSTALLER" ||
  fail "the public prerequisite bootstrap must not remove packages"
grep -Fq -- '--noconfirm' "$INSTALLER" ||
  fail "the public prerequisite bootstrap must automatically confirm its fixed package transaction"
for install_doc in "$ROOT/README.md" "$ROOT/docs/INSTALLATION.md" "$ROOT/docs/PROJECT_SPEC.md"; do
  grep -Fq 'curl -fsSL https://raw.githubusercontent.com/sunxsaturn/cronos/main/install.sh | bash' "$install_doc" ||
    fail "the canonical one-line install command is missing from $install_doc"
done
! grep -Fq 'bootstrap_conf' "$ROOT/README.md" ||
  fail "README must not document an alternative bootstrap wrapper"
! grep -Fq 'bootstrap_conf' "$ROOT/docs/INSTALLATION.md" ||
  fail "installation guide must not document an alternative bootstrap wrapper"
grep -Fq 'curl must already be installed' "$ROOT/README.md" ||
  fail "README must state curl is required to retrieve the one-line installer"
for helper in \
  scripts/configure-base-services.sh \
  scripts/configure-firewall.sh \
  scripts/install-sddm-theme.sh \
  scripts/enable-sddm.sh \
  scripts/configure-timeshift.sh \
  scripts/create-install-snapshot.sh \
  scripts/install-packages.sh \
  scripts/normalize-pacman-conf.sh \
  scripts/configure-login-shell.sh \
  scripts/deploy-user-config.sh \
  scripts/install-flatpak-fallbacks.sh \
  scripts/repair-user-session.sh; do
  grep -Fq 'CRONOS_INSTALLER_APPROVED' "$ROOT/$helper" ||
    fail "unattended apply approval guard is missing from $helper"
done
grep -Fq 'CRONOS_INSTALLER_APPROVED' "$ROOT/scripts/configure-storage-mounts.py" ||
  fail "unattended storage apply approval guard is missing"
pass "privileged and unattended apply helpers require installer approval"

pass "public installer automatically confirms its fixed pre-release install plan while retaining all safety checks"

printf '\nAll cronos policy checks passed.\n'
