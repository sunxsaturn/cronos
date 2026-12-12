#!/usr/bin/env python3
"""Emit a privacy-filtered inventory of DMS user customizations for owner CI."""
from __future__ import annotations

import hashlib
import json
import os
import re
from pathlib import Path
from typing import Any

HOME = Path.home().resolve()
CONFIG = HOME / ".config"
DMS_SETTINGS = CONFIG / "dms" / "settings.json"
HYPR_DMS = CONFIG / "hypr" / "dms"
SUMMARY = Path(os.environ.get("GITHUB_STEP_SUMMARY", "/dev/stdout"))

SAFE_KEY_PARTS = (
    "bar", "widget", "font", "icon", "cursor", "theme", "matugen", "scheme",
    "color", "opacity", "transparency", "blur", "animation", "round", "corner",
    "radius", "position", "spacing", "padding", "clock", "workspace", "layout",
    "bind", "shortcut", "wallpaper", "terminal", "display", "scale", "height",
    "width", "shadow", "interface", "style", "active", "inactive", "focus",
    "keyboard", "input", "border", "outline", "monitor", "launcher", "dock",
    "notification", "island", "taskbar", "panel", "separator", "gesture",
    "fullscreen", "enabled", "visible", "show", "hide", "auto", "id", "type",
)
SENSITIVE_KEY_PARTS = (
    "password", "secret", "token", "credential", "api", "auth", "email",
    "account", "username", "latitude", "longitude", "location", "filepath",
    "directory", "path", "url", "uri", "oauth", "clientid", "clientsecret", "accesskey",
)
SECRET_VALUE = re.compile(
    r"(?i)(bearer\s+)[A-Za-z0-9._~+/-]+=*|"
    r"((?:token|secret|password|api[_-]?key|client[_-]?secret)\s*[:=]\s*)"
    r"(['\"]?)[^\s,'\"]+"
)
ABSOLUTE_PATH = re.compile(r"(?<![A-Za-z0-9])/(?:home|root|mnt|run|tmp|var|etc)/[^\s'\"]+")
URL_VALUE = re.compile(r"https?://[^\s'\"]+", re.IGNORECASE)


def safe_value(value: Any) -> Any:
    if isinstance(value, dict):
        result: dict[str, Any] = {}
        for key, child in value.items():
            normalized = re.sub(r"[^a-z0-9]", "", str(key).lower())
            if any(part in normalized for part in SENSITIVE_KEY_PARTS):
                continue
            if any(part in normalized for part in SAFE_KEY_PARTS):
                cleaned = safe_value(child)
                if cleaned not in ({}, [], None):
                    result[str(key)] = cleaned
            elif isinstance(child, (dict, list)):
                cleaned = safe_value(child)
                if cleaned not in ({}, [], None):
                    result[str(key)] = cleaned
        return result
    if isinstance(value, list):
        result = []
        for item in value:
            cleaned = safe_value(item)
            if cleaned not in (None, {}, []):
                result.append(cleaned)
        return result
    if isinstance(value, str):
        text = ABSOLUTE_PATH.sub("<redacted-path>", value)
        text = URL_VALUE.sub("<redacted-url>", text)
        text = SECRET_VALUE.sub(r"\1\2<redacted>", text)
        if len(text) > 240:
            return "<omitted-long-value>"
        return text
    if isinstance(value, (int, float, bool)) or value is None:
        return value
    return "<omitted-unsupported-value>"


def safe_lua(path: Path) -> str:
    text = path.read_text(encoding="utf-8", errors="replace")
    text = text.replace(str(HOME), "$HOME")
    text = text.replace(HOME.name, "$USER")
    text = SECRET_VALUE.sub(r"\1\2<redacted>", text)
    text = ABSOLUTE_PATH.sub("<redacted-path>", text)
    text = URL_VALUE.sub("<redacted-url>", text)
    text = re.sub(r"(?<![A-Za-z0-9])[A-Za-z0-9_+/=-]{48,}(?![A-Za-z0-9])", "<redacted-long-string>", text)
    return text.strip()


def write(text: str) -> None:
    print(text)
    if SUMMARY != Path("/dev/stdout"):
        with SUMMARY.open("a", encoding="utf-8") as stream:
            stream.write(text)
            stream.write("\n")


def main() -> None:
    write("## DMS user customization inventory")
    write("")
    write("Privacy filter: credential/API/auth fields, account identifiers, locations, URLs and absolute paths are omitted or redacted.")
    write("")

    def emit_json_profile(title: str, path: Path) -> None:
        write(f"### {title}")
        write("")
        if path.is_file() and not path.is_symlink():
            try:
                data = json.loads(path.read_text(encoding="utf-8"))
            except (OSError, json.JSONDecodeError) as exc:
                write(f"- Unreadable ({type(exc).__name__})")
            else:
                write(json.dumps(safe_value(data), ensure_ascii=False, indent=2, sort_keys=True))
                write("")
                write(f"- Source: {path.name} ({path.stat().st_size} bytes)")
        else:
            write("- Missing or not a regular file")
        write("")

    emit_json_profile("DMS visual, layout and interaction preferences", DMS_SETTINGS)
    emit_json_profile("DMS wallpaper session preferences (paths omitted)", HOME / ".local/state/dms/session.json")

    write("### Hyprland DMS-owned Lua customizations")
    write("")
    found = False
    if HYPR_DMS.is_dir() and not HYPR_DMS.is_symlink():
        for name in ("binds-user.lua", "input.lua", "layout.lua", "windowrules.lua"):
            path = HYPR_DMS / name
            if path.is_symlink() or not path.is_file():
                continue
            found = True
            digest = hashlib.sha256(path.read_bytes()).hexdigest()[:16]
            write(f"#### {path.name} ({path.stat().st_size} bytes; SHA-256 {digest})")
            write("")
            write(safe_lua(path))
            write("")
    if not found:
        write("- No regular Lua files found in ~/.config/hypr/dms/.")

    write("")
    write("### Other DMS config inventory")
    write("")
    dms_dir = CONFIG / "dms"
    if dms_dir.is_dir() and not dms_dir.is_symlink():
        for path in sorted(dms_dir.iterdir()):
            if path.is_symlink():
                kind = "symlink (contents not read)"
            elif path.is_file():
                kind = f"file ({path.stat().st_size} bytes)"
            elif path.is_dir():
                kind = "directory (contents not read)"
            else:
                kind = "other"
            write(f"- {path.name} — {kind}")
    else:
        write("- ~/.config/dms/ is missing or unsafe.")


if __name__ == "__main__":
    main()
