#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BINDINGS="$ROOT/config/hypr/dms/binds-user.lua"

fail() { printf 'Media keybinding test: FAIL: %s\\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\\n' "$*"; }

[[ -s "$BINDINGS" ]] || fail "DMS user bindings are missing"

for expected in \\
  'hl.bind("XF86AudioPrev", hl.dsp.exec_cmd("dms ipc call mpris previous")' \\
  'hl.bind("XF86AudioPlay", hl.dsp.exec_cmd("dms ipc call mpris playPause")' \\
  'hl.bind("XF86AudioNext", hl.dsp.exec_cmd("dms ipc call mpris next")' \\
  'hl.bind("XF86AudioMute", hl.dsp.exec_cmd("dms ipc call audio mute")' \\
  'hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("dms ipc call audio decrement 5")' \\
  'hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("dms ipc call audio increment 5")'; do
  grep -Fq "$expected" "$BINDINGS" || fail "missing expected DMS media binding: $expected"
done

for key in XF86AudioPrev XF86AudioPlay XF86AudioNext XF86AudioMute XF86AudioLowerVolume XF86AudioRaiseVolume; do
  count="$(grep -Fc "hl.bind(\\"$key\\"" "$BINDINGS")"
  [[ "$count" -eq 1 ]] || fail "$key must be declared exactly once (found $count)"
done

if grep -Eiq 'playerctl|wpctl|pactl|amixer|pulseaudio' "$BINDINGS"; then
  fail "media shortcuts must not bypass DMS with a second direct control path"
fi

pass "previous/play/next use DMS 2.1's documented MPRIS IPC"
pass "mute and 5% volume steps use DMS's native PipeWire audio IPC"
pass "media shortcuts use one consistent DMS-owned control path"
pass "each supported media key is bound exactly once"
printf '\\nMedia keybinding tests: PASS\\n'
