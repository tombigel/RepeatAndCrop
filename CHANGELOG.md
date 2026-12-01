# Changelog

## Unreleased

- SVG checks (1 Dec 2026): 20 MB limit per SVG; internal entities expanded only within the spec's rules (no parameter or external entities, no markup, no loops, at most 1,000,000 characters); `svg_text` and `svg_content_removed` warnings; `low_dpi` for SVG with embedded JPEG/PNG images. Fixed: `cover` and `contain` effective dpi were swapped.
- SVG artwork: sized from its root element as the spec defines, drawn into the PDF as vectors; scripts, foreignObject, event handlers and external references are removed first.
- PDF output (`-o`): exact sheet size, JPEG embedded byte for byte, PNG lossless, PDF artwork as vectors, EXIF orientation, `cover` and `contain`, crop marks with optional white outline.
- Layout engine, crop marks and size resolving (spec §6–8), passing every spec fixture.
- `repeatcrop` command line: every layout option, `--layout-json`, `--marks-json`, `--save-project`, `--strict`, and `presets` commands.
- Artwork inspection for JPEG, PNG and PDF, with size limits and safe project paths.
- Project skeleton: app shell, `repeatcrop` CLI with `--validate`, `--version` and `--help`, project and layout models from API v1, tests against the spec fixtures, build and release scripts.
