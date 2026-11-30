# Repeat & Crop for Mac: notes for Claude Code

Swift implementation (app + `repeatcrop`/`rnc` CLI in one binary) of the API in the `spec` submodule (`tombigel/repeat-and-crop-spec`). Public, MIT, distributed like ChooseWith (`tombigel/ChooseWith`): `swiftc` via `build.sh`, no Xcode project, Developer ID + notarization, GitHub release + Homebrew cask in `tombigel/homebrew-tap`.

## Rules

- `spec/SPEC.md` is the source of truth. If behaviour must change, change the spec repo first (with fixtures), then bump the submodule here. Never copy code from the web implementation; implement from the spec.
- The core (sizes, layout, marks) must be pure Swift with no AppKit, so the CLI and tests use it directly. Keep it in `Sources/Core/`.
- Every fixture in `spec/fixtures/` must pass: `./Tests/run.sh`. Compare as spec §12 says (0.01 mm tolerance, marks as an unordered set).
- Security (spec §13): treat every input as untrusted, enforce the limits, no network, no scripts from SVG/PDF, project paths can't escape the project folder.
- PDF output must not resample (spec §9): embed JPEG bytes as is, PNG losslessly, place PDF pages as vectors (Core Graphics / PDFKit).
- Commit only when asked; don't touch `tombigel/homebrew-tap` outside `release.sh`.

## Commands

```bash
git submodule update --init      # once
./Tests/run.sh                   # tests (fixtures)
BUILD_ONLY=1 ./build.sh          # build into build/
./build.sh                       # build + install to ~/Applications
./release.sh X.Y.Z --dry-run     # release rehearsal
```

## Status (30 Nov 2026)

- Skeleton only, never compiled yet (written on a machine without swiftc): app shell window, CLI with `--validate`, `--version`, `--help`; `Project` and `Layout` models with validation; tests decode the fixtures; build/release scripts; macOS CI.
- First job: run `./Tests/run.sh` and `BUILD_ONLY=1 ./build.sh`, fix any compile errors, check CI is green.

## Next

1. `Sources/Core/`: resolve sizes (spec §6), layout (§7), marks (§8). Make all fixtures pass, including `expected-marks.json`.
2. CLI grammar (§10): options, `--layout-json`, `--marks-json`, `--save-project`, `--strict`, presets commands; `rnc` alias.
3. PDF rendering (§9) with Core Graphics: vector PDF pages, JPEG passthrough.
4. Artwork loading with the §13 limits.
5. Then the app UI. UX is still to be designed; the HTML prototype (private web repo, `prototype/StepRepeat.html`) shows the current behaviour.
