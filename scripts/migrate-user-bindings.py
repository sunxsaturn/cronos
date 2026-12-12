#!/usr/bin/env python3
"""Safely remove obsolete duplicate Cronos/DMS Hyprland bindings.

Reads one user file and writes the migrated content to stdout. The caller owns
backup creation and the atomic replacement.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path


def fail(message: str) -> None:
    raise SystemExit(f"cronos binding migration: ERROR: {message}")


def call_end(source: str, start: int) -> int:
    opening = source.find("(", start)
    if opening < 0:
        return start
    depth = 0
    quote: str | None = None
    escaped = False
    line_comment = False
    index = opening
    while index < len(source):
        char = source[index]
        pair = source[index:index + 2]
        if line_comment:
            if char == "\n":
                line_comment = False
        elif quote is not None:
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == quote:
                quote = None
        elif pair == "--":
            line_comment = True
            index += 1
        elif char in ("'", '"'):
            quote = char
        elif char == "(":
            depth += 1
        elif char == ")":
            depth -= 1
            if depth == 0:
                return index + 1
        index += 1
    return start


def first_argument_end(call: str, opening: int) -> int:
    depth = 0
    quote: str | None = None
    escaped = False
    line_comment = False
    index = opening + 1
    while index < len(call):
        char = call[index]
        pair = call[index:index + 2]
        if line_comment:
            if char == "\n":
                line_comment = False
        elif quote is not None:
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == quote:
                quote = None
        elif pair == "--":
            line_comment = True
            index += 1
        elif char in ("'", '"'):
            quote = char
        elif char == "(":
            depth += 1
        elif char == ")":
            if depth == 0:
                return index
            depth -= 1
        elif char == "," and depth == 0:
            return index
        index += 1
    return len(call)


def main() -> None:
    if len(sys.argv) != 2:
        fail("expected exactly one bindings-file path.")
    path = Path(sys.argv[1])
    try:
        text = path.read_text(encoding="utf-8")
    except OSError as exc:
        fail(f"cannot read user bindings: {exc}")

    if "hl.bind" not in text:
        print(text, end="")
        return
    is_cronos_fragment = "cronos" in text[:2048].lower()

    local_mod_super = bool(
        re.search(r'\blocal\s+mod\s*=\s*["\']SUPER["\']', text, re.IGNORECASE)
    )
    edits: list[tuple[int, int, str, str]] = []
    cursor = 0

    while True:
        start = text.find("hl.bind", cursor)
        if start < 0:
            break
        end = call_end(text, start)
        if end == start:
            cursor = start + len("hl.bind")
            continue

        call = text[start:end]
        opening = call.find("(")
        arg_end = first_argument_end(call, opening)
        key_expr = call[opening + 1:arg_end]
        compact = re.sub(r"\s+", "", key_expr.upper())
        uses_super = "SUPER" in compact or (
            local_mod_super and re.search(r"\bmod\b", key_expr) is not None
        )
        launches_kitty = re.search(
            r"""hl\.dsp\.exec_cmd\s*\(\s*["'](?:/usr/bin/)?kitty(?: --start-as=normal)?["']\s*\)""",
            call,
            re.IGNORECASE,
        ) is not None
        duplicate_terminal = (
            is_cronos_fragment
            and uses_super
            and re.search(r"(?:RETURN|ENTER)", compact) is not None
            and launches_kitty
        )

        normalized_key = compact.replace('"', '').replace("'", "")
        obsolete_close = (
            is_cronos_fragment
            and uses_super
            and normalized_key.endswith("+Q")
            and re.search(
                r"hyprctl\s+dispatch\s+killactive|hl\.dispatch\s*\(\s*killactive\s*\)",
                call,
                re.IGNORECASE,
            ) is not None
        )

        if duplicate_terminal or obsolete_close:
            line_start = text.rfind("\n", 0, start) + 1
            line_end = text.find("\n", end)
            if text[line_start:start].strip() == "" and (
                line_end < 0 or text[end:line_end].strip() == ""
            ):
                start = line_start
                end = len(text) if line_end < 0 else line_end + 1
            if duplicate_terminal:
                replacement = (
                    'hl.unbind("SUPER + Return")\n'
                    'hl.bind("SUPER + Return", hl.dsp.exec_cmd("kitty --single-instance=no --start-as=normal"), {\n'
                    '    description = "Open a normal Kitty window",\n'
                    '})\n'
                )
                reason = "replace legacy Super+Enter terminal binding with an isolated normal Kitty window"
            else:
                replacement = ""
                reason = "obsolete duplicate Super+Q close binding"
            edits.append((start, end, replacement, reason))
        else:
            fixed_key = re.sub(r"\bESC\b", "Escape", key_expr, flags=re.IGNORECASE)
            if fixed_key != key_expr:
                edits.append(
                    (start + opening + 1, start + arg_end, fixed_key, "invalid ESC key name")
                )
        cursor = end

    updated = text
    for start, end, replacement, _reason in sorted(edits, key=lambda item: item[0], reverse=True):
        updated = updated[:start] + replacement + updated[end:]

    # Preserve compatibility with any older Cronos fragment that returned the
    # removed string-based dispatcher rather than a typed dispatcher object.
    if is_cronos_fragment:
        updated = updated.replace(
            "hl.dispatch(killactive)",
            "hl.dispatch(hl.dsp.window.close())",
        )

    # DMS ships two independent terminal shortcuts. Cronos uses Super+Return
    # for a normal Kitty window, while the owner's DMS profile intentionally
    # leaves Super+T unused. Preserve explicit user bindings/unbindings; when
    # an older Cronos fragment has no Super+T override, disable DMS's stock bind.
    has_super_t_override = re.search(
        r'hl\.(?:bind|unbind)\s*\(\s*["\']\s*SUPER\s*\+\s*T\s*["\']',
        updated,
        re.IGNORECASE,
    ) is not None
    if is_cronos_fragment and not has_super_t_override:
        updated = updated.rstrip() + (
            '\n\n-- Keep DMS Super+T unbound, matching the Cronos DMS profile.\n'
            'hl.unbind("SUPER + T")\n'
        )

    # The user explicitly requested these three shortcuts. DMS loads this
    # user fragment after its stock binds.lua, so hl.unbind removes the stock
    # actions before the requested app command is registered.
    shortcut_lines = [
        "-- CRONOS_REQUESTED_SHORTCUTS_BEGIN",
        'hl.unbind("SUPER + D")',
        'hl.bind("SUPER + D", hl.dsp.exec_cmd("dms ipc call launcher toggleWith apps"), { description = "Open the application launcher" })',
        'hl.unbind("SUPER + E")',
        'hl.bind("SUPER + E", hl.dsp.exec_cmd("thunar"), { description = "Open Thunar" })',
        'hl.unbind("SUPER + R")',
        'hl.bind("SUPER + R", hl.dsp.exec_cmd("firefox"), { description = "Open Firefox" })',
        "-- CRONOS_REQUESTED_SHORTCUTS_END",
    ]
    start_marker = shortcut_lines[0]
    end_marker = shortcut_lines[-1]
    start = updated.find(start_marker)
    end = updated.find(end_marker)
    if start != -1 or end != -1:
        if start < 0 or end < start or updated.find(start_marker, start + len(start_marker)) != -1:
            fail("the requested Super+D/E/R shortcut block is malformed; the original file was preserved.")
        end_line = updated.find("\\n", end)
        updated = updated[:start] + (updated[end_line + 1:] if end_line >= 0 else "")

    present_lines = {line.strip() for line in updated.splitlines()}
    if not all(line in present_lines for line in shortcut_lines[1:-1]):
        shortcut_block = "\\n".join(shortcut_lines)
        updated = updated.rstrip() + "\\n\\n" + shortcut_block + "\\n"
        print("Applied requested Super+D (app launcher), Super+E (Thunar) and Super+R (Firefox) shortcuts.", file=sys.stderr)

    # Fail closed if any exact old binding survived transformation.
    if is_cronos_fragment and re.search(
        r'hl\.bind\s*\([^,\n]*(?:SUPER|mod)[^,\n]*(?:RETURN|ENTER)[^,\n]*,'
        r'\s*hl\.dsp\.exec_cmd\s*\(\s*["\'](?:/usr/bin/)?kitty(?! --single-instance=no)',
        updated,
        re.IGNORECASE,
    ):
        fail("a duplicate Super+Enter Kitty binding remains.")
    if is_cronos_fragment and re.search(r'hl\.bind\s*\(\s*["\'][^"\']*\bESC\b', updated, re.IGNORECASE):
        fail("an invalid ESC key name remains.")

    print(updated, end="")
    for _start, _end, _replacement, reason in edits:
        print(f"Applied migration: {reason}", file=sys.stderr)


if __name__ == "__main__":
    main()
