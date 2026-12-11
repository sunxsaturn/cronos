#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "$BASH_SOURCE")/.." && pwd)"
BINDINGS="$ROOT/config/hypr/dms/binds-user.lua"
RUNTIME_MANIFEST="$ROOT/manifests/runtime.tsv"
fail() { printf 'Media keybinding test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }
[[ -s "$BINDINGS" ]] || fail "DMS user bindings are missing"
while IFS= read -r entry; do
  [[ -n "$entry" ]] || continue
  grep -Fq "$entry" "$BINDINGS" || fail "missing expected DMS media binding: $entry"
done <<'EXPECTED'
hl.unbind("XF86AudioPrev")
hl.unbind("XF86AudioPlay")
hl.unbind("XF86AudioNext")
hl.unbind("XF86AudioMute")
hl.unbind("XF86AudioLowerVolume")
hl.unbind("XF86AudioRaiseVolume")
hl.bind("XF86AudioPrev", hl.dsp.exec_cmd("dms ipc call mpris previous")
hl.bind("XF86AudioPlay", hl.dsp.exec_cmd("dms ipc call mpris playPause")
hl.bind("XF86AudioNext", hl.dsp.exec_cmd("dms ipc call mpris next")
hl.bind("XF86AudioMute", hl.dsp.exec_cmd("dms ipc call audio mute")
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("dms ipc call audio decrement 5")
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("dms ipc call audio increment 5")
EXPECTED
for key in XF86AudioPrev XF86AudioPlay XF86AudioNext XF86AudioMute XF86AudioLowerVolume XF86AudioRaiseVolume; do
  unbind_count="$(grep -Fc "hl.unbind(\"$key\")" "$BINDINGS")"
  bind_count="$(grep -Fc "hl.bind(\"$key\"" "$BINDINGS")"
  [[ "$unbind_count" -eq 1 && "$bind_count" -eq 1 ]] ||
    fail "$key must remove DMS's default handler and install one Cronos handler"
done
if grep -Eiq 'playerctl|wpctl|pactl|amixer|pulseaudio' "$BINDINGS"; then
  fail "media shortcuts must not bypass DMS with a second direct control path"
fi
if awk -F '\t' '$1 == "playerctl" { found = 1 } END { exit !found }' "$RUNTIME_MANIFEST"; then
  fail "playerctl is redundant: DMS already provides native MPRIS IPC"
fi
pass "DMS media defaults are replaced exactly once with Cronos MPRIS/audio IPC"
pass "mute and 5% volume steps remain inside DMS's native PipeWire integration"
pass "no separate playerctl control path is installed"
printf '\nMedia keybinding tests: PASS\n'
