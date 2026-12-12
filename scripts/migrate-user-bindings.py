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
            r'hl\.dsp\.exec_cmd\s*\(\s*["\'](?:/usr/bin/)?kitty["\']\s*\)',
            call,
            re.IGNORECASE,
        ) is not None
        duplicate_terminal = (
            is_cronos_fragment
            and uses_super
            and re.search(r"(?:RETURN|ENTER)", compact) is not None
            and launches_kitty
        )

        # An earlier Cronos release explicitly requested normal startup but
        # still allowed Kitty single-instance reuse. Upgrade only this exact
        # Cronos-owned Super+Return invocation; personal shortcuts are retained.
        kitty_normal_launch = (
            is_cronos_fragment
            and uses_super
            and re.search(r"(?:RETURN|ENTER)", compact) is not None
            and re.search(
                r"""hl\.dsp\.exec_cmd\s*\(\s*["'](?:/usr/bin/)?kitty --start-as=normal["']\s*\)""",
                call,
                re.IGNORECASE,
            ) is not None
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


        if kitty_normal_launch:
            command_match = re.search(
                r"""(?P<quote>["'])(?P<command>(?:/usr/bin/)?kitty --start-as=normal)(?P=quote)""",
                call,
                re.IGNORECASE,
            )
            if command_match is None:
                fail("could not locate the exact legacy Kitty command for migration.")
            command = command_match.group("command")
            executable = "/usr/bin/kitty" if command.startswith("/usr/bin/") else "kitty"
            quote = command_match.group("quote")
            new_command = quote + executable + " --single-instance=no --start-as=normal" + quote
            edits.append((
                start + command_match.start(),
                start + command_match.end(),
                new_command,
                "force independent normal Kitty OS windows",
            ))

        if duplicate_terminal or obsolete_close:
            line_start = text.rfind("\n", 0, start) + 1
            line_end = text.find("\n", end)
            if text[line_start:start].strip() == "" and (
                line_end < 0 or text[end:line_end].strip() == ""
            ):
                start = line_start
                end = len(text) if line_end < 0 else line_end + 1
            reason = (
                "duplicate Super+Enter Kitty binding"
                if duplicate_terminal
                else "obsolete duplicate Super+Q close binding"
            )
            edits.append((start, end, "", reason))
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
