# Changelog

## Unreleased

- About now has an Acknowledgements link to the docs page's Acknowledgements, which now also carries the full license texts of the web app's open-source packages.
- Accessibility: VoiceOver now names the two color wells "Background color" and "Mark color" (both were just "Color"); the Experimental flask uses the system purple, which adapts to dark mode and Increase Contrast.
- Website: buttons with white text keep 4.5:1 contrast in light and dark mode, links inside text are underlined, wide tables scroll inside the page at 320 px, boxes that scroll sideways take keyboard focus, Copy announces "Copied" to screen readers, and the home page's headings are in order. The accessibility statement was updated.

## 1.1.0 — 7 Dec 2026

- Match artwork orientation (spec `autoTurn`, on by default): artwork whose shape doesn't match its box, like a portrait photo in a landscape box, is turned 90° inside the box so more of it shows. The layout doesn't change, and artwork you turned yourself stays as you turned it. Switch it off with Match artwork orientation in the Size and copies popover or Layout ▸ Match Artwork Orientation (saved with the project and in layouts), or `--no-auto-turn` on the command line. The inspector notes when an artwork is turned this way. Effective dpi, Cover/Contain, the preview, automatic mark colors and the smaller PDF use the turned size; `--layout-json` marks such items with `"autoTurned": true`.

## 1.0.2 — 5 Dec 2026

- The website moved to crop.tombigel.com: the app's Help and About links, Settings ▸ Command Line & Agents, `repeatcrop --help` and the Homebrew install note point there.

## 1.0.1 — 5 Dec 2026

- `repeatcrop --version` showed "dev" when run through a link, as Homebrew installs `repeatcrop` and `rnc`; it now finds the app through the link. The release checks the version through a link too.

## 1.0.0 — 5 Dec 2026

- New project splash: the empty sheet shows the app icon, name and tagline above "Drop artwork here".
- Describe the job (Size popover): a label row above a full-width field; "Experimental" is a purple flask (here and in Settings) whose tip shows on hover or click; (i) opens a note with Open Settings…, quickly on hover or on click. The Settings toggle reads "Enable Apple Intelligence integration".
- Settings by topic: General has Units, Artwork (match background, the low-resolution warning, now with help text) and Project window (layout bar, Apple Intelligence); Sync is now Sync & Backup and Terminal is Command Line & Agents.
- Turn an artwork (spec `artwork[].turn`): the inspector's Turn arrows turn a design 90° at a time, before it's fit to its size, for a sideways photo or landscape art on a portrait card. Effective dpi, Cover/Contain, the thumbnails, "Artwork's shape" and the smaller PDF use the turned size. CLI `--turn 0|90|180|270` (every artwork), saved with `--save-project`.
- Turn 90° when more fit: when both ways fit the same number, copies take the sheet's shape (portrait on portrait, landscape on landscape) instead of never turning (spec §7.1).
- HEIC/HEIF artwork (iPhone photos): told apart by its first bytes (spec §5 *Artwork formats*), its primary image used, drawn upright; the PDF holds it decoded and lossless (PDF can't hold HEIC as is, so the PDF is larger than the photo), and the smaller PDF always replaces it with a scaled JPEG. The app's preview uses a JPEG/PNG copy made in the artwork check. Open panels, the drop zone and messages list HEIC.
- Settings ▸ Command Line & Agents: shows whether `repeatcrop` runs this app and adds `repeatcrop` and `rnc` to the PATH when missing (a writable PATH folder, else /usr/local/bin with the administrator password); installs, updates and removes the agent skill for Claude Code and for Codex and other agents, and notes when it is also installed as a Claude Code plugin.
- Agent skill for Claude Code, Codex and other agents: `repeatcrop skill install` adds the skill that matches this version (`--claude`, `--codex`, `--project`; `repeatcrop skill` prints it, `skill uninstall` removes it); in Claude Code it also installs as a plugin (`/plugin install repeatcrop --marketplace tombigel/RepeatAndCrop`). Help ▸ Use with AI Agents… opens the setup; Homebrew mentions it after installing.
- Project packages (spec 7e36921): `.repeatcrop` files are ZIP packages with `project.json` and the artwork under `artwork/` (stored as is). The app saves packages; each artwork is kept in the project or linked to a file in the project's folder (inspector: "Link to the File Instead…" / "Keep a Copy in the Project"). Every reading rule of §4 is checked; all of `spec/packages` opens or is refused as listed. The CLI reads packages with `--project` and writes one with `--save-project FILE.repeatcrop`.
- Automatic mark color (`marks.color` = `auto`, `--mark-color auto`): each mark is black or white by the luminance under it; the outline takes the other color. Toggle in the Crop marks popover and in Settings.
- UX pass (1 Dec 2026): the Sheet menu follows the mock (orientation, favorites with stars, your sizes, All sizes one level down, custom size, Edit sizes); popovers and notifications are opaque; every number field has a stepper and steps with ↑ ↓ (⇧ for 10); the toolbar shows text (Artwork N, Print, a prominent Export PDF); Settings has General, New projects, Crop marks and Sizes (manage favorites, hide, add, delete, import, export); View ▸ Switch Units (⌃⌘U). New projects start from your defaults: sheet from the region, 3 mm bleed around, guillotine marks.
- Drag an item, or move it with the arrow keys or VoiceOver actions, to pin the layout where you put it (the spec's `manual`); "Back to automatic" returns to auto layout.
- Automatic background: when every artwork has one solid edge color, the background takes it, with a notification and "Remove background" (Settings can turn this off). "Warn below" sets the low-dpi threshold.
- Background color, a count per artwork and favorite sizes (spec eeb3620): `sheet.background` fills the printable area (Spacing popover, `--background`); `artwork[].copies` gives an artwork its own count (steppers in the artwork list, "Own number of copies" in the inspector); favorite sheet sizes are listed first with a star to mark them, and the current custom size can be saved as a favorite (`presets favorite|unfavorite`).
- Size and count popover (1 Dec 2026): standard controls first (fixed size with presets or number per sheet, copies auto/fill/exact, fit, turn 90°), then a field to type it. On Macs with Apple Intelligence that field is an experimental smart field that reads a sentence about the whole job on the device (Settings can turn it off); a setting changes only when the sentence mentions it.
- The app (1 Dec 2026): a document window per project (`.repeatcrop`, artwork embedded; open, save, autosave, undo). The sheet preview is the rendered PDF; items can be selected with the mouse, keyboard or VoiceOver. An icon bar at the bottom opens Sheet, Size and count, Spacing, Bleed and Crop marks in popovers. "Size and count" reads typed phrases ("85 × 55", "8 per sheet", "40 copies", "fill", preset names) with suggestions. The inspector shows project information, or the selected artwork's own settings. Add artwork by dropping files or with Add; Print and Export PDF in the toolbar; warnings as dismissible notifications and a Messages list. Settings: lengths in mm, in or px (at a chosen dpi). Needs macOS 14.
- SVG checks (1 Dec 2026): 20 MB limit per SVG; internal entities expanded only within the spec's rules (no parameter or external entities, no markup, no loops, at most 1,000,000 characters); `svg_text` and `svg_content_removed` warnings; `low_dpi` for SVG with embedded JPEG/PNG images. Fixed: `cover` and `contain` effective dpi were swapped.
- SVG artwork: sized from its root element as the spec defines, drawn into the PDF as vectors; scripts, foreignObject, event handlers and external references are removed first.
- PDF output (`-o`): exact sheet size, JPEG embedded byte for byte, PNG lossless, PDF artwork as vectors, EXIF orientation, `cover` and `contain`, crop marks with optional white outline.
- Layout engine, crop marks and size resolving (spec §6–8), passing every spec fixture.
- `repeatcrop` command line: every layout option, `--layout-json`, `--marks-json`, `--save-project`, `--strict`, and `presets` commands.
- Artwork inspection for JPEG, PNG and PDF, with size limits and safe project paths.
- Project skeleton: app shell, `repeatcrop` CLI with `--validate`, `--version` and `--help`, project and layout models from API v1, tests against the spec fixtures, build and release scripts.
