# Changelog

## Unreleased

- SVG artwork: sized from its root element as the spec defines, drawn into the PDF as vectors; scripts, foreignObject, event handlers and external references are removed first.
- PDF output (`-o`): exact sheet size, JPEG embedded byte for byte, PNG lossless, PDF artwork as vectors, EXIF orientation, `cover` and `contain`, crop marks with optional white outline.
- Layout engine, crop marks and size resolving (spec §6–8), passing every spec fixture.
- `repeatcrop` command line: every layout option, `--layout-json`, `--marks-json`, `--save-project`, `--strict`, and `presets` commands.
- Artwork inspection for JPEG, PNG and PDF, with size limits and safe project paths.
- Project skeleton: app shell, `repeatcrop` CLI with `--validate`, `--version` and `--help`, project and layout models from API v1, tests against the spec fixtures, build and release scripts.
