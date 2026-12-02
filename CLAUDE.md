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

## Status (2 Dec 2026)

- Compiles on Swift 6.4; CI (macos-latest) green.
- `Sources/Core/`: `Resolver` (§6), `LayoutEngine` (§7, incl. `manual`), `MarksEngine` (§8). All 8 fixtures pass, marks included. Effective dpi per the corrected §6 (raster `cover` → min, `contain` → max; SVG with `imageDpi` → `imageDpi / k`); `ArtworkInfo.warnings` are copied into the layout for artwork that is not skipped. Cross-checked against the web core on 10 extra variants: identical output.
- `Sources/IO/`: `Inspector` (§5 inspect: JPEG/PNG via ImageIO headers, PDF page size via Core Graphics, SVG via `SVG.swift`; sniffs bytes, enforces §13 limits), `SVG` (20 MB limit; `SVGEntities` checks the §9 step 1 entity rules on the raw bytes first, since libxml2's own limits differ, then XMLDocument with external entities off expands internal ones; natural size per §9; step 8 checks before sanitising: `svg_text`, `svg_content_removed`, `imageDpi` from embedded JPEG/PNG via ImageIO and the transform determinants; removes script/foreignObject/on…/external hrefs, rewrites the root to px + viewBox; passes every case in `spec/fixtures/svg-natural-size.json` and `svg-checks.json`), `ArtworkLoader` (project-relative paths that can't escape the folder, embedded base64).
- `Sources/Presets/`: built-ins (tested against `spec/presets/builtin.json`), user store at `~/Library/Application Support/RepeatAndCrop/presets.json` (`REPEATCROP_PRESETS` overrides it, used by the tests).
- `Sources/Render/PDFRenderer.swift`: §9 with Core Graphics, plus AppKit's `NSImage` for SVG (CoreSVG draws vector paths, fonts and gradients into the PDF context; it was checked to fetch nothing). JPEG via `CGImage(jpegDataProviderSource:)` is embedded byte for byte (tested), PNG via the PNG provider (lossless), PDF pages drawn as vectors (CropBox, /Rotate), EXIF orientation applied, contain fills white, marks with butt caps and outline.
- `Sources/CLI.swift`: the full §10 grammar, `-o` writes the PDF. `./Tests/run.sh` runs every fixture through the CLI binary with generated PNG/PDF/SVG artwork, plus option, save-project, presets and PDF checks (366 checks, incl. SVG: vectors only, placement sampled from the rasterised PDF, sanitising).
- The app (`Sources/App/`): SwiftUI `DocumentGroup` started from `main.swift` (the same binary is the CLI). `ProjectDocument` (FileDocument: project JSON with embedded artwork, extension `.repeatcrop`, UTType `com.tombigel.repeatcrop.project`), `Workspace` (per-window caches, preview PDF, selection, messages), `SheetView` (draws the rendered PDF page, one accessible button per item), `BottomBar` (icon bar + popovers), `InspectorView` (project info / selected artwork), `SizePopover` (standard controls, then the typed field), `SizePhrase` (the typed field's fixed parser, tested), `SmartField` (experimental: Foundation Models `@Generable` on macOS 26, gated by `#if canImport` and availability; `JobRequest.grounded` drops values the sentence doesn't mention; tested), `Units` (mm/in/px display, tested), `SheetMenu` (mock artboard 3), `Settings` (General, New projects, Crop marks, Sizes; `AppDefaults` for new projects), `EdgeColor` (automatic background), `Sources/IO/Package.swift` (ZIP reader/writer for §4 packages, CRC-32, Compression framework for deflate). Menus: File (New Tab ⌘T, Open in New Tab ⌥⌘O via `TabRequest`, Add Artwork, Export, Print), View (inspector, artwork list, units, zoom), Layout (popovers ⌘1–⌘4, common switches), Help (`Help.swift`, a window of short topics). `OutputFormat` (Render) does §9.1 for Export and the CLI. Page groups (§7.6): `LayoutEngine.layoutGroups`; the app's bar and inspector edit the shown sheet's group through `Project.editing(group:)`/`apply(_:group:)`; Sheet menu ▸ Pages and Layout ▸ Pages choose one layout, another size, or each artwork on its own pages (`ArtworkShape.swift`). Artwork check (`Sources/Render/ArtworkCheck.swift`, spec §13 "Bound the cost of drawing"): every artwork is read and test-drawn in a helper process (this binary with the hidden `--check-artwork <page>`, artwork on stdin, framed reply on stdout) inside `sandbox-exec` (no network, no file writes, no other programs; skipped when sandbox-exec can't run, e.g. inside another sandbox), with a 20 s / 3 GB budget watched by the parent (`proc_pid_rusage`), RLIMIT_CPU in the helper, a 3 s budget for one drawing at preview size, and for PDFs a CGPDFScanner count of operators with forms counted per use (≤ 10 M, forms nested ≤ 32, image pixels ≤ 2 G). It returns the inspect result, a 1600 px preview copy, and for SVG a one-page PDF drawn once, which Print/Export place instead of the SVG (the app never runs CoreSVG or inspects untrusted files on its main thread). `Workspace.check/info/sources/previewSources/sampleSources` use it; refused artwork is `load_failed` ("too complex to draw"); Print and Export wait for checks (`whenChecked`). Env for tests: `REPEATCROP_CHECK_SECONDS`, `REPEATCROP_CHECK_MB`, `REPEATCROP_CHECK_DRAW_MS`. The CLI still draws directly (the user runs it on their own files and can stop it). Screenshot hooks: `REPEATCROP_OPEN_POPOVER=size|sheet|spacing|marks`, `REPEATCROP_ZOOM=2`, then `screencapture -l` on the window. Minimum macOS 14 (`.inspector`, Observation). UX direction and mock: the product spec doc's "UX direction" tab and the Design canvas "Repeat & Crop — Mac app mock".

## Next

1. UX review with the user (features done: everything in the UX direction tab).
2. App polish: the temporary unit-switch key, dark-mode and VoiceOver passes on every screen.
3. A `render` fixture in the spec (PDF structure), then a check against it here.
