#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BINDINGS="$ROOT/config/hypr/dms/binds-user.lua"

fail() { printf 'Media keybinding test: FAIL: %s\\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\\n' "$*"; }

[[ -s "$BINDINGS" ]] || fail "DMS user bindings are missing"

for expected in \
  'hl.bind("XF86AudioPrev", hl.dsp.exec_cmd("playerctl previous")' \
  'hl.bind("XF86AudioPlay", hl.dsp.exec_cmd("playerctl play-pause")' \
  'hl.bind("XF86AudioNext", hl.dsp.exec_cmd("playerctl next")' \
  'hl.bind("XF86AudioMute", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle")' \
  'hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-")' \
  'hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ 5%+")'; do
  grep -Fq "$expected" "$BINDINGS" || fail "missing expected media binding: $expected"
done

for key in XF86AudioPrev XF86AudioPlay XF86AudioNext XF86AudioMute XF86AudioLowerVolume XF86AudioRaiseVolume; do
  count="$(grep -Fc "hl.bind(\"$key\"" "$BINDINGS")"
  [[ "$count" -eq 1 ]] || fail "$key must be declared exactly once (found $count)"
done

if grep -Eiq 'pactl|amixer|pulseaudio' "$BINDINGS"; then
  fail "media shortcuts must use the approved PipeWire/MPRIS stack only"
fi

pass "previous/play/next use MPRIS playerctl controls"
pass "mute and volume use PipeWire wpctl against the default output"
pass "volume increase is clamped to 100%; changes use 5% increments"
pass "each supported media key is bound exactly once"
printf '\\nMedia keybinding tests: PASS\\n'
