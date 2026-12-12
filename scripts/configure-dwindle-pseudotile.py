#!/usr/bin/env python3
"""Enable Dwindle pseudotiling while preserving the rest of DMS layout.lua."""

from __future__ import annotations

import os
import re
import stat
import sys
import tempfile
from datetime import datetime
from pathlib import Path

Token = tuple[str, str, int, int]


def fail(message: str) -> None:
    raise SystemExit(f"cronos Dwindle pseudotile: ERROR: {message}")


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
    index = 0
    while index < len(source):
        char = source[index]
        if char.isspace():
            index += 1
            continue
        if source.startswith("--", index):
            block = long_bracket(source, index + 2)
            if block:
                index = block[0]
            else:
                newline = source.find("\n", index + 2)
                index = len(source) if newline < 0 else newline + 1
            continue
        if char in ("'", '"'):
            quote = char
            start = index
            index += 1
            escaped = False
            while index < len(source):
                current = source[index]
                if escaped:
                    escaped = False
                elif current == "\\":
                    escaped = True
                elif current == quote:
                    index += 1
                    break
                index += 1
            else:
                fail("unterminated quoted Lua string.")
            tokens.append(("string", source[start:index], start, index))
            continue
        if char == "[":
            block = long_bracket(source, index)
            if block:
                end, value = block
                tokens.append(("string", value, index, end))
                index = end
                continue
        if char.isalpha() or char == "_":
            start = index
            index += 1
            while index < len(source) and (source[index].isalnum() or source[index] == "_"):
                index += 1
            tokens.append(("identifier", source[start:index], start, index))
            continue
        if char.isdigit():
            start = index
            index += 1
            while index < len(source) and (source[index].isdigit() or source[index] == "."):
                index += 1
            tokens.append(("number", source[start:index], start, index))
            continue
        tokens.append(("symbol", char, index, index + 1))
        index += 1
    return tokens


def matching(tokens: list[Token], opening: int, left: str = "{", right: str = "}") -> int:
    if tokens[opening][1] != left:
        fail("internal Lua table parser error.")
    depth = 0
    for index in range(opening, len(tokens)):
        value = tokens[index][1]
        if value == left:
            depth += 1
        elif value == right:
            depth -= 1
            if depth == 0:
                return index
    fail("a DMS layout Lua table is not closed.")


def direct_fields(tokens: list[Token], opening: int, closing: int) -> list[int]:
    fields: list[int] = []
    braces = parentheses = brackets = 0
    for index in range(opening + 1, closing):
        value = tokens[index][1]
        if braces == 0 and parentheses == 0 and brackets == 0:
            if (tokens[index][0] == "identifier"
                    and index + 1 < closing
                    and tokens[index + 1][1] == "="):
                fields.append(index)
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


def config_tables(tokens: list[Token]) -> list[tuple[int, int]]:
    found: list[tuple[int, int]] = []
    for index in range(len(tokens) - 4):
        if [token[1] for token in tokens[index:index + 4]] == ["hl", ".", "config", "("]:
            if tokens[index + 4][1] != "{":
                fail("hl.config() does not use a literal table; the file was preserved.")
            opening = index + 4
            found.append((opening, matching(tokens, opening)))
    return found


def insert_field(source: str, tokens: list[Token], opening: int, closing: int,
                 fields: list[int], expression: str) -> str:
    close_position = tokens[closing][2]
    line_start = source.rfind("\n", 0, close_position) + 1
    before_close = source[line_start:close_position]
    if before_close.strip():
        previous = source[:close_position].rstrip()
        separator = "" if not previous or previous[-1] in "{,;" else ","
        return source[:close_position] + separator + " " + expression + source[close_position:]

    close_indent = before_close
    if fields:
        first_position = tokens[fields[0]][2]
        first_line = source.rfind("\n", 0, first_position) + 1
        prefix = source[first_line:first_position]
        child_indent = prefix[:len(prefix) - len(prefix.lstrip(" \t"))]
        if not child_indent:
            child_indent = close_indent + "    "
    else:
        child_indent = close_indent + "    "
    insertion = child_indent + expression + "\n"
    return source[:line_start] + insertion + source[line_start:]


def update_layout(source: str) -> tuple[str, bool]:
    tokens = tokenize(source)
    tables = config_tables(tokens)
    if len(tables) != 1:
        fail(f"expected one literal hl.config() table, found {len(tables)}.")
    root_open, root_close = tables[0]
    root_fields = direct_fields(tokens, root_open, root_close)
    dwindle_fields = [field for field in root_fields if tokens[field][1] == "dwindle"]

    if len(dwindle_fields) > 1:
        fail("the DMS layout contains multiple dwindle tables.")
    if not dwindle_fields:
        updated = insert_field(
            source, tokens, root_open, root_close, root_fields,
            "dwindle = {\n            pseudotile = true,\n        },",
        )
    else:
        field = dwindle_fields[0]
        if field + 2 >= root_close or tokens[field + 1][1] != "=" or tokens[field + 2][1] != "{":
            fail("the DMS dwindle setting is not a literal table; the file was preserved.")
        dwindle_open = field + 2
        dwindle_close = matching(tokens, dwindle_open)
        nested_fields = direct_fields(tokens, dwindle_open, dwindle_close)
        pseudo_fields = [item for item in nested_fields if tokens[item][1] == "pseudotile"]
        if len(pseudo_fields) > 1:
            fail("the DMS dwindle table contains duplicate pseudotile properties.")
        if not pseudo_fields:
            updated = insert_field(
                source, tokens, dwindle_open, dwindle_close, nested_fields,
                "pseudotile = true,",
            )
        else:
            pseudo = pseudo_fields[0]
            if pseudo + 2 >= dwindle_close or tokens[pseudo + 1][1] != "=":
                fail("the DMS pseudotile property has no simple value.")
            value = tokens[pseudo + 2]
            if value[0] != "identifier" or value[1] not in {"true", "false"}:
                fail("the DMS pseudotile property is not a boolean literal; the file was preserved.")
            if pseudo + 3 < dwindle_close and tokens[pseudo + 3][1] not in {",", ";"}:
                fail("the DMS pseudotile property uses an expression; the file was preserved.")
            if value[1] == "true":
                updated = source
            else:
                updated = source[:value[2]] + "true" + source[value[3]:]

    # Parse again and verify exactly one nested dwindle.pseudotile = true.
    checked = tokenize(updated)
    checked_tables = config_tables(checked)
    if len(checked_tables) != 1:
        fail("the updated DMS layout could not be parsed.")
    root_open, root_close = checked_tables[0]
    root_fields = direct_fields(checked, root_open, root_close)
    dwindle_fields = [field for field in root_fields if checked[field][1] == "dwindle"]
    if len(dwindle_fields) != 1:
        fail("the updated DMS layout does not have exactly one dwindle table.")
    dwindle_open = dwindle_fields[0] + 2
    if checked[dwindle_open][1] != "{":
        fail("the updated DMS dwindle table is invalid.")
    dwindle_close = matching(checked, dwindle_open)
    nested_fields = direct_fields(checked, dwindle_open, dwindle_close)
    pseudo_fields = [field for field in nested_fields if checked[field][1] == "pseudotile"]
    if len(pseudo_fields) != 1 or checked[pseudo_fields[0] + 2][1] != "true":
        fail("the updated DMS layout failed pseudotile verification.")
    return updated, updated != source


def safe_path(path: Path) -> tuple[Path, Path, os.stat_result]:
    if not path.is_absolute():
        fail("the layout path must be absolute.")
    home = Path(os.path.realpath(os.environ.get("HOME", "")))
    resolved_parent = Path(os.path.realpath(path.parent))
    try:
        if os.path.commonpath((str(home), str(resolved_parent))) != str(home):
            fail("the layout path resolves outside HOME.")
    except ValueError:
        fail("the layout path resolves outside HOME.")
    if path.is_symlink():
        fail("layout.lua is a symlink; it was preserved.")
    try:
        info = path.stat(follow_symlinks=False)
    except OSError as exc:
        fail(f"cannot stat layout.lua: {exc}")
    if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_nlink != 1:
        fail("layout.lua must be a user-owned regular file with one hard link; it was preserved.")
    return home, resolved_parent / path.name, info


def main() -> None:
    if len(sys.argv) != 2:
        fail("expected exactly one absolute path to DMS layout.lua.")
    original_path = Path(sys.argv[1])
    home, path, info = safe_path(original_path)
    try:
        original = path.read_text(encoding="utf-8")
    except (OSError, UnicodeError) as exc:
        fail(f"cannot read layout.lua: {exc}")
    updated, changed = update_layout(original)
    if not changed:
        print("Dwindle pseudotiling is already enabled; existing layout preferences were preserved.")
        return

    state_base = Path(os.environ.get("XDG_STATE_HOME", str(home / ".local/state")))
    state_root = Path(os.path.realpath(state_base / "cronos"))
    try:
        if os.path.commonpath((str(home), str(state_root))) != str(home):
            fail("Cronos state path resolves outside HOME.")
    except ValueError:
        fail("Cronos state path resolves outside HOME.")
    if state_root.is_symlink():
        fail("Cronos state directory is a symlink; it was preserved.")
    backup_root = state_root / "session-repair-backups"
    backup_root.mkdir(parents=True, exist_ok=True, mode=0o700)
    os.chmod(state_root, 0o700)
    os.chmod(backup_root, 0o700)
    stamp = datetime.now().strftime("%Y%m%d-%H%M%S-%f")
    backup_dir = Path(tempfile.mkdtemp(prefix=f"layout-pseudotile-{stamp}-", dir=backup_root))
    os.chmod(backup_dir, 0o700)
    backup = backup_dir / "layout.lua"
    with backup.open("xb") as stream:
        stream.write(original.encode("utf-8"))
    os.chmod(backup, 0o600)

    descriptor, temporary_name = tempfile.mkstemp(prefix=".layout.lua.cronos-", dir=path.parent)
    temporary = Path(temporary_name)
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8") as stream:
            stream.write(updated)
            stream.flush()
            os.fsync(stream.fileno())
            os.fchmod(stream.fileno(), stat.S_IMODE(info.st_mode))
        os.replace(temporary, path)
    except Exception as exc:
        temporary.unlink(missing_ok=True)
        fail(f"could not atomically update layout.lua: {exc}; original backup: {backup}")

    try:
        final = path.read_text(encoding="utf-8")
        verified, changed_again = update_layout(final)
        if changed_again:
            raise RuntimeError("pseudotile setting did not persist after replacement")
    except Exception as exc:
        try:
            os.replace(backup, path)
        except OSError as rollback_exc:
            fail(f"layout verification failed ({exc}) and rollback failed ({rollback_exc}); backup: {backup}")
        fail(f"layout verification failed ({exc}); the original file was restored.")
    print(f"Enabled Dwindle pseudotiling without changing other layout preferences; backup: {backup}")


if __name__ == "__main__":
    main()
