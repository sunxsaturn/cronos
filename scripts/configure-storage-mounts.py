#!/usr/bin/env python3
"""Safely discover local data filesystems and prepare UUID-based boot mounts."""

from __future__ import annotations

import argparse
import datetime as dt
import fcntl
import json
import os
import pwd
import re
import shutil
import stat
import subprocess
import sys
import tempfile
from pathlib import Path

SUPPORTED_FILESYSTEMS = {
    "ext2", "ext3", "ext4", "btrfs", "xfs", "f2fs",
    "vfat", "fat", "msdos", "exfat", "ntfs", "ntfs3", "fuseblk",
    "jfs", "reiserfs", "nilfs2", "hfsplus",
}
PSEUDO_OR_NON_DATA = {
    "", "swap", "crypto_luks", "lvm2_member", "linux_raid_member",
    "iso9660", "udf", "squashfs", "overlay", "tmpfs",
}
EFI_PARTTYPE = "c12a7328-f81f-11d2-ba4b-00a0c93ec93b"
SWAP_PARTTYPE = "0657fd6d-a4ab-11e3-9e4b-00a0c93ec93b"
MS_RESERVED_PARTTYPE = "e3c9e316-0b5c-4db8-817d-f92df00215ae"
UUID_PATTERN = re.compile(r"^[A-Za-z0-9-]{1,64}$")


class StorageError(RuntimeError):
    pass


def say(message: str) -> None:
    print(f"cronos storage: {message}")


def fail(message: str) -> int:
    print(f"cronos storage: ERROR: {message}", file=sys.stderr)
    return 1


def setting(name: str, default: str, test_mode: bool) -> str:
    value = os.environ.get(f"CRONOS_STORAGE_{name}")
    if value is None:
        return default
    if not test_mode:
        raise StorageError(f"production {name.lower()} path is fixed")
    return value


def command_path(name: str, default: str, test_mode: bool) -> str:
    path = setting(name.upper(), default, test_mode)
    if not Path(path).is_absolute():
        raise StorageError(f"{name} executable path must be absolute")
    if not Path(path).is_file() or not os.access(path, os.X_OK):
        raise StorageError(f"required executable is missing or not executable: {path}")
    return path


def run(command: list[str], *, capture: bool = True) -> subprocess.CompletedProcess[str]:
    try:
        return subprocess.run(
            command,
            check=True,
            text=True,
            stdout=subprocess.PIPE if capture else None,
            stderr=subprocess.PIPE if capture else None,
        )
    except subprocess.CalledProcessError as exc:
        detail = (exc.stderr or "").strip()
        raise StorageError(f"command failed ({' '.join(command)}): {detail or exc.returncode}") from exc
    except OSError as exc:
        raise StorageError(f"could not run {' '.join(command)}: {exc}") from exc


def walk_devices(items: list[dict], inherited: dict | None = None) -> list[dict]:
    result: list[dict] = []
    inherited = inherited or {}
    for original in items:
        item = dict(original)
        for key in ("rm", "ro", "tran"):
            if key in {"rm", "ro"}:
                if not int_flag(item.get(key)) and int_flag(inherited.get(key)):
                    item[key] = inherited[key]
            elif item.get(key) in (None, "") and inherited.get(key) not in (None, ""):
                item[key] = inherited[key]
        result.append(item)
        children = item.get("children")
        if isinstance(children, list):
            result.extend(walk_devices(children, {
                "rm": item.get("rm"),
                "ro": item.get("ro"),
                "tran": item.get("tran"),
            }))
    return result


def read_fstab(path: Path) -> tuple[str, list[dict]]:
    if path.is_symlink() or not path.is_file():
        raise StorageError(f"fstab is missing, not a regular file, or a symlink: {path}")
    try:
        raw = path.read_text(encoding="utf-8")
    except OSError as exc:
        raise StorageError(f"cannot read fstab: {exc}") from exc

    entries: list[dict] = []
    for number, line in enumerate(raw.splitlines(), 1):
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        fields = stripped.split()
        if len(fields) < 4:
            continue
        def decode(value: str) -> str:
            return value.replace(r"\040", " ").replace(r"\011", "\t").replace(r"\134", "\\")
        entries.append({
            "line": number,
            "source": decode(fields[0]),
            "target": decode(fields[1]),
            "fstype": decode(fields[2]),
            "options": decode(fields[3]),
        })
    return raw, entries


def encode_fstab_field(value: str) -> str:
    return value.replace("\\", r"\134").replace(" ", r"\040").replace("\t", r"\011")


def safe_mount_label(label: str, uuid: str) -> str:
    readable = re.sub(r"[^A-Za-z0-9._-]+", "-", label).strip(".-_")[:40] or "volume"
    suffix = re.sub(r"[^A-Za-z0-9]", "", uuid).lower()
    return f"{readable}-{suffix}"


def mount_points(device: dict) -> list[str]:
    values = device.get("mountpoints") or []
    if isinstance(values, str):
        values = [values]
    return [str(value) for value in values if value]


def int_flag(value: object) -> bool:
    try:
        return int(value or 0) != 0
    except (TypeError, ValueError):
        return False


def fstab_matches_device(entry: dict, device: dict) -> bool:
    source = entry["source"]
    uuid = str(device.get("uuid") or "")
    partuuid = str(device.get("partuuid") or "")
    label = str(device.get("label") or "")
    path = str(device.get("path") or "")
    source_upper = source.upper()
    return (
        (source_upper.startswith("UUID=") and source[5:].lower() == uuid.lower())
        or (partuuid and source_upper.startswith("PARTUUID=") and source[9:].lower() == partuuid.lower())
        or (label and source == f"LABEL={label}")
        or source == path
        or source.lower() == f"/dev/disk/by-uuid/{uuid}".lower()
        or (partuuid and source.lower() == f"/dev/disk/by-partuuid/{partuuid}".lower())
    )


def target_conflict(entries: list[dict], target: str, device: dict) -> dict | None:
    for entry in entries:
        if entry["target"] == target and not fstab_matches_device(entry, device):
            return entry
    return None


def intended_user_ids(test_mode: bool) -> tuple[int, int] | None:
    if test_mode and os.environ.get("CRONOS_STORAGE_TEST_UID"):
        uid = int(os.environ["CRONOS_STORAGE_TEST_UID"])
        gid = int(os.environ.get("CRONOS_STORAGE_TEST_GID", uid))
        return uid, gid
    raw_uid = os.environ.get("SUDO_UID")
    raw_gid = os.environ.get("SUDO_GID")
    if not raw_uid or not raw_gid:
        return None
    try:
        uid, gid = int(raw_uid), int(raw_gid)
        account = pwd.getpwuid(uid)
        if account.pw_uid != uid or account.pw_gid != gid:
            return None
        return uid, gid
    except (ValueError, KeyError):
        return None


def options_for(filesystem: str, user_ids: tuple[int, int] | None) -> tuple[str, str]:
    fs = filesystem.lower()
    if fs in {"ntfs", "ntfs3", "fuseblk"}:
        fstype = "ntfs3"
    elif fs in {"fat", "msdos"}:
        fstype = "vfat"
    else:
        fstype = fs
    options = ["defaults", "rw", "nofail", "x-systemd.device-timeout=10s"]
    if fs in {"vfat", "fat", "msdos", "exfat", "ntfs", "ntfs3", "fuseblk"}:
        if user_ids is None:
            raise StorageError("a desktop-user UID/GID is required for FAT, exFAT and NTFS mounts")
        uid, gid = user_ids
        options.extend([f"uid={uid}", f"gid={gid}", "umask=022"])
    return fstype, ",".join(options)


def boot_safe_mount_options(options: str) -> str:
    """Ensure managed data mounts are mounted at boot but never block it."""
    values = [
        value for value in options.split(",")
        if value and value not in {"noauto", "x-systemd.automount"}
    ]
    if "nofail" not in values:
        values.append("nofail")
    if not any(value.startswith("x-systemd.device-timeout=") for value in values):
        values.append("x-systemd.device-timeout=10s")
    return ",".join(values)


def is_managed_data_mountpoint(target: str, mount_root: Path) -> bool:
    path = Path(target)
    try:
        relative = path.relative_to(mount_root)
    except ValueError:
        return False
    return path.is_absolute() and ".." not in relative.parts


def inspect_candidates(
    devices_json: dict,
    entries: list[dict],
    mount_root: Path,
    user_ids: tuple[int, int] | None,
) -> tuple[list[dict], list[str], list[dict]]:
    raw_devices = walk_devices(devices_json.get("blockdevices", []))
    seen: dict[str, list[dict]] = {}
    for item in raw_devices:
        uuid = str(item.get("uuid") or "")
        if uuid:
            seen.setdefault(uuid.lower(), []).append(item)

    plans: list[dict] = []
    notes: list[str] = []
    updates: list[dict] = []
    active_mounts: dict[str, str] = {}
    for mounted_device in raw_devices:
        mounted_uuid = str(mounted_device.get("uuid") or "")
        mounted_path = str(mounted_device.get("path") or "")
        for target in mount_points(mounted_device):
            if target:
                active_mounts.setdefault(target, mounted_uuid or mounted_path)

    for item in raw_devices:
        device_type = str(item.get("type") or "").lower()
        if device_type not in {
            "disk", "part", "crypt", "lvm", "mpath",
            "raid0", "raid1", "raid4", "raid5", "raid6", "raid10",
        }:
            continue
        children = item.get("children")
        if device_type == "disk" and isinstance(children, list) and children:
            continue

        filesystem = str(item.get("fstype") or "").lower()
        if not filesystem:
            notes.append(f"SKIP {item.get('path', '?')}: no filesystem metadata; unformatted or unknown volumes are not modified")
            continue
        if filesystem in PSEUDO_OR_NON_DATA or filesystem not in SUPPORTED_FILESYSTEMS:
            notes.append(f"SKIP {item.get('path', '?')}: unsupported/non-data filesystem {filesystem}")
            continue

        uuid = str(item.get("uuid") or "")
        if not UUID_PATTERN.fullmatch(uuid):
            notes.append(f"SKIP {item.get('path', '?')}: no usable filesystem UUID")
            continue
        if len(seen.get(uuid.lower(), [])) != 1:
            notes.append(f"SKIP {item.get('path', '?')}: duplicate filesystem UUID is ambiguous")
            continue
        parttype = str(item.get("parttype") or "").lower()
        if parttype in {EFI_PARTTYPE, SWAP_PARTTYPE, MS_RESERVED_PARTTYPE}:
            notes.append(f"SKIP {item.get('path', '?')}: EFI, swap, or reserved partition")
            continue
        if int_flag(item.get("ro")):
            notes.append(f"SKIP {item.get('path', '?')}: block device is read-only")
            continue
        if int_flag(item.get("rm")) or str(item.get("tran") or "").lower() in {"usb", "firewire"}:
            notes.append(f"SKIP {item.get('path', '?')}: removable device is handled by UDisks2/Thunar")
            continue

        points = mount_points(item)
        if len(points) > 1:
            notes.append(f"SKIP {item.get('path', '?')}: multiple active mountpoints need manual review")
            continue

        existing_mount = points[0] if points else ""
        matching = [entry for entry in entries if fstab_matches_device(entry, item)]
        if matching:
            if len(matching) == 1:
                entry = matching[0]
                if existing_mount and not is_managed_data_mountpoint(existing_mount, mount_root):
                    notes.append(
                        f"KEEP {item.get('path', '?')}: already mounted at {existing_mount}; active mount left untouched"
                    )
                if is_managed_data_mountpoint(entry["target"], mount_root):
                    safe_options = boot_safe_mount_options(entry["options"])
                    if safe_options != entry["options"]:
                        updates.append({
                            "line": entry["line"],
                            "target": entry["target"],
                            "options": safe_options,
                        })
                        notes.append(
                            f"UPDATE {item.get('path', '?')}: existing data-drive entry at {entry['target']} "
                            f"will mount automatically at boot ({safe_options})"
                        )
                    else:
                        notes.append(
                            f"KEEP {item.get('path', '?')}: UUID/PARTUUID/label already configured at "
                            f"{entry['target']} with boot-safe options"
                        )
                else:
                    notes.append(
                        f"KEEP {item.get('path', '?')}: UUID/PARTUUID/label already configured at "
                        f"{entry['target']}"
                    )
            else:
                notes.append(f"SKIP {item.get('path', '?')}: multiple fstab entries refer to this filesystem")
            continue

        if existing_mount and not is_managed_data_mountpoint(existing_mount, mount_root):
            notes.append(f"KEEP {item.get('path', '?')}: already mounted at {existing_mount}")
            continue

        if existing_mount:
            target = existing_mount
        else:
            label = str(item.get("label") or "")
            target = str(mount_root / "cronos" / safe_mount_label(label, uuid))

        conflict = target_conflict(entries, target, item)
        if conflict:
            notes.append(
                f"SKIP {item.get('path', '?')}: target {target} is already assigned to {conflict['source']}"
            )
            continue
        occupied_by = active_mounts.get(target)
        if occupied_by and occupied_by.lower() != uuid.lower() and occupied_by != str(item.get("path") or ""):
            notes.append(
                f"SKIP {item.get('path', '?')}: target {target} is already mounted from {occupied_by}"
            )
            continue

        try:
            fstype, options = options_for(filesystem, user_ids)
        except StorageError as exc:
            notes.append(f"SKIP {item.get('path', '?')}: {exc}")
            continue

        plans.append({
            "path": str(item.get("path") or ""),
            "uuid": uuid,
            "fstype": fstype,
            "target": target,
            "options": options,
            "passno": 2 if filesystem in {"ext2", "ext3", "ext4"} else 0,
            "already_mounted": bool(existing_mount),
        })

    plans.sort(key=lambda item: (item["target"], item["uuid"]))
    updates.sort(key=lambda item: item["line"])
    return plans, notes, updates


def path_is_within(path: Path, parent: Path) -> bool:
    try:
        path.relative_to(parent)
        return True
    except ValueError:
        return False


def validate_mountpoint(target: str, mount_root: Path, *, mounted: bool = False) -> Path:
    path = Path(target)
    if not path.is_absolute() or not path_is_within(path, mount_root):
        raise StorageError(f"refusing mountpoint outside {mount_root}: {target}")
    if "\n" in target or "\r" in target or "\x00" in target:
        raise StorageError(f"refusing mountpoint with unsupported control characters: {target!r}")
    relative = path.relative_to(mount_root)
    if not relative.parts or any(part in {"", ".", ".."} for part in relative.parts):
        raise StorageError(f"refusing unsafe or ambiguous mountpoint: {target}")
    current = mount_root
    if current.is_symlink() or (current.exists() and not current.is_dir()):
        raise StorageError(f"mount root is not a real directory: {current}")
    for part in path.relative_to(mount_root).parts:
        current = current / part
        if current.is_symlink():
            raise StorageError(f"mountpoint path contains a symlink: {current}")
    if path.exists():
        if not path.is_dir():
            raise StorageError(f"mountpoint is not a directory: {path}")
        if not mounted and any(path.iterdir()):
            raise StorageError(f"mountpoint is not empty; refusing to hide existing files: {path}")
    return path


def create_mount_directories(paths: list[Path]) -> list[Path]:
    created: list[Path] = []
    try:
        for path in paths:
            missing: list[Path] = []
            current = path
            while not current.exists():
                missing.append(current)
                current = current.parent
            for directory in reversed(missing):
                if directory.is_symlink() or (directory.exists() and not directory.is_dir()):
                    raise StorageError(f"mountpoint parent is unsafe: {directory}")
                directory.mkdir(mode=0o755)
                # mkdir() permissions are filtered by the installer process umask.
                # These are empty mountpoint placeholders, so keep them traversable.
                os.chmod(directory, 0o755)
                created.append(directory)
        return created
    except Exception:
        for directory in reversed(created):
            try:
                directory.rmdir()
            except OSError:
                pass
        raise


def ensure_cronos_mount_namespace(mount_root: Path) -> bool:
    """Make the Cronos shared mount namespace traversable by desktop users."""
    namespace = mount_root / "cronos"
    try:
        info = namespace.lstat()
    except FileNotFoundError:
        return False
    if not stat.S_ISDIR(info.st_mode):
        raise StorageError(f"Cronos mount namespace is not a real directory: {namespace}")
    if stat.S_IMODE(info.st_mode) == 0o755:
        return False
    # This directory is Cronos' shared mount namespace, not a data-volume root.
    # Correct only its mode; never recurse into or chown mounted user data.
    os.chmod(namespace, 0o755)
    return True


def load_plan(
    lsblk_path: str,
    fstab_path: Path,
    mount_root: Path,
    test_mode: bool,
) -> tuple[str, list[dict], list[str]]:
    output = run([lsblk_path, "--json", "--bytes", "--paths",
                  "--output", "PATH,TYPE,FSTYPE,UUID,PARTUUID,LABEL,RO,RM,TRAN,PARTTYPE,MOUNTPOINTS"]).stdout
    try:
        data = json.loads(output)
    except json.JSONDecodeError as exc:
        raise StorageError(f"lsblk returned invalid JSON: {exc}") from exc
    fstab, entries = read_fstab(fstab_path)
    user_ids = intended_user_ids(test_mode)
    plans, notes, updates = inspect_candidates(data, entries, mount_root, user_ids)
    return fstab, plans, notes, updates


def lock_file(path: Path):
    if path.is_symlink():
        raise StorageError(f"lock path is a symlink: {path}")
    if not path.parent.is_dir() or path.parent.is_symlink():
        raise StorageError(f"lock directory is missing or unsafe: {path.parent}")
    fd = os.open(path, os.O_CREAT | os.O_RDWR | getattr(os, "O_NOFOLLOW", 0), 0o600)
    os.fchmod(fd, 0o600)
    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    return fd


def create_backup(fstab_path: Path, backup_root: Path, test_mode: bool) -> Path:
    current = backup_root
    while current != current.parent:
        if current.is_symlink():
            raise StorageError(f"backup path contains a symlink: {current}")
        current = current.parent
    backup_root.mkdir(parents=True, exist_ok=True, mode=0o700)
    if not backup_root.is_dir():
        raise StorageError(f"backup path is not a directory: {backup_root}")
    if not test_mode and backup_root.stat().st_uid != 0:
        raise StorageError(f"production backup directory is not root-owned: {backup_root}")
    os.chmod(backup_root, 0o700)
    stamp = dt.datetime.now(dt.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    backup = backup_root / f"fstab-before-storage-{stamp}-{os.getpid()}"
    shutil.copy2(fstab_path, backup, follow_symlinks=False)
    os.chmod(backup, 0o600)
    if os.geteuid() == 0:
        os.chown(backup, 0, 0)
    elif not test_mode:
        raise StorageError("root privileges are required to secure the fstab backup")
    return backup


def write_fstab_atomically(
    fstab_path: Path,
    original: str,
    additions: list[dict],
    updates: list[dict],
) -> None:
    st = fstab_path.stat(follow_symlinks=False)
    original_lines = original.splitlines()
    for update in updates:
        line_index = int(update["line"]) - 1
        if line_index < 0 or line_index >= len(original_lines):
            raise StorageError("fstab changed while preparing boot-safe mount options")
        fields = original_lines[line_index].split()
        if len(fields) < 4:
            raise StorageError("an existing fstab entry changed while preparing boot-safe mount options")
        fields[3] = update["options"]
        original_lines[line_index] = " ".join(fields)
    base = "\n".join(original_lines).rstrip("\n")
    lines = [base]
    if base:
        lines.append("")
    lines.extend(
        f"UUID={item['uuid']} {encode_fstab_field(item['target'])} {item['fstype']} "
        f"{item['options']} 0 {item['passno']}"
        for item in additions
    )
    content = "\n".join(lines).rstrip("\n") + "\n"
    fd, temp_name = tempfile.mkstemp(prefix=".fstab.cronos.", dir=str(fstab_path.parent))
    temp = Path(temp_name)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as stream:
            stream.write(content)
            stream.flush()
            os.fsync(stream.fileno())
        os.chmod(temp, stat.S_IMODE(st.st_mode))
        os.chown(temp, st.st_uid, st.st_gid)
        os.replace(temp, fstab_path)
        dir_fd = os.open(fstab_path.parent, os.O_RDONLY | getattr(os, "O_DIRECTORY", 0))
        try:
            os.fsync(dir_fd)
        finally:
            os.close(dir_fd)
    finally:
        if temp.exists():
            temp.unlink()


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Discover fixed local data filesystems and prepare safe UUID-based boot mounts."
    )
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--dry-run", action="store_true", help="read-only preview (default)")
    group.add_argument("--apply", action="store_true", help="write fstab entries after explicit approval")
    parser.add_argument("--yes", action="store_true", help="skip confirmation after prior installer approval")
    args = parser.parse_args()
    if args.yes and not args.apply:
        return fail("--yes is valid only with --apply")

    test_mode = os.environ.get("CRONOS_STORAGE_TEST_MODE") == "1"
    if test_mode and os.geteuid() == 0:
        return fail("isolated test mode must never run as root")
    if args.yes and not test_mode and os.environ.get("CRONOS_INSTALLER_APPROVED") != "1":
        return fail("--yes is reserved for the top-level installer after explicit user approval")
    try:
        fstab_path = Path(setting("FSTAB_PATH", "/etc/fstab", test_mode))
        mount_root = Path(setting("MOUNT_ROOT", "/mnt", test_mode))
        backup_root = Path(setting("BACKUP_ROOT", "/var/lib/cronos/backups", test_mode))
        lock_path = Path(setting("LOCK_PATH", "/run/lock/cronos-storage-mounts.lock", test_mode))
        lsblk_path = command_path("LSBLK", "/usr/bin/lsblk", test_mode)
        findmnt_path = command_path("FINDMNT", "/usr/bin/findmnt", test_mode)
        mount_path = command_path("MOUNT", "/usr/bin/mount", test_mode)
        systemctl_path = command_path("SYSTEMCTL", "/usr/bin/systemctl", test_mode)

        if not fstab_path.is_absolute() or not mount_root.is_absolute():
            raise StorageError("fstab and mount-root paths must be absolute")
        if fstab_path.is_symlink() or not fstab_path.is_file():
            raise StorageError("fstab is missing, not a regular file, or a symlink")
        if mount_root.is_symlink() or (mount_root.exists() and not mount_root.is_dir()):
            raise StorageError(f"mount root is not a real directory: {mount_root}")

        original, plans, notes, updates = load_plan(lsblk_path, fstab_path, mount_root, test_mode)
        say("discovered local filesystems (read-only inventory):")
        for note in notes:
            say(note)
        if not plans and not updates:
            say("no eligible fixed local data filesystem needs a new fstab entry.")

        if plans:
            say("planned UUID-based boot mounts:")
            for item in plans:
                state = "already mounted" if item["already_mounted"] else "mount after fstab update"
                say(
                    f"ADD {item['path']} UUID={item['uuid']} -> {item['target']} "
                    f"({item['fstype']}, {item['options']}; {state})"
                )
        if updates:
            say("planned updates to existing data-drive fstab entries:")
            for item in updates:
                say(f"UPDATE line {item['line']} at {item['target']}: options -> {item['options']}")
        if not args.apply:
            say("DRY RUN: no mountpoints, fstab entries, backups, or mount states were changed.")
            return 0

        if not test_mode and os.geteuid() != 0:
            raise StorageError("--apply must run as root")
        if not test_mode and (not os.environ.get("SUDO_UID") or not os.environ.get("SUDO_GID")):
            raise StorageError("--apply must be invoked through sudo by the intended desktop user")

        if (plans or updates) and not args.yes:
            if not sys.stdin.isatty():
                raise StorageError("--apply requires an interactive confirmation or --yes")
            answer = input("Add these non-destructive UUID-based data mounts? [yes/NO] ")
            if answer != "yes":
                say("cancelled; no changes were made.")
                return 0

        lock_fd = lock_file(lock_path)
        try:
            # Re-read the device inventory and fstab after approval and lock acquisition.
            original, plans, notes, updates = load_plan(lsblk_path, fstab_path, mount_root, test_mode)
            namespace_changed = ensure_cronos_mount_namespace(mount_root)
            if namespace_changed:
                say(f"restored Cronos mount namespace access at {mount_root / 'cronos'} to mode 0755.")
            if not plans and not updates:
                say("the storage plan is already satisfied; no fstab changes were needed.")
                return 0
            validated_paths = [
                validate_mountpoint(item["target"], mount_root, mounted=item["already_mounted"])
                for item in plans
            ]
            created_directories = create_mount_directories(validated_paths)
            try:
                namespace_changed = ensure_cronos_mount_namespace(mount_root)
                if namespace_changed:
                    say(f"restored Cronos mount namespace access at {mount_root / 'cronos'} to mode 0755.")
                backup = create_backup(fstab_path, backup_root, test_mode)
                try:
                    write_fstab_atomically(fstab_path, original, plans, updates)
                    run([systemctl_path, "daemon-reload"])
                except Exception:
                    shutil.copy2(backup, fstab_path)
                    try:
                        run([systemctl_path, "daemon-reload"])
                    except Exception:
                        pass
                    raise
            except Exception:
                for directory in reversed(created_directories):
                    try:
                        directory.rmdir()
                    except OSError:
                        pass
                raise

            say(f"fstab updated atomically; previous file saved at {backup}")
            for item in plans:
                if item["already_mounted"]:
                    say(f"KEEP {item['target']}: the filesystem was already mounted and was not remounted.")
                    continue
                try:
                    run([mount_path, "--target", item["target"]])
                    verified = run([
                        findmnt_path, "--noheadings", "--raw", "--target", item["target"], "--output", "UUID"
                    ]).stdout.strip()
                    if verified.lower() != item["uuid"].lower():
                        raise StorageError(f"mounted UUID did not verify at {item['target']}")
                    say(f"MOUNTED {item['target']} and verified UUID.")
                except StorageError as exc:
                    say(f"WARNING: {item['target']} was recorded with nofail but could not be mounted now: {exc}")
            say("storage setup completed without formatting, repartitioning, relabelling, or changing file contents.")
        finally:
            os.close(lock_fd)
        return 0
    except (StorageError, OSError, ValueError) as exc:
        return fail(str(exc))


if __name__ == "__main__":
    raise SystemExit(main())
