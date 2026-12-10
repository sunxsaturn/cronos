# Cronos SDDM greeter

Cronos supplies an original Qt 6 SDDM theme. It uses the installed SDDM components, a dark translucent credential card, a live clock, session and keyboard-layout selectors, and a conservative fallback background. Its accent colors follow Matugen through a persistent non-sensitive palette snapshot; the pre-login cursor remains Vimix at 24 px because the greeter is separate from the desktop user's session. The password is masked. Failed authentication clears the password field.

The theme reads its background from `/var/lib/cronos/sddm/background`. This is a **private, static snapshot**, not a live link to the wallpaper library. When no snapshot exists or the image cannot be loaded, the theme falls back to its bundled dark SVG background.

## Wallpaper-derived accent

The DMS Matugen post-hook atomically refreshes `/var/tmp/cronos-sddm-palette.json` (mode `0644`) with only validated accent, surface, text and outline colors. `/var/tmp` is root-owned and sticky: the desktop user can replace only this file, while the separate SDDM greeter can read it; the snapshot also survives reboot. It contains no account data, credentials, wallpaper path or image data. The QML validates each color before applying it and retains the built-in accessible fallback when the snapshot is missing or malformed. The background image is intentionally different: it remains a private static snapshot refreshed only through the **Refresh Cronos Login Wallpaper** action, not every wallpaper rotation.

## Install the theme

The system installer is `scripts/install-sddm-theme.sh`.

- The default `--dry-run` is read-only.
- `--apply` requires root and exact confirmation `yes`.
- It refuses an existing theme directory, an existing Cronos drop-in, symlinked destination directories, and any existing `Current=` selection in `/etc/sddm.conf` or `/etc/sddm.conf.d/*.conf`.
- It copies only the Cronos theme into `/usr/share/sddm/themes/cronos` and creates `/etc/sddm.conf.d/50-cronos-theme.conf`.
- It never rewrites an existing SDDM configuration or theme. It does not restart SDDM or reboot the computer.

After installation, preview the greeter without logging out:

```bash
sddm-greeter-qt6 --test-mode --theme /usr/share/sddm/themes/cronos
```

The test window is a visual preview only. It does not prove a successful real login; validate the real greeter on the fresh Arch installation before release.

## Refresh the login-screen wallpaper

The DMS application menu includes **Refresh Cronos Login Wallpaper**. It reads the current wallpaper path from the user's DMS session and asks sudo to copy a private snapshot.

The snapshot helper:
- accepts a wallpaper from the user's own home or the approved data SSD only;
- checks the source filesystem's exact UUID with `findmnt`, independent of its current mountpoint;
- requires the selected image to be owned by the invoking user, non-empty, no larger than 100 MiB, and to have matching JPG, JPEG, PNG, WebP, or BMP file contents;
- asks for the explicit confirmation `yes`;
- copies the image into `/var/lib/cronos/sddm/background` as a root-owned, world-readable SDDM asset;
- never moves, deletes, edits, or changes permissions on the source image.

It does not run in the background, and it does not update privileged SDDM assets every time DMS rotates the wallpaper. The user refreshes the snapshot only when they choose to change the login-screen background.

## Automated validation and remaining acceptance

The owner-machine CI workflow tests the theme installer’s read-only behavior, refuses existing configuration, confirms the root-only apply gate, and validates the snapshot helper’s path/UUID/image safeguards. When Qt 6 QML lint tools and SDDM components are present, CI also runs `qmllint`.

Release acceptance still requires opening the greeter in SDDM test mode and completing a real graphical login on the target Arch hardware.
