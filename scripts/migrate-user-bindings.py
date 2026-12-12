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

    # DMS ships two independent terminal shortcuts. Older Cronos installs
    # replaced Super+Return but left the stock Super+T path untouched. Add the
    # same isolated normal Kitty launch only when the user has not declared a
    # personal Super+T binding or an explicit unbind in binds-user.lua.
    has_super_t_override = re.search(
        r'hl\.(?:bind|unbind)\s*\(\s*["\']\s*SUPER\s*\+\s*T\s*["\']',
        updated,
        re.IGNORECASE,
    ) is not None
    if is_cronos_fragment and not has_super_t_override:
        updated = updated.rstrip() + (
            '\n\n-- Keep DMS Super+T on the same isolated normal Kitty launch path.\n'
            'hl.unbind("SUPER + T")\n'
            'hl.bind("SUPER + T", hl.dsp.exec_cmd("kitty --single-instance=no --start-as=normal"), {\n'
            '    description = "Open a normal Kitty window",\n'
            '})\n'
        )

    # Keep the named Kitty rule in the DMS user-owned fragment. A single
    # tiled window naturally occupies the whole Dwindle workspace; pseudotile
    # preserves Kitty's requested size while keeping its tree slot, so the
    # first terminal no longer looks fullscreen. Upgrade existing rules or
    # append the managed rule if an older Cronos fragment has none.
    if is_cronos_fragment:
        rule_matches: list[tuple[int, int, str]] = []
        rule_cursor = 0
        while True:
            rule_start = updated.find("hl.window_rule", rule_cursor)
            if rule_start < 0:
                break
            rule_end = call_end(updated, rule_start)
            if rule_end == rule_start:
                rule_cursor = rule_start + len("hl.window_rule")
                continue
            rule_call = updated[rule_start:rule_end]
            if re.search(
                r'\bname\s*=\s*["\']cronos-kitty-window-state-guard["\']',
                rule_call,
            ):
                rule_matches.append((rule_start, rule_end, rule_call))
            rule_cursor = rule_end

        if len(rule_matches) > 1:
            fail("multiple Cronos Kitty window-state rules were found; the user file was not changed.")

        if not rule_matches:
            updated = updated.rstrip() + (
                '\n\n-- Keep Kitty tiled but do not stretch a lone terminal across the workspace.\n'
                'hl.window_rule({\n'
                '    name = "cronos-kitty-window-state-guard",\n'
                '    match = { class = "^(kitty)$" },\n'
                '    fullscreen = false,\n'
                '    fullscreen_state = "0 0",\n'
                '    maximize = false,\n'
                '    tile = true,\n'
                '    pseudo = true,\n'
                '    suppress_event = "fullscreen maximize fullscreenoutput",\n'
                '})\n'
            )
        else:
            rule_start, rule_end, rule_call = rule_matches[0]
            pseudo_lines = list(re.finditer(
                r'(?m)^([ \t]*)pseudo\s*=\s*(true|false)\s*,?[ \t]*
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
,
                rule_call,
            ))
            if len(pseudo_lines) > 1:
                fail("the Cronos Kitty window-state rule contains duplicate pseudo settings.")
            if pseudo_lines:
                pseudo_line = pseudo_lines[0]
                if pseudo_line.group(2) != "true":
                    rule_call = (
                        rule_call[:pseudo_line.start(2)]
                        + "true"
                        + rule_call[pseudo_line.end(2):]
                    )
            else:
                tile_line = re.search(r'(?m)^([ \t]*)tile\s*=\s*true\s*,?[ \t]*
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
, rule_call)
                if tile_line is None:
                    fail("the Cronos Kitty window-state rule has no supported tile setting.")
                line_end = rule_call.find("\n", tile_line.end())
                if line_end < 0:
                    fail("the Cronos Kitty window-state rule is malformed.")
                indentation = tile_line.group(1)
                rule_call = (
                    rule_call[:line_end + 1]
                    + indentation + "pseudo = true,\n"
                    + rule_call[line_end + 1:]
                )
            updated = updated[:rule_start] + rule_call + updated[rule_end:]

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
