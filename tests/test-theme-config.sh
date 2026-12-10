#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
fail() { printf 'Theme integration test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

KITTY="$ROOT/config/kitty/kitty.conf"
STARSHIP="$ROOT/config/starship/starship.toml"
ENVIRONMENT="$ROOT/config/environment.d/90-cronos-theme.conf"
GTK="$ROOT/config/gtk-3.0/settings.ini"

for path in "$KITTY" "$STARSHIP" "$ENVIRONMENT" "$GTK"; do
  [[ -f "$path" ]] || fail "missing theme integration file: $path"
done

grep -Fxq 'dynamic_background_opacity yes' "$KITTY" ||
  fail "Kitty must reload DMS-managed opacity dynamically"
grep -Fxq 'include dank-tabs.conf' "$KITTY" ||
  fail "Kitty must include DMS-generated tab colors"
grep -Fxq 'include dank-theme.conf' "$KITTY" ||
  fail "Kitty must include the DMS-generated Matugen theme"
grep -Fxq 'include cronos-matugen.conf' "$KITTY" ||
  fail "Kitty must retain the readable first-boot fallback palette"
pass "Kitty uses DMS-generated Matugen colors with a first-boot fallback"

if grep -Eq '#[[:xdigit:]]{6}' "$STARSHIP"; then
  fail "Starship must use ANSI palette names rather than fixed RGB colors"
fi
grep -Eq 'style = ".*(blue|cyan|purple|red|white)' "$STARSHIP" ||
  fail "Starship must use the terminal's dynamic ANSI palette"
pass "Starship prompt colors follow the terminal's live ANSI palette"

grep -Fxq 'QT_QPA_PLATFORMTHEME=gtk3' "$ENVIRONMENT" ||
  fail "Qt5 GTK platform theme bridge is missing"
grep -Fxq 'QT_QPA_PLATFORMTHEME_QT6=gtk3' "$ENVIRONMENT" ||
  fail "Qt6 GTK platform theme bridge is missing"
grep -Fxq 'QS_ICON_THEME=Cronos-Papirus-Dark' "$ENVIRONMENT" ||
  fail "DMS icon theme override is missing"
pass "DMS selects the generated Cronos Papirus overlay through its native icon theme override"
grep -Fxq 'XCURSOR_THEME=Vimix-cursors' "$ENVIRONMENT" ||
  fail "the approved Vimix XCursor theme must be selected"
grep -Fxq 'XCURSOR_SIZE=24' "$ENVIRONMENT" ||
  fail "the XCursor size must be consistent across toolkits"
grep -Fxq 'gtk-cursor-theme-name=Vimix-cursors' "$GTK" ||
  fail "GTK must use the official Vimix XCursor theme"
grep -Fxq 'gtk-cursor-theme-size=24' "$GTK" ||
  fail "GTK must use the shared 24 px cursor size"
if grep -Eq '^HYPRCURSOR_THEME=' "$ENVIRONMENT"; then
  fail "an unverified Hyprcursor theme must not override the available Vimix XCursor fallback"
fi

grep -Fq 'gtk-icon-theme-name=Cronos-Papirus-Dark' "$GTK" ||
  fail "GTK must select the generated Cronos Papirus overlay"
grep -Fxq 'gtk-cursor-theme-name=Vimix-cursors' "$GTK" ||
  fail "GTK must use the same Vimix cursor identity"
grep -Fxq 'gtk-cursor-theme-size=24' "$GTK" ||
  fail "GTK cursor size must match the compositor environment"
TEMPLATE="$ROOT/config/matugen/templates/cronos-icon-palette.json"
[[ -f "$TEMPLATE" ]] || fail "Matugen icon palette template is missing"
grep -Fq '{{ colors.primary.default.hex }}' "$TEMPLATE" ||
  fail "Matugen icon template does not use its live primary palette"


grep -Fxq 'gtk-theme-name=adw-gtk3-dark' "$GTK" ||
  fail "GTK dark theme default is missing"
grep -Fxq 'gtk-icon-theme-name=Cronos-Papirus-Dark' "$GTK" ||
  fail "GTK Papirus icon theme default is missing"
grep -Fxq 'gtk-application-prefer-dark-theme=1' "$GTK" ||
  fail "GTK dark preference is missing"
pass "GTK uses the dark Adw theme and Papirus-Dark icons"

printf '\nTheme integration tests passed.\n'
