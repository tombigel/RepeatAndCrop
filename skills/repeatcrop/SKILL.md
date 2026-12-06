---
name: repeatcrop
description: Lay out artwork (business cards, stickers, labels, photos, tickets) on printer sheets with bleed and crop marks, and make a print-ready PDF with the repeatcrop command (Repeat & Crop). Use when the user wants copies of an image or PDF on A4/Letter/A3 sheets, an imposition or step-and-repeat sheet, cards to print and cut, or crop marks.
---

# Repeat & Crop (`repeatcrop`)

`repeatcrop` puts copies of artwork on sheets, adds bleed and crop marks, and writes a PDF at the exact sheet size. It never asks questions, opens windows or uses the network. `rnc` is the same command.

If `repeatcrop` isn't on the PATH, tell the user to install it (`brew install --cask tombigel/tap/repeat-and-crop`, macOS 14+) and stop.

If you can't run commands where you are (a chat without a shell), work out the same commands as below and give them to the user to run in Terminal, in the folder with their artwork.

## How to work

1. Check the layout first with `--layout-json` and the same options you'll use for the file (prints JSON, writes nothing). Count sheets and items per sheet and tell the user, for example "10 cards per A4 sheet, 2 sheets".
2. Then write the file with `-o`. If step 1 showed no warnings, add `--strict` so a new one fails the command (exit 1) instead of passing silently. If it showed warnings, decide on them first (below); once they're fine to keep, write the file without `--strict`, since it would only fail on them again.
3. Report what you made: the file, the sheet count and copies per sheet, any warnings, and that the sheet must print at 100% scale.

Exit codes: 0 done, 1 warnings with `--strict`, 2 invalid input. Warnings go to stderr as `warning: CODE (artwork)` and are in the `--layout-json` output. What each means and what to do:

- `load_failed`: a file couldn't be read (missing, or not JPEG/PNG/HEIC/PDF/SVG). Without `--strict` that artwork is left out and the command still succeeds, so always check. Fix the file first.
- `bleed_exceeds_size`: the bleed is as big as the size, so nothing is left to cut; that artwork is left out. Usually the user gave the cut size: add `--bleed-around`.
- `larger_than_printable`: the artwork doesn't fit inside the margins either way round; it is left out. Use a bigger sheet, a smaller `--margin`, or a smaller size.
- `low_dpi`: the image is too small to print sharp at that size. See *Low resolution*.
- `svg_text`: the SVG has live text, drawn with the fonts of the Mac that makes the PDF. It is fine to make the file on the user's own Mac (the PDF then holds the glyphs); mention it, and say that if the SVG goes to another machine to be made, its text should be converted to outlines first.
- `svg_content_removed`: the SVG had content that isn't drawn (scripts, filters, animation, external links or images). Tell the user, and check the result looks right before printing.

## Size and bleed: read this

By default the bleed is **inside** the size: `--size 85x55 --bleed 3` gives cards cut at 79 × 49 mm. When the user gives the finished (cut) size, which is usual ("85 × 55 business cards with 3 mm bleed"), add `--bleed-around`:

```bash
repeatcrop card.png --sheet A4 --size 85x55 --bleed 3 --bleed-around --strict -o cards.pdf
```

Use the default only when they say the file or size already includes the bleed.

## Crop marks: match the cutter

Defaults come from the user's default layout (out of the box: short marks around each item), so say what you want:

- Guillotine or paper cutter: `--marks outer --mark-style edge` (marks in the margin, in line with every cut).
- Cutting by hand with a ruler and knife: `--marks outer --mark-style item` (marks at the corners of every item).
- Add `inner` (`--marks outer,inner`) for small crosses where items meet; `--marks none` for no marks (die-cut stickers, a cutting machine).
- Marks are black; `--mark-color auto` makes each mark black or white against what's under it, `--mark-outline` adds a white outline on busy artwork.

## Several designs

`--copies N` with several files gives N of each, filled in order: one design's sheets, then the next, and a sheet can mix two designs. For double-sided printing (fronts and backs that must line up), run one command per design with the same settings, for example `-o fronts.pdf` and `-o backs.pdf` (and one `--save-project` each), and say so: page N of the backs prints on the back of page N of the fronts. The grid is centered, so it lines up whichever edge the printer flips on; tell the user to check with one test sheet. Separate requests make separate files.

## Low resolution

On `low_dpi`, make the file without `--strict` only if the user is fine with a soft print; otherwise ask for a larger image or a vector PDF/SVG first. Always mention it.

## Common jobs

```bash
# Fill A4 with one design at a fixed size, marks for a guillotine
repeatcrop card.png --sheet A4 --size "Business card" --bleed 3 --bleed-around --marks outer --mark-style edge -o cards.pdf

# A number per sheet, as large as fits (optionally no larger than --max)
repeatcrop photo.jpg --sheet A4 --per-sheet 8 --max 90x60 -o photos.pdf

# Several designs: one of each by default, or N of each
repeatcrop front.pdf back.pdf --size 85x55 --copies 20 -o set.pdf

# Letter, landscape, inches
repeatcrop label.png --sheet "US Letter" --landscape --size 3.5x2in -o labels.pdf

# Images instead of a PDF (one file per sheet)
repeatcrop card.png --size 85x55 --format png --dpi 300 -o sheet.png

# A project the user can open and finish in the Repeat & Crop app (written with the PDF, relative to the current folder)
repeatcrop card.png --size 85x55 --save-project job.repeatcrop -o cards.pdf
```

## Options

- Sheet: `--sheet A4|A3|"US Letter"|210x297`, `--landscape`, `--margin 10`, `--gap 4[,4]` (0 lets items with bleed share one cut), `--no-center`.
- Size: `--size 85x55|"Business card"` or `--per-sheet N [--max WxH]`; `--no-rotate` (otherwise copies turn 90° when more fit, and on a tie match the sheet's shape); `--fit cover|contain` (cover crops to fill, contain shows all with white around); `--turn 90|180|270` turns the artwork itself clockwise first (a sideways photo, landscape art on a portrait card). Artwork whose shape doesn't match its box (a portrait photo on a landscape card) is turned 90° automatically so more of it shows; the layout doesn't change, `--layout-json` marks those items `"autoTurned": true`, and `--no-auto-turn` turns that off (the apps call it **Match artwork orientation**).
- Bleed: `--bleed 3`, `--bleed-around` (add it outside the size), `--bleed-proportional`; `--background '#RRGGBB'|none` fills between items.
- Copies: `--copies auto|fill|N` (auto fills the sheet with one design, or one of each with several; N of each spreads over as many sheets as needed).
- Crop marks: `--marks outer,inner|outer|inner|none` (outer: at the page edges for a guillotine; inner: between items), `--mark-style item|edge`, `--mark-offset 2`, `--mark-length 5`, `--cross-size 6`, `--mark-weight 0.25`, `--mark-color '#000'|auto`, `--mark-outline`.
- Output: `--format pdf|pdf-small|png|jpeg|tiff`, `--dpi 300`, `-o FILE`.
- Projects and checks: `--project job.repeatcrop` (run one saved in the app), `--save-project FILE`, `--layout NAME` (start from a saved layout), `--layout-json`, `--marks-json`, `--strict`, `--validate FILE`.

Lengths are millimeters unless they end in `in`, for every option: `--size 3.5x2in --bleed 0.125in`. Artwork: JPEG, PNG, HEIC/HEIF (iPhone photos), PDF (first page), SVG. List size names with `repeatcrop presets list sheets` or `repeatcrop presets list artwork`, saved layouts with `repeatcrop presets list layouts`. `repeatcrop --help` shows everything.

## Layout JSON

`--layout-json` prints `{"sheets": [{"items": [{"artwork", "x", "y", "w", "h", "bleed", "rotation"}]}], "warnings": [...]}`. Positions are in mm from the sheet's top left; `w`/`h` are the cut size; `rotation` is 0 or 90; `"autoTurned": true` means the artwork is turned inside its box to match its shape. Count `len(sheets)` and `len(items)` per sheet to describe the result, for example:

```bash
repeatcrop card.png --size 85x55 --layout-json | python3 -c 'import json,sys; d=json.load(sys.stdin); print(len(d["sheets"]), "sheets:", [len(s["items"]) for s in d["sheets"]], d["warnings"])'
```

`-o` paths are relative to the current folder; write next to the user's artwork unless they say otherwise.
