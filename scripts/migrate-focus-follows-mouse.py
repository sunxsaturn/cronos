#!/usr/bin/env python3
"""Enable Hyprland focus-follows-mouse in DMS input Lua without losing other settings.

The caller performs backup creation and atomic replacement. Only direct
input.follow_mouse properties inside hl.config tables are changed.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

Token = tuple[str, str, int, int]


def fail(message: str) -> None:
    raise SystemExit(f"cronos focus migration: ERROR: {message}")


def long_bracket(source: str, start: int) -> tuple[int, str] | None:
    match = re.match(r"\[(=*)\[", source[start:])
    if not match:
        return None
    equals = match.group(1)
    closing = "]" + equals + "]"
    end = source.find(closing, start + match.end())
    if end < 0:
        fail("unterminated Lua long-bracket string or comment.")
    return end + len(closing), source[start:end + len(closing)]


def tokenize(source: str) -> list[Token]:
    tokens: list[Token] = []
    i = 0
    while i < len(source):
        char = source[i]
        if char.isspace():
            i += 1
            continue
        if source.startswith("--", i):
            block = long_bracket(source, i + 2)
            if block:
                i = block[0]
            else:
                newline = source.find("\n", i + 2)
                i = len(source) if newline < 0 else newline + 1
            continue
        if char in ("'", '"'):
            quote = char
            start = i
            i += 1
            escaped = False
            while i < len(source):
                current = source[i]
                if escaped:
                    escaped = False
                elif current == "\\\\":
                    escaped = True
                elif current == quote:
                    i += 1
                    break
                i += 1
            else:
                fail("unterminated quoted Lua string.")
            tokens.append(("string", source[start:i], start, i))
            continue
        if char == "[":
            block = long_bracket(source, i)
            if block:
                end, value = block
                tokens.append(("string", value, i, end))
                i = end
                continue
        if char.isalpha() or char == "_":
            start = i
            i += 1
            while i < len(source) and (source[i].isalnum() or source[i] == "_"):
                i += 1
            tokens.append(("identifier", source[start:i], start, i))
            continue
        if char.isdigit():
            start = i
            i += 1
            while i < len(source) and (source[i].isdigit() or source[i] == "."):
                i += 1
            tokens.append(("number", source[start:i], start, i))
            continue
        tokens.append(("symbol", char, i, i + 1))
        i += 1
    return tokens


def matching_brace(tokens: list[Token], opening: int) -> int:
    if tokens[opening][1] != "{":
        fail("internal Lua table parser error.")
    depth = 0
    for i in range(opening, len(tokens)):
        value = tokens[i][1]
        if value == "{":
            depth += 1
        elif value == "}":
            depth -= 1
            if depth == 0:
                return i
    fail("an input Lua table is not closed.")


def direct_fields(tokens: list[Token], opening: int, closing: int) -> list[int]:
    fields: list[int] = []
    braces = parentheses = brackets = 0
    for i in range(opening + 1, closing):
        value = tokens[i][1]
        if braces == 0 and parentheses == 0 and brackets == 0:
            if (tokens[i][0] == "identifier" and i + 1 < closing
                    and tokens[i + 1][1] == "="):
                fields.append(i)
        if value == "{":
            braces += 1
        elif value == "}":
            braces -= 1
        elif value == "(":
            parentheses += 1
        elif value == ")":
            parentheses -= 1
        elif value == "[":
            brackets += 1
        elif value == "]":
            brackets -= 1
    return fields


def input_tables(tokens: list[Token]) -> list[tuple[int, int, int]]:
    found: list[tuple[int, int, int]] = []
    i = 0
    while i + 4 < len(tokens):
        if ([tokens[i][1], tokens[i + 1][1], tokens[i + 2][1], tokens[i + 3][1]]
                == ["hl", ".", "config", "("] and tokens[i + 4][1] == "{"):
            root_open = i + 4
            root_close = matching_brace(tokens, root_open)
            for field in direct_fields(tokens, root_open, root_close):
                if tokens[field][1] == "input" and field + 2 < root_close:
                    if tokens[field + 1][1] == "=" and tokens[field + 2][1] == "{":
                        inner_open = field + 2
                        found.append((field, inner_open, matching_brace(tokens, inner_open)))
            i = root_close + 1
        else:
            i += 1
    return found


def indentation(source: str, position: int) -> tuple[int, str]:
    line_start = source.rfind("\n", 0, position) + 1
    prefix = source[line_start:position]
    return line_start, prefix


def migrate(source: str) -> tuple[str, bool]:
    tokens = tokenize(source)
    tables = input_tables(tokens)
    if not tables:
        fail("no direct input table inside hl.config() was found; the file was preserved.")

    edits: list[tuple[int, int, str]] = []
    changed = False
    for input_field, opening, closing in tables:
        fields = direct_fields(tokens, opening, closing)
        focus_fields = [field for field in fields if tokens[field][1] == "follow_mouse"]
        if len(focus_fields) > 1:
            fail("an input table contains multiple follow_mouse properties; the file was preserved.")
        if focus_fields:
            field = focus_fields[0]
            if field + 2 >= closing:
                fail("follow_mouse has no value; the file was preserved.")
            value = tokens[field + 2]
            if value[0] != "number" or value[1] not in {"0", "1", "2", "3"}:
                fail("follow_mouse is not a supported integer value; the file was preserved.")
            if value[1] != "1":
                edits.append((value[2], value[3], "1"))
                changed = True
            continue

        if fields:
            line_start, child_indent = indentation(source, tokens[fields[0]][2])
            if child_indent.strip():
                child_indent = "        "
                line_start = tokens[opening][3]
                insertion = "\\n" + child_indent + "follow_mouse = 1,"
            else:
                insertion = child_indent + "follow_mouse = 1,\\n"
            edits.append((line_start, line_start, insertion))
        else:
            _line_start, parent_indent = indentation(source, tokens[input_field][2])
            child_indent = parent_indent + "    " if not parent_indent.strip() else "        "
            insertion = "\\n" + child_indent + "follow_mouse = 1,"
            edits.append((tokens[opening][3], tokens[opening][3], insertion))
        changed = True

    updated = source
    for start, end, replacement in sorted(edits, key=lambda item: item[0], reverse=True):
        updated = updated[:start] + replacement + updated[end:]

    # Verify the resulting syntax structure contains exactly one enabled value
    # in every DMS input table. This also rejects ambiguous transformations.
    verified_tokens = tokenize(updated)
    verified_tables = input_tables(verified_tokens)
    if len(verified_tables) != len(tables):
        fail("the updated input configuration could not be verified.")
    for _field, opening, closing in verified_tables:
        fields = [field for field in direct_fields(verified_tokens, opening, closing)
                  if verified_tokens[field][1] == "follow_mouse"]
        if len(fields) != 1 or verified_tokens[fields[0] + 2][1] != "1":
            fail("the updated focus-follows-mouse setting could not be verified.")
    return updated, changed


def main() -> None:
    if len(sys.argv) != 2:
        fail("expected exactly one DMS input Lua file path.")
    path = Path(sys.argv[1])
    try:
        source = path.read_text(encoding="utf-8")
    except OSError as exc:
        fail(f"cannot read DMS input configuration: {exc}")
    updated, changed = migrate(source)
    if changed:
        print("Enabled input.follow_mouse = 1; other DMS input preferences were preserved.", file=sys.stderr)
    else:
        print("input.follow_mouse is already 1.", file=sys.stderr)
    sys.stdout.write(updated)


if __name__ == "__main__":
    main()
