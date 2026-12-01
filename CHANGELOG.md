# Changelog

## Unreleased

- Background colour, a count per artwork and favourite sizes (spec eeb3620): `sheet.background` fills the printable area (Spacing popover, `--background`); `artwork[].copies` gives an artwork its own count (steppers in the artwork list, "Own number of copies" in the inspector); favourite sheet sizes are listed first with a star to mark them, and the current custom size can be saved as a favourite (`presets favourite|unfavourite`).
- Size and count popover (1 Dec 2026): standard controls first (fixed size with presets or number per sheet, copies auto/fill/exact, fit, turn 90°), then a field to type it. On Macs with Apple Intelligence that field is an experimental smart field that reads a sentence about the whole job on the device (Settings can turn it off); a setting changes only when the sentence mentions it.
- The app (1 Dec 2026): a document window per project (`.repeatcrop`, artwork embedded; open, save, autosave, undo). The sheet preview is the rendered PDF; items can be selected with the mouse, keyboard or VoiceOver. An icon bar at the bottom opens Sheet, Size and count, Spacing, Bleed and Crop marks in popovers. "Size and count" reads typed phrases ("85 × 55", "8 per sheet", "40 copies", "fill", preset names) with suggestions. The inspector shows project information, or the selected artwork's own settings. Add artwork by dropping files or with Add; Print and Export PDF in the toolbar; warnings as dismissible notifications and a Messages list. Settings: lengths in mm, in or px (at a chosen dpi). Needs macOS 14.
- SVG checks (1 Dec 2026): 20 MB limit per SVG; internal entities expanded only within the spec's rules (no parameter or external entities, no markup, no loops, at most 1,000,000 characters); `svg_text` and `svg_content_removed` warnings; `low_dpi` for SVG with embedded JPEG/PNG images. Fixed: `cover` and `contain` effective dpi were swapped.
- SVG artwork: sized from its root element as the spec defines, drawn into the PDF as vectors; scripts, foreignObject, event handlers and external references are removed first.
- PDF output (`-o`): exact sheet size, JPEG embedded byte for byte, PNG lossless, PDF artwork as vectors, EXIF orientation, `cover` and `contain`, crop marks with optional white outline.
- Layout engine, crop marks and size resolving (spec §6–8), passing every spec fixture.
- `repeatcrop` command line: every layout option, `--layout-json`, `--marks-json`, `--save-project`, `--strict`, and `presets` commands.
- Artwork inspection for JPEG, PNG and PDF, with size limits and safe project paths.
- Project skeleton: app shell, `repeatcrop` CLI with `--validate`, `--version` and `--help`, project and layout models from API v1, tests against the spec fixtures, build and release scripts.
