# cronos — Compatibility notes

Research snapshot: 2026-12-09. These notes are evidence for planning, not proof of a working installation. Re-check upstream documentation and live Arch package metadata before every release.

## Dux Shell (DMS)

- The official Arch Extra package is `dux-shell` 2.1.2-1 in the 2026-12-09 research snapshot. It is the stable package; do not use DMS development builds from the AUR. The package has hard dependencies on `accountsservice` and `quickshell`; Matugen and NetworkManager are optional integrations. [Arch package metadata](https://archlinux.org/packages/extra/x86_64/dux-shell/) · [DMS installation guide](https://duxlabs.dev/docs/dms/installation/)
- The DMS 2.1 documentation lists its launcher, system tray, grouped notifications, NetworkManager/iwd networking, BlueZ Bluetooth, PipeWire audio, idle/power controls, lock screen, wallpaper manager, clipboard history, MPRIS media controls, theming, and multi-monitor support. Use these native features where validated; do not add Waybar, Fuzzel, SwayNC, or a second clipboard manager. [DMS 2.1 overview](https://duxlabs.dev/docs/dms/overview)
- DMS 2.1 supports clipboard history persistence, manual clearing, configurable history size and retention, and a CLI to inspect or change those settings. The documented default keeps history persistent, with 100 entries, a 10 MiB per-entry limit, no automatic age clearing, and no clearing at startup. The 2.1 CLI exposes `dms cl clear` and `dms cl config set`. However, the reviewed 2.1 clipboard documentation does not establish reliable exclusion of sensitive entries marked by every originating application; do not claim that privacy feature is complete until tested. [DMS 2.1 clipboard documentation](https://duxlabs.dev/docs/dms/cli-clipboard)
- DMS 2.1 release notes confirm clock-widget actions, bar-widget overflow priorities, notification-center button customization, and a widget editor. The exact requested module ordering, positioning, and appearance controls still need hands-on validation against the installed 2.1.2 package before acceptance. Do not copy 2.2-only IPC or settings instructions into the 2.1 configuration. [DMS 2.1 release notes](https://duxlabs.dev/blog/v2-1-release)
- DMS provides idle and power management as well as a lock screen. cronos must explicitly keep idle-triggered blanking, automatic lock, suspend, and hibernation disabled while retaining manual locking. This needs runtime verification in DMS Settings and system policy; merely omitting Hypridle/Swayidle is not sufficient evidence.

## Wallpaper-derived application theming

- DMS 2.1 is the single owner of the Matugen workflow. Its native theme generation refreshes supported application themes on wallpaper changes and theme switches; cronos must not add a second wallpaper/color daemon. DMS exposes source-color selection in Settings → Theme & Colors. [DMS application theming](https://duxlabs.dev/docs/dms/application-themes)
- DMS documents a native Kitty theme integration. Its generated `dank-theme.conf` and `dank-tabs.conf` should be included after cronos's dark fallback. `dynamic_background_opacity yes` allows opacity updates to affect already-open Kitty windows. [DMS Kitty integration](https://duxlabs.dev/docs/dms/application-themes#kitty)
- Starship uses terminal ANSI color names rather than fixed RGB values. This makes prompt accents follow the live DMS/Matugen Kitty palette without another theme generator.
- Arch Extra provides `adw-gtk-theme`; DMS can copy and patch its own theme copy with generated wallpaper colors, preserving the upstream package. GTK defaults select `adw-gtk3-dark` and `Papirus-Dark`. [Arch package metadata](https://archlinux.org/packages/extra/any/adw-gtk-theme/) · [DMS GTK theming](https://duxlabs.dev/docs/dms/application-themes#gtk-applications)
- The user environment defaults use Qt's GTK3 platform theme bridge and DMS's `QS_ICON_THEME=Papirus-Dark` override. DMS documents that its icon selection updates the supported GTK/Qt theme settings. [DMS icon theming](https://duxlabs.dev/docs/dms/icon-theming)
- The repository deployer skips non-empty user files, so existing GTK/environment settings remain untouched. A fresh install receives these defaults; DMS Settings remains the graphical control surface.
- This is configuration-level integration, not proof that every GTK, Qt, Electron, Flatpak or XWayland application renders identically. Validate actual applications and wallpaper changes in the running physical session before release.

## Cursor theme

- Arch Extra provides `vimix-cursors` as an XCursor theme and `hyprcursor` as the Hyprcursor format/runtime. The Vimix package itself is XCursor-only; it does not supply a matching Hyprcursor theme. [Vimix package](https://archlinux.org/packages/extra/any/vimix-cursors/) · [Hyprcursor package](https://archlinux.org/packages/extra/x86_64/hyprcursor/)
- Hyprland documents that it falls back to XCursor when no Hyprcursor theme is installed. GTK applications may also use the XCursor fallback even when other applications support server-side Hyprcursor; GTK's cursor theme can be set through GSettings. Flatpak applications may need read-only access to the relevant icon/theme directories. [Hyprcursor user guide](https://wiki.hypr.land/hypr-ecosystem/user/hyprcursor/)
- Cronos builds a small user-owned `Cronos-Dynamic-Cursor` theme from the same validated Matugen palette used for the Papirus folder accent. It compiles common cursor shapes into native Hyprcursor assets with `hyprcursor-util` and parallel XCursor assets with `librsvg`/`xcursorgen`; both use 24 px nominal sizing and are selected with `HYPRCURSOR_THEME`/`XCURSOR_THEME`. The generated theme inherits official `Vimix-cursors` for shapes Cronos does not provide. This avoids selecting mismatched independent themes while retaining broad fallback coverage.
- The cursor generator refuses unmanaged themes, symlinked or hard-linked managed content, untrusted palette paths and unsafe output locations; it stages generated assets before swapping them into place. Its unit tests use isolated tool stubs when the real compiler tools are not present; physical graphical validation of cursor appearance remains an acceptance gate. [Hyprcursor theme format](https://github.com/hyprwm/hyprcursor/blob/main/docs/MAKING_THEMES.md) · [Hyprcursor utility](https://github.com/hyprwm/hyprcursor/blob/main/hyprcursor-util/README.md)
- GTK, Qt, Electron/Chromium, Steam/XWayland and Flatpak apps still need runtime checks after the fresh installation. Flatpak sandbox access to the user-owned cursor theme may require supported read-only XDG theme access; do not weaken sandboxing globally to force propagation. Do not mark cross-toolkit consistency complete based only on environment variables.

## Swayimg

- Upstream describes Swayimg as a lightweight Wayland image viewer optimized for Sway/Hyprland and documents viewer, gallery, and slideshow modes. [Usage](https://github.com/artemsen/swayimg/blob/master/USAGE.md)
- Current upstream configuration bindings document random image-list ordering, slideshow timeout, and loop behavior. The fixed scale choices include real size (100%) and fit modes. [Configuration](https://github.com/artemsen/swayimg/blob/master/CONFIG.md)
- Documented keyboard controls include next/previous image, zoom, reset scale/position, fullscreen, info overlay, and temporary rotation; mouse controls include Ctrl+scroll zoom. [Usage](https://github.com/artemsen/swayimg/blob/master/USAGE.md)
- This is a good fit for Q86–94. Validate monitor placement through Hyprland at runtime for Q95. Do not assume a current upstream Lua binding exists in an older packaged version; gate configuration on the installed version and keep the user out of Lua.

## Papers

- Papers is in Arch Extra. [Arch package](https://archlinux.org/packages/extra/x86_64/papers/)
- Official help documents PDF annotations, thumbnails/outline/annotations/bookmarks in the side pane, search, printing, and saving annotated PDFs with **Save As**. It documents annotations only for PDF files and saving a new copy. [Annotations](https://help.gnome.org/papers/annotations.html) · [Save a copy](https://help.gnome.org/papers/annotations-save.html)
- The official opening guide says opening another file from an existing Papers window can open a new window. Do not claim native tabs without testing; use Hyprland tabbed window grouping as the user-facing fallback if reliable. [Open a document](https://help.gnome.org/papers/opening.html)
- Papers is a document viewer, not a general PDF content editor. The Q97 decision should be implemented as annotations saved to a new PDF copy, never silently overwriting the source.
- OCRmyPDF's official installation guide states that its Arch package is AUR-only, so cronos excludes it. [OCRmyPDF installation](https://ocrmypdf.readthedocs.io/en/latest/installation.html)
- The approved local alternative is gImageReader GTK with Tesseract. gImageReader accepts PDF documents, recognizes with the hOCR/PDF mode, and can export a **PDF with invisible text overlay** that retains the original page image as the visible background while adding selectable text. [gImageReader manual](https://github.com/manisandro/gImageReader/blob/master/data/manual.html.in)
- The required packages are `gimagereader-gtk`, `tesseract`, `tesseract-data-por`, and `tesseract-data-eng`, all from Arch Extra. The gImageReader project lists the GTK frontend in Arch Extra; language packs are separate Arch packages. [gImageReader package list](https://github.com/manisandro/gImageReader) · [Arch Tesseract language data](https://archlinux.org/groups/x86_64/tesseract-data/)
- The exact user workflow is documented in [OCR.md](OCR.md). It is on demand, saves a distinct output PDF, and never modifies the source. Package availability and static policy are covered by CI; the real gImageReader export and Papers search/selection still require graphical acceptance testing before Q105 can be marked complete.

## Gaming

- Steam on the supported AMD desktop requires 32-bit graphics and audio compatibility from the official multilib repository: `lib32-mesa`, `lib32-vulkan-radeon`, `lib32-libpulse`, and `lib32-alsa-plugins`. The 64-bit AMD stack uses `mesa` and the hardware-conditional `vulkan-radeon`. Do not enable AUR or third-party repositories to satisfy these dependencies.
- `lib32-pipewire` remains optional and is not installed unless an application integration specifically requires it.

- GameMode and MangoHud are excluded from Cronos. The gaming package set contains Steam and only the required official 32-bit graphics/audio compatibility components.

## Package-source rule

The package list is not frozen here. Query the live Arch repository database at implementation time. Do not use AUR metadata as evidence that a package is allowed. If a required feature has no suitable official package, report the gap and assess a Flatpak or upstream-supported non-AUR alternative before deciding.
