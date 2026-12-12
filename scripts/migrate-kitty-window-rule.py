#!/usr/bin/env python3
"""Ensure Cronos-owned Kitty windows use ordinary tiling without pseudotiling or fullscreen."""

from __future__ import annotations

import os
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


def set_boolean(block: str, field: str, value: str) -> str:
    pattern = re.compile(
        r"(?m)^([ \t]*)" + re.escape(field) + r"\s*=\s*(true|false)\s*,?[ \t]*$"
    )
    matches = list(pattern.finditer(block))
    if len(matches) > 1:
        fail(f"the Kitty rule contains duplicate {field} settings.")
    if matches:
        match = matches[0]
        if match.group(2) == value:
            return block
        return block[:match.start(2)] + value + block[match.end(2):]

    # Insert beside the other rule effects, immediately before suppress_event.
    anchor = re.search(r"(?m)^([ \t]*)suppress_event\s*=", block)
    if anchor is None:
        fail(f"the Kitty rule has no insertion point for {field}.")
    return (
        block[:anchor.start()]
        + anchor.group(1) + field + f" = {value},\n"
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

    # This helper is invoked only by the Cronos installer/repair path.
    # Require its explicit approval before adding a Cronos-owned Kitty rule
    # to any DMS user file, including generated files without a project header.
    if os.environ.get("CRONOS_INSTALLER_APPROVED") != "1":
        print(source, end="")
        return

    matches = find_guard(source)
    if len(matches) > 1:
        fail("multiple Cronos Kitty window-state rules were found; the file was preserved.")

    if not matches:
        source = source.rstrip() + (
            "\n\n-- Keep Kitty in ordinary Dwindle tiling, not pseudotiling.\n"
            "hl.window_rule({\n"
            '    name = "cronos-kitty-window-state-guard",\n'
            '    match = { class = "^(kitty)$" },\n'
            "    fullscreen = false,\n"
            '    fullscreen_state = "0 0",\n'
            "    maximize = false,\n"
            "    tile = true,\n"
            "    pseudo = false,\n"
            '    suppress_event = "fullscreen maximize fullscreenoutput",\n'
            "})\n"
        )
    else:
        start, end, block = matches[0]
        block = set_boolean(block, "tile", "true")
        block = set_boolean(block, "pseudo", "false")
        source = source[:start] + block + source[end:]

    final_matches = find_guard(source)
    if len(final_matches) != 1:
        fail("the Kitty window-state rule could not be verified after migration.")
    final_block = final_matches[0][2]
    for field in ("tile", "pseudo", "fullscreen", "maximize"):
        expected = "false" if field in ("fullscreen", "maximize", "pseudo") else "true"
        if re.search(
            r"(?m)^[ \t]*" + re.escape(field) + r"\s*=\s*" + expected + r"\s*,?[ \t]*$",
            final_block,
        ) is None:
            fail(f"the Kitty window-state rule failed verification for {field}.")

    # Remove only the obsolete Cronos-managed Dwindle global pseudotile
    # block added by an earlier repair. Hyprland 0.57 removed that option;
    # Ordinary tiling is enforced by the supported per-window rule.
    marker_begin = "-- CRONOS_DWINDLE_PSEUDOTILE_BEGIN"
    marker_end = "-- CRONOS_DWINDLE_PSEUDOTILE_END"
    begin_count = source.count(marker_begin)
    end_count = source.count(marker_end)
    if begin_count != end_count or begin_count > 1:
        fail("the obsolete managed Dwindle block is malformed or duplicated; the file was preserved.")
    if begin_count == 1:
        begin = source.index(marker_begin)
        end = source.index(marker_end) + len(marker_end)
        if end <= begin:
            fail("the obsolete managed Dwindle block markers are out of order; the file was preserved.")
        line_start = source.rfind("\n", 0, begin) + 1
        line_end = source.find("\n", end)
        if line_end < 0:
            source = source[:line_start].rstrip() + "\n"
        else:
            source = source[:line_start] + source[line_end + 1:]

    print(source, end="")


if __name__ == "__main__":
    main()
