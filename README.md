# Repeat & Crop

**Fill a sheet with your artwork, add bleed and crop marks, export a print-ready PDF. Three clicks.**

[Website and docs](https://tombigel.github.io/RepeatAndCrop/) · [Web version](https://tombigel.github.io/repeat-and-crop-web/) (simpler, runs in your browser)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/demo-dark.gif">
  <img src="docs/assets/demo-light.gif" width="760" alt="Three card designs are dropped on an empty A4 sheet and eight cards fill it; bleed is added, crop marks appear at every cut, and the sheet is exported as a PDF.">
</picture>

Repeat & Crop is a small, professional Mac tool for printing cards, stickers, labels and anything else you cut from a sheet. Drop in your artwork, and it lays out as many copies as fit, adds bleed and crop marks, and writes a PDF at the exact sheet size, ready to print and cut on a guillotine.

> **Status:** getting ready for the first release. The app and the `repeatcrop` command line both work end to end.

## Features

- **Space-maximized layout:** fills the sheet, turning artwork 90° when more fit. Set a size, or say "8 per sheet" and it finds the largest size.
- **Several designs on one sheet,** in one shared grid or each at its own size.
- **Bleed done right:** inside the size or added around it.
- **Crop marks:** outside the artwork, crosses on the artwork corners, or both. Your color and weight.
- **Print-ready PDF** at true sheet size, with your images and PDF artwork placed without resampling.
- **Your own presets** for sheets and artwork sizes.
- **Command line** for everything, made for scripts and AI agents too (plain options, JSON output, exit codes): `repeatcrop card.pdf --per-sheet 8 --bleed 3 --marks inner -o sheet.pdf`. A [skill](skills/repeatcrop/SKILL.md) for Claude Code, Codex and other agents teaches it the options: `repeatcrop skill install`, or in Claude Code `/plugin install repeatcrop --marketplace tombigel/RepeatAndCrop` ([more](https://tombigel.github.io/RepeatAndCrop/docs.html#agents)).
- Free, open source, and makes no network connections.

## Install

Coming with the first release:

```bash
brew tap tombigel/tap
brew trust tombigel/tap
brew install --cask repeat-and-crop
```

This installs the app and the `repeatcrop` command line (also `rnc`). Requires macOS 14 or later.

## How it's built

The behavior is defined in a separate, public spec: [tombigel/repeat-and-crop-spec](https://github.com/tombigel/repeat-and-crop-spec). This repository is the Swift implementation (app and CLI in one binary); it shares no code with other implementations, and both are checked against the spec's conformance fixtures. See [DEVELOPMENT.md](DEVELOPMENT.md).

## License

MIT. See [LICENSE](LICENSE). Security: see [SECURITY.md](SECURITY.md).
