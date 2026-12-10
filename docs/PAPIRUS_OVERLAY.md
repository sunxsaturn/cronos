# Cronos Papirus-Dark overlay

Cronos keeps the official **Papirus-Dark** icon theme as the source. It does not edit the packaged icon theme, replace application logos, or recolor multicolour artwork.

A small user-owned theme named `Cronos-Papirus-Dark` inherits Papirus-Dark and overrides only two generic Places icons: `folder.svg` and `folder-open.svg`. This gives ordinary folders a restrained accent while preserving application logos and multicolour artwork. DMS's own symbolic shell icons use its native Matugen palette.

## Wallpaper-driven colors

DMS 2.1 runs Matugen templates on wallpaper changes and theme switches. Cronos registers a custom JSON template and a Matugen post-hook in `~/.config/matugen/config.toml`. The rendered primary color is passed to the local overlay generator.

The folder accent is constrained to clear red, green, blue, and purple hue ranges. Yellow, orange, and brown ranges are deliberately excluded. A neutral or nearly-black source color falls back to blue. Saturation and brightness are bounded, and the outline is selected for contrast.

The initial blue fallback is generated only when the overlay does not already exist. Re-running session setup will not replace an existing dynamic accent. Later wallpaper changes regenerate only the two managed folder SVGs; other files in the user-owned overlay are carried forward. The same Matugen post-hook regenerates Cronos's common cursor shapes in both Hyprcursor and XCursor formats and refreshes the separate SDDM accent palette.

## Safety and preservation

- The Papirus overlay and cursor theme live under the invoking user's home directory. The SDDM palette is the only shared file: it contains validated color values only, is written atomically to `/var/tmp/cronos-sddm-palette.json` with mode `0644`, and contains no wallpaper path, account data or credentials.
- The official Papirus-Dark package remains unmodified and is referenced through the theme's `Inherits` list.
- Existing unmarked icon themes, symlinks, hard-linked generated files, and conflicting Matugen template definitions are rejected rather than replaced.
- Existing Matugen configuration is preserved in a private mode-0600 backup before a new template entry is added.
- No service, daemon, privilege escalation, AUR package or additional icon pack is introduced. Cursor generation uses the official Arch packages `hyprcursor`, `librsvg`, `xorg-xcursorgen` and the existing Vimix fallback package.

## Validation

The owner-machine CI tests validate the fallback, dynamic palette path, hue restrictions, preservation of user-added files, external palette rejection, symlink rejection, Matugen config backup, safe conflict handling, idempotent reruns, and DMS session deployment.

Graphical acceptance remains necessary on the target session: verify the icon theme is selected by DMS, GTK and Qt; rotate wallpapers; and confirm only generic folder icons change while application artwork and the upstream Papirus assets remain unchanged.
