# Development

Repeat & Crop for Mac is plain Swift (AppKit and SwiftUI), built with `swiftc` from a shell script. No Xcode project is needed. It implements the API in [tombigel/repeat-and-crop-spec](https://github.com/tombigel/repeat-and-crop-spec), checked out as the `spec` submodule.

Back to the [README](README.md)

## First checkout

```bash
git clone --recurse-submodules https://github.com/tombigel/RepeatAndCrop.git
# or, in an existing clone:
git submodule update --init
```

## Building

```bash
./build.sh                # universal RepeatAndCrop.app, installed to ~/Applications
BUILD_ONLY=1 ./build.sh   # build into build/ only
```

`./repeatcrop` in this repo runs the installed copy's command line.

## Tests

```bash
./Tests/run.sh
```

Runs every conformance fixture in `spec/fixtures` through the app's models. When the layout engine lands, the same runner compares its output with each fixture's expected layout and marks (spec §12). CI runs the tests and an unsigned build on every push and pull request.

## Following the spec

The spec is the source of truth. To pick up a new spec version:

```bash
git -C spec fetch --tags && git -C spec checkout <tag>
git add spec && git commit -m "Spec <tag>"
```

Behavior changes start in the spec repository, never here first.

## Signing, notarizing, releasing

`build.sh` signs with your **Developer ID Application** certificate if it's in the keychain (or set `SIGN_ID`), with the hardened runtime. Without one it signs ad hoc, which only runs on the Mac that built it.

Store notary credentials once (one profile works for every app signed by the same team):

```bash
xcrun notarytool store-credentials OpenWithPopup --apple-id you@example.com --team-id TEAMID
```

`OpenWithPopup` is the default profile name, shared with ChooseWith. To use another, set `NOTARY_PROFILE=name` for `build.sh` and `release.sh`.

Then:

```bash
./release.sh 0.1.0 --dry-run   # everything up to a verified zip; publishes nothing
./release.sh 0.1.0             # test, build, notarize, verify, tag, release, update the tap
```

Add a `## 0.1.0 — date` section to [CHANGELOG.md](CHANGELOG.md) and commit first. The first release adds `Casks/repeat-and-crop.rb` and a README section to [tombigel/homebrew-tap](https://github.com/tombigel/homebrew-tap); later releases bump its version and checksum. Each release uploads the zip twice (`…-homebrew.zip` for the cask) so download counts tell Homebrew installs apart.
