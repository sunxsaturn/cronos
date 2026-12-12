#!/usr/bin/env python3
"""Ensure Cronos-owned Kitty windows use tiled pseudotiling without fullscreen."""

from __future__ import annotations

import re
import sys
from pathlib import Path


RULE_NAME = "cronos-kitty-window-state-guard"


def fail(message: str) -> None:
    raise SystemExit(f"cronos Kitty window-rule migration: ERROR: {message}")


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


def find_guard(source: str) -> list[tuple[int, int, str]]:
    found: list[tuple[int, int, str]] = []
    cursor = 0
    while True:
        start = source.find("hl.window_rule", cursor)
        if start < 0:
            return found
        end = call_end(source, start)
        if end == start:
            cursor = start + len("hl.window_rule")
            continue
        block = source[start:end]
        if re.search(
            r'\bname\s*=\s*["\']' + re.escape(RULE_NAME) + r'["\']',
            block,
        ):
            found.append((start, end, block))
        cursor = end


def set_true(block: str, field: str) -> str:
    pattern = re.compile(
        r"(?m)^([ \t]*)" + re.escape(field) + r"\s*=\s*(true|false)\s*,?[ \t]*$"
    )
    matches = list(pattern.finditer(block))
    if len(matches) > 1:
        fail(f"the Kitty rule contains duplicate {field} settings.")
    if matches:
        match = matches[0]
        if match.group(2) == "true":
            return block
        return block[:match.start(2)] + "true" + block[match.end(2):]

    # Insert beside the other rule effects, immediately before suppress_event.
    anchor = re.search(r"(?m)^([ \t]*)suppress_event\s*=", block)
    if anchor is None:
        fail(f"the Kitty rule has no insertion point for {field}.")
    return (
        block[:anchor.start()]
        + anchor.group(1) + field + " = true,\n"
        + block[anchor.start():]
    )


def main() -> None:
    if len(sys.argv) != 2:
        fail("expected exactly one DMS user-bindings path.")
    path = Path(sys.argv[1])
    try:
        source = path.read_text(encoding="utf-8")
    except OSError as exc:
        fail(f"cannot read DMS user bindings: {exc}")

    # Never change a generic DMS-generated file or a personal bindings file.
    if "cronos" not in source[:2048].lower():
        print(source, end="")
        return

    matches = find_guard(source)
    if len(matches) > 1:
        fail("multiple Cronos Kitty window-state rules were found; the file was preserved.")

    if not matches:
        source = source.rstrip() + (
            "\n\n-- Keep a lone Kitty terminal at its requested size in the Dwindle tile tree.\n"
            "hl.window_rule({\n"
            '    name = "cronos-kitty-window-state-guard",\n'
            '    match = { class = "^(kitty)$" },\n'
            "    fullscreen = false,\n"
            '    fullscreen_state = "0 0",\n'
            "    maximize = false,\n"
            "    tile = true,\n"
            "    pseudo = true,\n"
            '    suppress_event = "fullscreen maximize fullscreenoutput",\n'
            "})\n"
        )
    else:
        start, end, block = matches[0]
        block = set_true(block, "tile")
        block = set_true(block, "pseudo")
        source = source[:start] + block + source[end:]

    final_matches = find_guard(source)
    if len(final_matches) != 1:
        fail("the Kitty window-state rule could not be verified after migration.")
    final_block = final_matches[0][2]
    for field in ("tile", "pseudo", "fullscreen", "maximize"):
        expected = "false" if field in ("fullscreen", "maximize") else "true"
        if re.search(
            r"(?m)^[ \t]*" + re.escape(field) + r"\s*=\s*" + expected + r"\s*,?[ \t]*$",
            final_block,
        ) is None:
            fail(f"the Kitty window-state rule failed verification for {field}.")

    # binds-user.lua loads after DMS's generated layout.lua. Keep the global
    # Dwindle pseudotile capability in this Cronos-owned module so DMS may
    # regenerate its own layout file without disabling the Kitty behavior.
    marker_begin = "-- CRONOS_DWINDLE_PSEUDOTILE_BEGIN"
    marker_end = "-- CRONOS_DWINDLE_PSEUDOTILE_END"
    managed_block = """-- CRONOS_DWINDLE_PSEUDOTILE_BEGIN
-- DMS loads binds-user.lua after dms.layout.lua; keep pseudotiling enabled here.
hl.config({
    dwindle = {
        pseudotile = true,
    },
})
-- CRONOS_DWINDLE_PSEUDOTILE_END"""
    begin_count = source.count(marker_begin)
    end_count = source.count(marker_end)
    if begin_count != end_count or begin_count > 1:
        fail("the managed Dwindle pseudotile block is malformed or duplicated; the file was preserved.")
    if begin_count == 1:
        begin = source.index(marker_begin)
        end = source.index(marker_end) + len(marker_end)
        if end <= begin:
            fail("the managed Dwindle pseudotile block is out of order; the file was preserved.")
        source = source[:begin] + managed_block + source[end:]
    else:
        source = source.rstrip() + "\n\n" + managed_block + "\n"

    print(source, end="")


if __name__ == "__main__":
    main()
