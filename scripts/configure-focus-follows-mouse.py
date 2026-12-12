#!/usr/bin/env python3
"""Ensure Hyprland loads DMS input.lua and enable pointer focus once by default."""
from __future__ import annotations
import os
import re
import stat
import subprocess
import sys
import tempfile
from pathlib import Path

def fail(message: str) -> None:
    raise SystemExit(f"cronos mouse focus: ERROR: {message}")

def confined(path: Path, home: Path, label: str) -> Path:
    if not path.is_absolute():
        fail(f"{label} must be an absolute path.")
    resolved = Path(os.path.realpath(path.parent)) / path.name
    try:
        if os.path.commonpath((str(home), str(resolved))) != str(home):
            fail(f"{label} resolves outside HOME: {resolved}")
    except ValueError:
        fail(f"{label} resolves outside HOME: {resolved}")
    return resolved

def inspect_file(path: Path, label: str, uid: int) -> os.stat_result | None:
    if path.is_symlink():
        fail(f"{label} is a symlink; it was preserved: {path}")
    if not path.exists():
        return None
    info = path.stat(follow_symlinks=False)
    if not stat.S_ISREG(info.st_mode) or info.st_uid != uid or info.st_nlink != 1:
        fail(f"{label} must be a user-owned regular file with one hard link; it was preserved: {path}")
    return info

def read_text(path: Path, label: str, uid: int) -> tuple[str | None, os.stat_result | None]:
    info = inspect_file(path, label, uid)
    if info is None:
        return None, None
    try:
        return path.read_text(encoding="utf-8"), info
    except (OSError, UnicodeError) as exc:
        fail(f"cannot read {label}: {exc}")

def strip_lua_comments(source: str) -> list[str]:
    result: list[str] = []
    long_close: str | None = None
    for line in source.splitlines(keepends=True):
        output: list[str] = []
        i = 0
        quote: str | None = None
        escaped = False
        while i < len(line):
            if long_close is not None:
                end = line.find(long_close, i)
                if end < 0:
                    i = len(line)
                    continue
                i = end + len(long_close)
                long_close = None
                continue
            char = line[i]
            if quote is not None:
                output.append(char)
                if escaped:
                    escaped = False
                elif char == "\\":
                    escaped = True
                elif char == quote:
                    quote = None
                i += 1
                continue
            if line.startswith("--", i):
                block = re.match(r"--\[(=*)\[", line[i:])
                if block:
                    long_close = "]" + block.group(1) + "]"
                    i += block.end()
                    continue
                break
            if char in ("'", '"'):
                quote = char
                output.append(char)
                i += 1
                continue
            if char == "[":
                block = re.match(r"\[(=*)\[", line[i:])
                if block:
                    long_close = "]" + block.group(1) + "]"
                    i += block.end()
                    continue
            output.append(char)
            i += 1
        result.append("".join(output))
    return result

def ensure_dms_imports(source: str) -> tuple[str, bool]:
    modules = ("dms.input", "dms.windowrules")
    patterns = {
        module: re.compile(
            r"""require\s*\(\s*(['"])"""
            + re.escape(module)
            + r"""\1\s*\)\s*;?"""
        )
        for module in modules
    }
    code_lines = strip_lua_comments(source)
    import_lines: dict[str, list[int]] = {module: [] for module in modules}
    binds_pattern = re.compile(r"""require\s*\(\s*(['"])dms\.binds\1\s*\)\s*;?""")
    binds_lines: list[int] = []

    for index, code in enumerate(code_lines):
        for module, pattern in patterns.items():
            if pattern.search(code):
                if not pattern.fullmatch(code.strip()):
                    fail(
                        f"{module} is imported through an unsupported inline Lua expression; "
                        "hyprland.lua was preserved."
                    )
                import_lines[module].append(index)
        if binds_pattern.fullmatch(code.strip()):
            binds_lines.append(index)

    for module, found in import_lines.items():
        if len(found) > 1:
            fail(f"hyprland.lua has multiple active {module} imports; it was preserved.")

    lines = source.splitlines(keepends=True)
    changed = False

    # DMS's documented module order loads input before keybinds and window rules.
    # Insert before dms.binds where possible; otherwise keep it before windowrules.
    if not import_lines["dms.input"]:
        anchors = binds_lines or import_lines["dms.windowrules"]
        if anchors:
            lines.insert(anchors[0], 'require("dms.input")\n')
        else:
            if lines and not lines[-1].endswith("\n"):
                lines[-1] += "\n"
            lines.append('require("dms.input")\n')
        changed = True

    if not import_lines["dms.windowrules"]:
        if lines and not lines[-1].endswith("\n"):
            lines[-1] += "\n"
        lines.append('require("dms.windowrules")\n')
        changed = True

    updated = "".join(lines)
    return updated, changed
def atomic_write(path: Path, content: bytes, mode: int) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, temporary = tempfile.mkstemp(prefix=f".{path.name}.cronos-", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as stream:
            stream.write(content)
            stream.flush()
            os.fsync(stream.fileno())
            os.fchmod(stream.fileno(), mode)
        os.replace(temporary, path)
    except Exception:
        try:
            os.unlink(temporary)
        except FileNotFoundError:
            pass
        raise

def secure_directory(path: Path, uid: int, label: str) -> None:
    if path.is_symlink():
        fail(f"{label} is a symlink; it was preserved: {path}")
    path.mkdir(parents=True, exist_ok=True, mode=0o700)
    if path.stat().st_uid != uid:
        fail(f"{label} is not owned by the desktop user: {path}")
    os.chmod(path, 0o700)

def main() -> None:
    if sys.argv[1:] != ["--apply", "--yes"]:
        fail("invoke only through the approved Cronos installer with --apply --yes.")
    if os.environ.get("CRONOS_INSTALLER_APPROVED") != "1":
        fail("the top-level installer approval is required.")
    if os.geteuid() == 0:
        fail("run as the desktop user, not root.")
    raw_home = os.environ.get("HOME", "")
    if not raw_home or not os.path.isabs(raw_home):
        fail("HOME is missing or not absolute.")
    home = Path(os.path.realpath(raw_home))
    if not home.is_dir() or home.stat().st_uid != os.getuid():
        fail("HOME must be an existing directory owned by the desktop user.")

    config_home = Path(os.path.realpath(os.environ.get("XDG_CONFIG_HOME") or str(home / ".config")))
    state_home = Path(os.path.realpath(os.environ.get("XDG_STATE_HOME") or str(home / ".local" / "state")))
    for path, label in ((config_home, "XDG_CONFIG_HOME"), (state_home, "XDG_STATE_HOME")):
        try:
            if not os.path.isabs(path) or os.path.commonpath((str(home), str(path))) != str(home):
                fail(f"{label} resolves outside HOME: {path}")
        except ValueError:
            fail(f"{label} resolves outside HOME: {path}")

    main_config = confined(config_home / "hypr" / "hyprland.lua", home, "Hyprland configuration")
    input_config = confined(config_home / "hypr" / "dms" / "input.lua", home, "DMS input configuration")
    state_root = confined(state_home / "cronos", home, "Cronos state directory")
    marker = confined(state_root / "focus-follows-mouse-default.done", home, "focus preference marker")
    backup_root = confined(state_root / "focus-follows-mouse-backups", home, "focus backup directory")
    uid = os.getuid()

    main_text, main_info = read_text(main_config, "Hyprland configuration", uid)
    if main_text is None or main_info is None:
        fail(f"DMS did not create hyprland.lua: {main_config}")
    template = Path(__file__).resolve().parent.parent / "config" / "hypr" / "dms" / "input.lua"
    if template.is_symlink() or not template.is_file():
        fail("the trusted DMS input template is missing or unsafe.")
    try:
        template_text = template.read_text(encoding="utf-8")
    except (OSError, UnicodeError) as exc:
        fail(f"cannot read the trusted DMS input template: {exc}")

    marker_text, marker_info = read_text(marker, "focus preference marker", uid)
    marker_version = marker_text.strip() if marker_text is not None else None
    # v1/v2 wrote defaults only to the DMS input fragment. The generated
    # hyprland.lua still retained DMS's conflicting follow_mouse=0 and empty
    # keyboard layout. v3 migrates that authoritative main input table once.
    # A zero-byte marker is the old repair-user-session marker: preserve any
    # explicit DMS-fragment values, but repair the stale main-config defaults.
    legacy_empty_marker = marker_text is not None and not marker_version
    if legacy_empty_marker:
        marker_version = "focus-follows-mouse-default-v2"
    known_markers = {
        "focus-follows-mouse-default-v1",
        "focus-follows-mouse-default-v2",
        "focus-follows-mouse-default-v3",
    }
    if marker_version is not None and marker_version not in known_markers:
        fail("the focus preference marker has an unknown version; it was preserved.")
    restore_main_defaults = marker_version != "focus-follows-mouse-default-v3"
    apply_input_defaults = marker_version not in {
        "focus-follows-mouse-default-v2",
        "focus-follows-mouse-default-v3",
    }
    write_marker = restore_main_defaults or apply_input_defaults or legacy_empty_marker

    old_input, input_info = read_text(input_config, "DMS input configuration", uid)
    if old_input is None or not old_input.strip():
        input_base, fill_missing = template_text, False
    elif not any(line.strip() for line in strip_lua_comments(old_input)):
        # A comments-only DMS input.lua is not an explicit user preference.
        # Keep every existing comment, but restore the trusted active input
        # table so stale defaults in hyprland.lua cannot win at session start.
        input_base = template_text.rstrip("\\n") + "\\n\\n" + old_input
        fill_missing = not apply_input_defaults
    else:
        input_base, fill_missing = old_input, not apply_input_defaults

    migrator = Path(__file__).resolve().parent / "migrate-focus-follows-mouse.py"
    if migrator.is_symlink() or not migrator.is_file():
        fail("the trusted focus migrator is missing or unsafe.")
    input_config.parent.mkdir(parents=True, exist_ok=True)
    try:
        with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8",
                                         prefix=".cronos-focus-source-",
                                         dir=input_config.parent, delete=True) as staged:
            staged.write(input_base)
            staged.flush()
            command = [sys.executable, str(migrator)]
            if fill_missing:
                command.append("--fill-missing")
            command.append(staged.name)
            result = subprocess.run(command, text=True, encoding="utf-8",
                                    capture_output=True, check=False)
    except OSError as exc:
        fail(f"could not stage or run the focus migrator: {exc}")
    if result.returncode:
        fail("the DMS input config could not be safely migrated; it was preserved: " +
             (result.stderr.strip() or str(result.returncode)))

    new_input = result.stdout

    # DMS's generated main config contains an input table of its own. Older
    # Cronos revisions changed only dms/input.lua, leaving conflicting values
    # (notably follow_mouse=0 and kb_layout="") active in hyprland.lua. Migrate
    # this table once; later v3 runs fill only missing keys to preserve GUI edits.
    main_config.parent.mkdir(parents=True, exist_ok=True)
    try:
        with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8",
                                         prefix=".cronos-hyprland-source-",
                                         dir=main_config.parent, delete=True) as staged_main:
            staged_main.write(main_text)
            staged_main.flush()
            main_command = [sys.executable, str(migrator)]
            if not restore_main_defaults:
                main_command.append("--fill-missing")
            main_command.append(staged_main.name)
            main_result = subprocess.run(main_command, text=True, encoding="utf-8",
                                         capture_output=True, check=False)
    except OSError as exc:
        fail(f"could not stage or run the main Hyprland input migration: {exc}")
    if main_result.returncode:
        diagnostic = main_result.stderr.strip()
        if "no direct input table inside hl.config() was found" in diagnostic:
            # Some DMS templates leave all input settings in dms/input.lua.
            # Do not fail an otherwise healthy setup merely because the main
            # file has no competing table to migrate.
            new_main_input = main_text
            print("The generated main config has no input table; DMS input.lua remains authoritative.")
        else:
            fail("the Hyprland main input config could not be safely migrated; it was preserved: " +
                 (diagnostic or str(main_result.returncode)))
    else:
        new_main_input = main_result.stdout
    new_main, _ = ensure_dms_imports(new_main_input)
    changes: list[tuple[Path, bytes, int, bytes | None]] = []
    if new_input != old_input:
        changes.append((input_config, new_input.encode("utf-8"),
                        stat.S_IMODE(input_info.st_mode) if input_info else 0o644,
                        old_input.encode("utf-8") if old_input is not None else None))
    if new_main != main_text:
        changes.append((main_config, new_main.encode("utf-8"),
                        stat.S_IMODE(main_info.st_mode), main_text.encode("utf-8")))
    if write_marker:
        changes.append((
            marker,
            b"focus-follows-mouse-default-v3\n",
            0o600,
            marker_text.encode("utf-8") if marker_text is not None else None,
        ))

    backup_dir: Path | None = None
    if changes:
        secure_directory(state_root, uid, "Cronos state directory")
        secure_directory(backup_root, uid, "focus backup directory")
        backup_dir = Path(tempfile.mkdtemp(prefix="focus-", dir=backup_root))
        os.chmod(backup_dir, 0o700)

    backups: dict[Path, Path] = {}
    for path, _content, _mode, original in changes:
        if original is None:
            continue
        assert backup_dir is not None
        backup_path = backup_dir / path.name
        try:
            with backup_path.open("xb") as stream:
                stream.write(original)
            os.chmod(backup_path, 0o600)
        except OSError as exc:
            fail(f"could not back up {path}; no configuration changes were made: {exc}")
        backups[path] = backup_path

    changed_paths: list[Path] = []
    try:
        if write_marker:
            current_marker, _current_info = read_text(marker, "focus preference marker", uid)
            if current_marker != marker_text:
                fail("the focus marker changed during migration; it was preserved.")
        for path, content, mode, _original in changes:
            atomic_write(path, content, mode)
            changed_paths.append(path)
    except Exception as exc:
        rollback_errors: list[str] = []
        for path in reversed(changed_paths):
            try:
                backup_path = backups.get(path)
                if backup_path is None:
                    path.unlink(missing_ok=True)
                else:
                    mode = next(item[2] for item in changes if item[0] == path)
                    atomic_write(path, backup_path.read_bytes(), mode)
            except OSError as rollback_exc:
                rollback_errors.append(f"{path}: {rollback_exc}")
        detail = f"; rollback incomplete: {', '.join(rollback_errors)}" if rollback_errors else "; prior files restored"
        fail(f"mouse-focus setup failed: {exc}{detail}")

    if old_input is None or not old_input.strip():
        print("Installed the managed DMS input defaults.")
    elif new_input != old_input and apply_input_defaults:
        print("Applied the Cronos focus and US-International keyboard defaults to the DMS input fragment.")
    elif new_input != old_input and fill_missing:
        print("Filled missing DMS input defaults without changing existing preferences.")
    elif new_input != old_input:
        print("Repaired DMS input formatting without changing later GUI preferences.")
    else:
        print("Preserved the existing DMS input preferences.")
    if restore_main_defaults:
        print("Restored the generated Hyprland main input defaults; the previous conflicting values were backed up.")
    elif new_main != main_text:
        print("Filled missing main Hyprland input defaults without changing existing preferences.")
    print('Verified exactly one active require("dms.input") and require("dms.windowrules") in hyprland.lua.')
    if write_marker:
        print("Recorded input-default migration v3; later DMS GUI choices will be preserved.")
    if backup_dir is not None:
        print(f"Private rollback copies: {backup_dir}")

if __name__ == "__main__":
    main()
