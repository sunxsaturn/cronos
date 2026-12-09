# cronos — Thunar integration

Thunar is the selected graphical file manager. Cronos relies on official Arch packages and native Thunar/Xfconf behavior; it does not create a Thunar fork or a custom archive manager.

## Package set

The package manifest includes Thunar, GVfs, UDisks2, Thunar Volume Manager, Tumbler, thunar-archive-plugin, Xarchiver, zip, unzip, and 7zip. Packages must come from official Arch repositories; AUR helpers are not permitted.

## Preference configurator

scripts/configure-thunar.sh is a user-scoped, dry-run-first helper. It checks that the Thunar Xfconf channel is reachable and limits changes to that channel. Defaults include detailed view, name/size/type/modified columns, alphabetical ascending sorting, folders first, hidden files off, double-click activation, Trash-oriented deletion, and restoring the previous tabs.

Before applying, it backs up the original presence, type, and value of each selected preference under ~/.local/state/cronos/thunar/ with private directory permissions. Failed writes are rolled back in reverse order. Re-running an already-correct configuration creates no redundant backup.

## Archive workflow acceptance

Required graphical context-menu actions are Extract Here, Extract To, and Create Archive. The integration must work with ZIP and 7z without opening a terminal.

Physical-session acceptance remains required:
1. Confirm archive actions appear in Thunar's right-click menu.
2. Extract a ZIP using Extract Here and Extract To.
3. Create a ZIP from a selection and reopen it in Thunar.
4. Repeat extraction and creation with a 7z archive.
5. Confirm conflicts use the normal graphical prompt and originals remain unchanged.
6. Confirm removable storage can be safely ejected from Thunar's sidebar.

The automated test uses a mock Xfconf command. It does not inspect a live context menu, so CI alone does not satisfy graphical acceptance.

## Upstream references

- Thunar preference definitions: https://github.com/xfce-mirror/thunar/blob/master/thunar/thunar-preferences.c
- Thunar documentation: https://docs.xfce.org/xfce/thunar/start
- Arch package: https://archlinux.org/packages/extra/x86_64/thunar-archive-plugin/
- Arch package: https://archlinux.org/packages/extra/x86_64/xarchiver/
