#!/usr/bin/env python3
"""Safely apply Cronos pointer-focus and US-International keyboard defaults.

Normal mode applies the one-time focus and keyboard defaults. --fill-missing adds
only absent defaults, preserving explicit DMS choices. --repair-only fixes a previous
literal line-break escape without changing current input preferences.
The caller owns backups and atomic replacement.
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
                elif current == "\\":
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
    # Return actual leading indentation only, not arbitrary Lua code before
    # an inline table field. Reusing the full prefix inside a generated table
    # can duplicate braces (e.g. hl.config({ input = { ... })) on one-line DMS
    # configurations and leave the resulting Lua unbalanced.
    indent = prefix[: len(prefix) - len(prefix.lstrip(" \\t"))]
    return line_start, indent


def normalize_legacy_linebreaks(source: str) -> str:
    # Repair only the malformed field separator emitted by the earlier
    # Cronos migration: literal backslash-n followed by Lua table indentation.
    pattern = re.compile(r",\\n([ \t]+)(?=[A-Za-z_][A-Za-z0-9_]*\s*=)")
    return pattern.sub(lambda match: ",\n" + match.group(1), source)


INPUT_DEFAULTS = (
    ("follow_mouse", "number", "1"),
    ("mouse_refocus", "identifier", "true"),
    ("kb_layout", "string", '"us"'),
    ("kb_variant", "string", '"intl"'),
)


def token_matches(token: Token, expected_type: str, expected_value: str) -> bool:
    kind, raw, _start, _end = token
    if kind != expected_type:
        return False
    if expected_type == "string":
        return (len(raw) >= 2 and raw[0] in ("'", '"')
                and raw[-1] == raw[0] and raw[1:-1] == expected_value[1:-1])
    return raw == expected_value


def migrate(source: str, ensure_defaults: bool, preserve_existing: bool = False) -> tuple[str, bool]:
    original = source
    source = normalize_legacy_linebreaks(source)
    changed = source != original
    tokens = tokenize(source)
    tables = input_tables(tokens)
    if not tables:
        fail("no direct input table inside hl.config() was found; the file was preserved.")

    edits: list[tuple[int, int, str]] = []
    for input_field, opening, closing in tables:
        fields = direct_fields(tokens, opening, closing)
        missing: list[str] = []
        for name, expected_type, expected_value in INPUT_DEFAULTS:
            found = [field for field in fields if tokens[field][1] == name]
            if len(found) > 1:
                fail(f"an input table contains multiple {name} properties; the file was preserved.")
            if not found:
                if ensure_defaults:
                    missing.append(f"{name} = {expected_value},")
                continue

            field = found[0]
            if field + 2 >= closing:
                fail(f"{name} has no value; the file was preserved.")
            value = tokens[field + 2]
            if not ensure_defaults:
                if name == "follow_mouse" and (
                    value[0] != "number" or value[1] not in {"0", "1", "2", "3"}
                ):
                    fail("follow_mouse is not a supported integer value; the file was preserved.")
                continue
            if preserve_existing:
                # A DMS GUI value is authoritative once explicitly present.
                # This mode exists to restore only keys DMS left absent.
                continue

            # Replace only a simple literal. Refuse expressions so that a
            # user's custom Lua logic is never partially rewritten.
            if field + 3 >= len(tokens) or tokens[field + 3][1] not in {",", ";", "}"}:
                fail(f"{name} is not a simple Lua literal; the file was preserved.")
            if value[0] != expected_type:
                fail(f"{name} has an unexpected Lua value type; the file was preserved.")
            if not token_matches(value, expected_type, expected_value):
                edits.append((value[2], value[3], expected_value))

        if missing:
            if fields:
                line_start, child_indent = indentation(source, tokens[fields[0]][2])
                line_prefix = source[line_start:tokens[fields[0]][2]]
                if line_prefix.strip():
                    # The first field shares a line with the input table
                    # declaration. Insert immediately after the opening brace.
                    _line_start, parent_indent = indentation(source, tokens[input_field][2])
                    child_indent = parent_indent + "    "
                    position = tokens[opening][3]
                    insertion = "\n" + child_indent + ("\n" + child_indent).join(missing) + "\n" + child_indent
                else:
                    # The first field is already on its own indented line.
                    position = line_start
                    insertion = child_indent + ("\n" + child_indent).join(missing) + "\n"
            else:
                _line_start, parent_indent = indentation(source, tokens[input_field][2])
                child_indent = parent_indent + "    "
                position = tokens[opening][3]
                insertion = "\n" + child_indent + ("\n" + child_indent).join(missing) + "\n" + child_indent
            edits.append((position, position, insertion))

    updated = source
    for edit_start, edit_end, edit_value in sorted(edits, key=lambda item: item[0], reverse=True):
        updated = updated[:edit_start] + edit_value + updated[edit_end:]
    changed = changed or bool(edits)

    verified_tokens = tokenize(updated)
    verified_tables = input_tables(verified_tokens)
    if len(verified_tables) != len(tables):
        fail("the updated input configuration could not be verified.")
    for _field, opening, closing in verified_tables:
        fields = direct_fields(verified_tokens, opening, closing)
        focus_fields = [field for field in fields if verified_tokens[field][1] == "follow_mouse"]
        if len(focus_fields) > 1:
            fail("the updated input configuration contains duplicate follow_mouse properties.")
        if focus_fields and (
            verified_tokens[focus_fields[0] + 2][0] != "number"
            or verified_tokens[focus_fields[0] + 2][1] not in {"0", "1", "2", "3"}
        ):
            fail("the updated input configuration contains an invalid follow_mouse value.")
        if ensure_defaults:
            for name, expected_type, expected_value in INPUT_DEFAULTS:
                found = [field for field in fields if verified_tokens[field][1] == name]
                if len(found) != 1:
                    fail(f"the updated {name} property could not be verified.")
                if not preserve_existing and not token_matches(
                    verified_tokens[found[0] + 2], expected_type, expected_value
                ):
                    fail(f"the updated {name} default could not be verified.")
    if r",\\n[ \t]+" in updated:
        fail("a malformed literal line-break escape remains in the DMS input configuration.")
    return updated, changed

def main() -> None:
    ensure_defaults = True
    preserve_existing = False
    args = sys.argv[1:]
    if args and args[0] == "--repair-only":
        ensure_defaults = False
        args = args[1:]
    elif args and args[0] == "--fill-missing":
        preserve_existing = True
        args = args[1:]
    if len(args) != 1:
        fail("expected one DMS input Lua path, optionally preceded by --fill-missing or --repair-only.")
    path = Path(args[0])
    try:
        source = path.read_text(encoding="utf-8")
    except OSError as exc:
        fail(f"cannot read DMS input configuration: {exc}")
    updated, changed = migrate(source, ensure_defaults, preserve_existing)
    if changed:
        if preserve_existing:
            print("Filled missing DMS input defaults without changing existing preferences.", file=sys.stderr)
        elif ensure_defaults:
            print("Applied focus-follows-mouse and US-International dead-key defaults.", file=sys.stderr)
        else:
            print("Repaired legacy DMS input formatting without changing input preferences.", file=sys.stderr)
    elif preserve_existing:
        print("All DMS input defaults already exist; explicit preferences preserved.", file=sys.stderr)
    elif ensure_defaults:
        print("Cronos pointer-focus and US-International keyboard defaults are already set.", file=sys.stderr)
    else:
        print("DMS input formatting is already valid; focus preference preserved.", file=sys.stderr)
    sys.stdout.write(updated)


if __name__ == "__main__":
    main()
