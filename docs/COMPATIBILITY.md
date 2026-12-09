# cronos — Compatibility notes

Research snapshot: 2026-12-09. These notes are evidence for planning, not proof of a working installation. Re-check upstream documentation and live Arch package metadata before every release.

## Dux Shell

- Arch lists `dux-shell` in Extra. The package description identifies it as a Quickshell-based Material 3 desktop shell; Matugen and NetworkManager appear as optional dependencies. [Arch package](https://archlinux.org/packages/extra/x86_64/dux-shell/)
- Dux documentation says the stable Arch package is installed with pacman and pairs with the official Hyprland package. Do not use its AUR development builds. [Dux installation](https://duxlabs.dev/docs/dms/installation/)
- Validate each desired panel, clipboard, notification, wallpaper, network, Bluetooth, and settings feature against the exact stable version installed. Do not infer support from a different distribution's package.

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
- OCRmyPDF's official installation guide states that the Arch package is AUR-only. It is therefore disallowed. [OCRmyPDF installation](https://ocrmypdf.readthedocs.io/en/latest/installation.html)
- Arch Extra contains gImageReader GTK/Qt frontends to Tesseract. Investigate a tested local workflow using the GTK frontend and the needed language data; do not mark Q105 complete until it demonstrably creates a searchable PDF copy without changing the source. [Arch gImageReader packages](https://archlinux.org/packages/extra/x86_64/gimagereader-gtk/) · [Tesseract language data](https://archlinux.org/groups/x86_64/tesseract-data/)

## Gaming

- Arch Extra currently lists GameMode. It can be used for supported games as a temporary game-scoped optimization; no permanent overlay is required. [Arch package](https://archlinux.org/packages/extra/x86_64/gamemode/) · [ArchWiki](https://wiki.archlinux.org/title/Gamemode)
- MangoHud remains excluded. Verify 32-bit support and package-source compliance for relevant games before enabling GameMode.

## Package-source rule

The package list is not frozen here. Query the live Arch repository database at implementation time. Do not use AUR metadata as evidence that a package is allowed. If a required feature has no suitable official package, report the gap and assess a Flatpak or upstream-supported non-AUR alternative before deciding.
