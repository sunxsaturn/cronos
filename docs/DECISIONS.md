# cronos — Approved user decisions

This file records decisions made in the project quiz and follow-up messages. It is not proof that a feature has been implemented. User decisions are controlling over older draft text where they conflict.

## Foundation and desktop

| Q | Approved decision |
|---:|---|
| 1 | Dux Shell (DMS) as the integrated desktop shell. |
| 2 | Thunar file manager. |
| 3 | Swayimg image viewer. |
| 4 | Hyprshot; region selection every time; save PNG to `~/Pictures/Screenshots/` and copy that same image to clipboard; Super+Print Screen. |
| 5 | Xarchiver with Thunar archive integration; Extract Here, Extract To, Create Archive; ZIP and 7z workflows. |
| 6 | DMS built-in wallpaper manager; local/offline wallpapers, manual selection, configurable rotation, sequential/random modes, persistence and Matugen integration. |
| 7 | Papirus-Dark image icon theme with a safe Matugen-generated user overlay; upstream icon files stay untouched. |
| 8 | JetBrains Mono Nerd Font as the consistent desktop font/glyph set where applications permit it. |
| 9 | One consistent cursor theme across Hyprcursor/XCursor-compatible apps; use the approved Vimix identity if an official package and compatibility check pass. |
| 10 | DMS as the graphical network/Bluetooth interface; avoid duplicate applets/editors by default. |
| 11 | Timeshift for system snapshots; RSYNC on ext4; initial 7 daily, 4 weekly, 3 monthly retention and pre-upgrade snapshot. |
| 12 | Performance-oriented profile; no automatic lock, screen-off, suspend, hibernate, or idle power saving; preserve safety protections. |
| 13 | Automatic update checks and notifications; user authorizes every update; full Arch transactions only; preflight, snapshot, logs and failure notices; no automatic reboot. |
| 14 | Papers as PDF/document viewer. |
| 15 | Personal-file/external-drive backup automation explicitly declined (“Forget backups”). This supersedes the earlier external backup option. |
| 16 | On audio device connect/disconnect, notify and let the user choose; preserve current output until a choice is made. |
| 17 | Manual personal backup choice is superseded by Q15; no personal-file backup workflow. |
| 18 | Balanced futuristic effects: smooth transitions, elegant blur, restrained transparency and subtle animation, with performance preserved. |
| 19 | DMS notifications suppress banners during fullscreen/game use, retain history and support manual DND. |
| 20 | Super+D opens DMS unified search for apps, settings, files/folders and calculator expressions. |
| 21 | Configurable wallpaper rotation with random/sequential options, offline collection and active wallpaper persistence. |
| 22 | Balanced Matugen extraction; automatically refresh supported consumers on wallpaper changes. |
| 23 | Hyprlock is manual-only; current wallpaper, subtle blur, large clock and Matugen accents. No automatic lock. |
| 24 | SDDM password login with wallpaper-based background snapshot. |
| 25 | Conservative firewall: block unsolicited inbound traffic; allow normal outbound/established connections; no unnecessary exposed services. |
| 26 | Fully customizable DMS panel: modules, positions and appearance; DMS only, no parallel Waybar. |
| 27 | Dynamic workspaces; Firefox + Spotify on workspace 1; Steam + Discord on workspace 2. |
| 28 | Dwindle tiling layout. |
| 29 | Smart floating for dialogs, authentication prompts, file pickers and small utilities; normal apps tile. |
| 30 | US International keyboard with dead keys. |
| 31 | Super+Arrow window navigation; keep other confirmed shortcuts. |
| 32 | English UI with Brazilian regional formats and `America/Sao_Paulo` timezone. |
| 33 | Thunar double-click to open, single-click to select. |
| 34 | Removable media automount via UDisks2/GVFS, graphical safe eject, no automatic data modification. |
| 35 | Detect monitor modes; native resolution + highest stable supported refresh rate; never force unsupported modes. |
| 36 | Detect scaling and expose graphical adjustment while retaining native resolution/refresh. |
| 37 | FreeSync/VRR for fullscreen use only when actual hardware/driver support is present. |
| 38 | Dark theme throughout, Matugen accents where supported. |
| 39 | EasyEffects background startup and saved device profiles where supported; PipeWire/WirePlumber only. |
| 40 | Staggered autostart; preserve workspace assignments and prevent duplicate instances. |
| 41 | Persistent DMS clipboard history; privacy controls and manual clear. No duplicate clipboard manager. |
| 42 | Exclude app-marked sensitive clipboard entries where the source app exposes that metadata. |
| 43 | No GameMode or MangoHud; retain only Steam and the required official graphics/audio compatibility stack. This later explicit preference supersedes the earlier GameMode selection. |
| 44 | Compact monitoring for CPU/RAM and GPU when supported; no persistent overlay or unnecessary daemon. |
| 45 | No graphical software store; install selected apps directly. Official Arch first, no AUR. Heroic Games Launcher and Whatsie are the only approved Flathub fallbacks, installed per-user with explicit approval and no automatic Flatpak updates. |
| 46 | Firefox stable with balanced privacy: Standard Enhanced Tracking Protection, sensible defaults and supported HTTPS protections. |
| 47 | DMS unified search across accessible files/system/mounted directories using native providers; avoid unnecessary continuous indexing and never modify files. |

## Kitty and Zsh

| Q | Approved decision |
|---:|---|
| 48 | Kitty appearance customizable; keep Matugen integration and readable text. |
| 49 | Zsh suggestions, syntax highlighting and smarter completion using official packages. |
| 50 | Starship prompt with directory, Git status and command feedback. |
| 51 | Fastfetch at Kitty startup. |
| 52 | Native Kitty tabs and split panes. |
| 53 | Helpful safe aliases and explanations; never silently execute destructive or privileged commands. |
| 54 | Persistent timestamped history, duplicate filtering and privacy safeguards. |
| 55 | Confirm before executing corrected mistyped commands. |
| 56 | Font size adjustable by keyboard and graphical controls. |
| 57 | 100,000-line scrollback. |
| 58 | Standard clipboard shortcuts, mouse selection copying and DMS clipboard history. |
| 59 | Detect URLs; Ctrl+click opens in Firefox. |
| 60 | Notify when a long-running command completes while Kitty is unfocused; no duplicate daemon or unnecessary sounds. |
| 61 | New sessions default to tabs; split panes remain available. |
| 62 | New tabs inherit current directory. |
| 63 | Warn before closing multiple tabs or interrupting running processes. |
| 64 | Normal paste behavior; do not add extra confirmation prompts. |
| 65 | Interactive fzf fuzzy history search. |

## Thunar

| Q | Approved decision |
|---:|---|
| 66 | Hidden files are hidden by default. |
| 67 | Delete to Trash; permanent deletion requires confirmation. |
| 68 | Always ask on name conflicts; offer replace, skip or keep both. |
| 69 | Detailed list view. |
| 70 | Alphabetical sorting; folders first. |
| 71 | Image/video thumbnails with size limits. |
| 72 | Navigate within the same tab; explicitly open new tabs when requested. |
| 73 | Full sidebar: common folders, mounted/removable drives and bookmarks. |
| 74 | Breadcrumbs by default; Ctrl+L for full path entry/copy. |
| 75 | Use configured default app for file types; offer alternatives in context menu. |
| 76 | Detailed operation progress including filename, progress, speed and ETA when available. |
| 77 | Calculate folder sizes only on demand. |
| 78 | “Open Terminal Here” opens Kitty + Zsh/Starship in that folder. |
| 79 | Built-in bulk rename with numbering, date patterns and text replacement; safeguard changes. |
| 80 | Manual bookmarks only; no auto-tracking. |
| 81 | Restore previous tabs on restart. |
| 82 | Move within same drive, copy across drives; keep conflict prompts. |
| 83 | Always show file extensions. |
| 84 | Name, size, type and modified date columns. |
| 85 | Practical, restrained context menu with common operations, archives, terminal and useful app actions. |

## Swayimg

| Q | Approved decision |
|---:|---|
| 86 | Show images at actual/original size (100%) by default, proportional; zoom remains available. |
| 87 | Browse neighboring images in the same folder with arrow keys. |
| 88 | Keyboard and mouse-wheel zoom with reset. |
| 89 | Matugen dark background where supported; never recolor image pixels. |
| 90 | Temporary rotation only. Rotate for viewing; never modify original image files without explicit user approval. |
| 91 | Configurable slideshow with sequential and random modes. |
| 92 | Toggleable overlay showing filename, resolution, format and file size. |
| 93 | Loop to the first image when the slideshow reaches the end. |
| 94 | Fullscreen by default. |
| 95 | Fullscreen on the monitor where Swayimg was launched. |

## Papers

| Q | Approved decision |
|---:|---|
| 96 | Continuous scrolling by default. |
| 97 | Highlighting, text notes and freehand annotations; annotated result saved in PDF form. Preserve the source by using a new copy by default; never silently overwrite. |
| 98 | Toggleable sidebar with thumbnails, outline and bookmarks. |
| 99 | Advanced in-document search with highlighted matches, result count and navigation. |
| 100 | Restore last page and zoom level per document where supported. |
| 101 | Multiple PDFs should use tabs; use native Papers tabs if available, otherwise Hyprland tabbed window grouping as a fallback. |
| 102 | Full print controls: ranges, orientation, paper size, color, duplex and preview where supported. |
| 103 | Fit Width as the first-open zoom. |
| 104 | Text selection, copy, select-all, context menu and supported selected-text actions. |
| 105 | On-demand local OCR; produce a separate searchable copy and preserve the scanned original. No AUR. |
| 106 | External links in PDFs open directly in Firefox. |

### Unanswered

- Q107 (password-protected PDF password remembering) was not answered because the quiz was stopped. Preserve Papers' upstream safe defaults. Do not enable password caching or alter keyring behavior without explicit approval.

## Supersession rules

- The explicit “Forget backups” instruction (Q15) cancels personal-file and external-drive backup automation from earlier options. It does **not** remove system snapshots or installer configuration rollback safeguards.
- Later explicit preferences supersede earlier quiz selections where they conflict (including the gaming stack and desktop behavior).
- Quiz selections describe requested behavior, not verified implementation. Test before marking complete.
