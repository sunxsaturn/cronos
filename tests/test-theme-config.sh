#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
fail() { printf 'Theme integration test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

KITTY="$ROOT/config/kitty/kitty.conf"
STARSHIP="$ROOT/config/starship/starship.toml"
ZSH="$ROOT/config/zsh/.zshrc"
FASTFETCH="$ROOT/config/fastfetch/config.jsonc"
ENVIRONMENT="$ROOT/config/environment.d/90-cronos-theme.conf"
GTK="$ROOT/config/gtk-3.0/settings.ini"
LAYOUT="$ROOT/config/hypr/dms/layout.lua"
DISPLAY_SETUP="$ROOT/scripts/configure-display.sh"

for path in "$KITTY" "$STARSHIP" "$ZSH" "$FASTFETCH" "$ENVIRONMENT" "$GTK" "$LAYOUT" "$DISPLAY_SETUP"; do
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

grep -Fq "ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE='fg=8'" "$ZSH" ||
  fail "Zsh autosuggestions must use the terminal's neutral ANSI palette"
for style in "command]='fg=green'" "alias]='fg=cyan'" "function]='fg=blue'" "unknown-token]='fg=red"; do
  grep -Fq "$style" "$ZSH" || fail "Zsh syntax highlighting is missing palette style: $style"
done
pass "Zsh completion, autosuggestions and syntax highlighting follow the terminal ANSI palette"

python3 - "$FASTFETCH" <<'PY'
import json
import sys
from pathlib import Path

config = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
if config.get("display", {}).get("color") != {"keys": "blue", "title": "cyan", "output": "white", "separator": "blue"}:
    raise SystemExit("Fastfetch display colors must use the DMS/Matugen terminal ANSI palette.")
if config.get("logo", {}).get("color") != {"1": "blue", "2": "cyan"}:
    raise SystemExit("Fastfetch Arch logo colors must use the DMS/Matugen terminal ANSI palette.")
modules = [item.get("type") if isinstance(item, dict) else item for item in config.get("modules", [])]
required = {"title", "os", "kernel", "de", "shell", "cpu", "gpu", "memory", "disk", "uptime"}
if not required.issubset(set(modules)):
    raise SystemExit("Fastfetch is missing one or more concise system summary modules.")
if len(modules) > 14:
    raise SystemExit("Fastfetch profile is no longer minimal.")
if any(isinstance(item, dict) and any(str(value).startswith("#") for key, value in item.items() if key in {"keyColor", "outputColor"}) for item in config["modules"]):
    raise SystemExit("Fastfetch module colors must not hard-code RGB values.")
PY
pass "Fastfetch is compact and follows the live DMS/Matugen ANSI palette"

grep -Fxq 'QT_QPA_PLATFORMTHEME=gtk3' "$ENVIRONMENT" ||
  fail "Qt5 GTK platform theme bridge is missing"
grep -Fxq 'QT_QPA_PLATFORMTHEME_QT6=gtk3' "$ENVIRONMENT" ||
  fail "Qt6 GTK platform theme bridge is missing"
grep -Fxq 'QS_ICON_THEME=Cronos-Papirus-Dark' "$ENVIRONMENT" ||
  fail "DMS icon theme override is missing"
pass "DMS selects the generated Cronos Papirus overlay through its native icon theme override"
grep -Fxq 'HYPRCURSOR_THEME=Cronos-Dynamic-Cursor' "$ENVIRONMENT" ||
  fail "the Matugen Hyprcursor theme must be selected"
grep -Fxq 'HYPRCURSOR_SIZE=24' "$ENVIRONMENT" ||
  fail "the Hyprcursor size must be consistent"
grep -Fxq 'XCURSOR_THEME=Cronos-Dynamic-Cursor' "$ENVIRONMENT" ||
  fail "the Matugen XCursor fallback must be selected"
grep -Fxq 'XCURSOR_PATH=${HOME}/.local/share/icons:/usr/share/icons' "$ENVIRONMENT" ||
  fail "the local cursor theme search path is missing"
grep -Fxq 'XCURSOR_SIZE=24' "$ENVIRONMENT" ||
  fail "the XCursor size must be consistent across toolkits"
grep -Fxq 'gtk-cursor-theme-name=Cronos-Dynamic-Cursor' "$GTK" ||
  fail "GTK must use the Matugen XCursor theme"
grep -Fxq 'gtk-cursor-theme-size=24' "$GTK" ||
  fail "GTK must use the shared 24 px cursor size"
grep -Fq 'gtk-icon-theme-name=Cronos-Papirus-Dark' "$GTK" ||
  fail "GTK must select the generated Cronos Papirus overlay"
grep -Fxq 'gtk-cursor-theme-name=Cronos-Dynamic-Cursor' "$GTK" ||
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

grep -Fq 'max(candidates)' "$DISPLAY_SETUP" ||
  fail "the one-time display helper does not choose the highest-resolution/highest-refresh mode"
grep -Fq 'scale = 1.25' "$DISPLAY_SETUP" ||
  fail "the one-time display helper does not apply the approved 1.25 monitor scale"
! grep -Fq 'hl.monitor(' "$LAYOUT" ||
  fail "the recurring DMS layout would override later graphical display choices"
pass "the one-time display helper selects the best supported mode at 1.25 scale and preserves later DMS GUI choices"

printf '\nTheme integration tests passed.\n'

grep -Fq 'follow_mouse = 1' "$ROOT/config/hypr/dms/input.lua" ||
  fail "the DMS input template does not enable focus-follows-mouse"
pass "DMS input defaults to focus follows mouse"
