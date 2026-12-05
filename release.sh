#!/bin/zsh
# Publish a new version of Repeat & Crop.
#
#   ./release.sh 0.2.0             test, build, notarize, verify, tag, release, update the tap
#   ./release.sh 0.2.0 --dry-run   everything up to a verified zip; publishes nothing
#
# Before running: add a "## 0.2.0 — date" section to CHANGELOG.md and commit your
# work. Needs the notarytool keychain profile build.sh uses, and `gh` signed in.
# The first release also adds Casks/repeat-and-crop.rb and a README section to
# tombigel/homebrew-tap; later releases rewrite the cask from packaging/ with the new version and checksum.
set -euo pipefail
cd "${0:A:h}"

VERSION="${1:-}"
DRY_RUN=0
[[ "${2:-}" == "--dry-run" ]] && DRY_RUN=1
REPO=tombigel/RepeatAndCrop
TAP=tombigel/homebrew-tap
CASK=Casks/repeat-and-crop.rb

die() { print -u2 "✗ $*"; exit 1; }

# --- Checks: nothing is changed until all of these pass.
[[ "$VERSION" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]] || die "usage: ./release.sh X.Y.Z [--dry-run]"
[[ "$(git branch --show-current)" == main ]] || die "release from the main branch"
[[ -z "$(git status --porcelain)" ]] || die "commit or stash your changes first"
git fetch -q --tags origin
[[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || die "main isn't in sync with origin/main"
git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null && die "tag v$VERSION already exists"
NOTES=$(awk -v v="$VERSION" '
  $0 ~ "^## " v "( |$)" { on = 1; next }
  on && /^## / { exit }
  on { print }' CHANGELOG.md)
[[ -n "${NOTES//[[:space:]]/}" ]] || die "add a \"## $VERSION\" section to CHANGELOG.md first"
command -v gh >/dev/null || die "install the GitHub CLI (gh)"
git submodule update --init --quiet
./Tests/run.sh || die "tests failed"

# --- Version and build number.
BUILD=$(( $(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" Info.plist) + 1 ))
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $BUILD" Info.plist
print "Version $VERSION (build $BUILD)"

# --- Build, sign, notarize.
NOTARIZE=1 BUILD_ONLY=1 ./build.sh
ZIP="dist/RepeatAndCrop-$VERSION.zip"
[[ -f "$ZIP" ]] || die "build didn't produce $ZIP"

# --- Verify the zip the way someone downloading it would get it.
CHECK=$(mktemp -d)
ditto -x -k "$ZIP" "$CHECK"
APP="$CHECK/RepeatAndCrop.app"
codesign --verify --deep --strict "$APP" || die "signature check failed"
xcrun stapler validate "$APP" >/dev/null || die "notarization ticket missing"
spctl --assess --type execute "$APP" || die "Gatekeeper rejected the app"
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")" == "$VERSION" ]] \
  || die "version in the zip doesn't match"
"$APP/Contents/MacOS/RepeatAndCrop" --version | grep -q "$VERSION" || die "CLI version doesn't match"
# Through a link too, as Homebrew installs repeatcrop and rnc.
ln -s "$APP/Contents/MacOS/RepeatAndCrop" "$CHECK/rnc"
"$CHECK/rnc" --version | grep -q "$VERSION" || die "CLI version through a link doesn't match"
rm -rf "$CHECK"
SHA=$(shasum -a 256 "$ZIP" | cut -d' ' -f1)
print "Verified $ZIP\nSHA-256 $SHA"
# The same file under a second name for the Homebrew cask, so GitHub's download
# counts tell Homebrew installs apart from direct downloads.
BREW_ZIP="dist/RepeatAndCrop-$VERSION-homebrew.zip"
cp "$ZIP" "$BREW_ZIP"

if (( DRY_RUN )); then
  git checkout -- Info.plist
  print "Dry run: nothing published (Info.plist restored)."
  exit 0
fi

# --- Commit, tag, publish the release.
git commit -q -m "Release $VERSION" Info.plist
git tag -a "v$VERSION" -m "Repeat & Crop $VERSION"
git push -q origin main "v$VERSION"
BODY="$NOTES

### Install
\`brew install --cask repeat-and-crop\` (or \`brew upgrade --cask repeat-and-crop\`), or download **RepeatAndCrop-$VERSION.zip** below, unzip, and move **RepeatAndCrop.app** to Applications. Signed with a Developer ID and notarized by Apple. Requires macOS 14 or later.

SHA-256: \`$SHA\` (\`RepeatAndCrop-$VERSION-homebrew.zip\` is the same file, for Homebrew installs.)"
gh release create "v$VERSION" "$ZIP" "$BREW_ZIP" --repo "$REPO" --title "Repeat & Crop $VERSION" --notes "$BODY"

# --- Add or update the Homebrew cask.
TAPDIR=$(mktemp -d)
gh repo clone "$TAP" "$TAPDIR" -- -q
# The cask is always written from the template, so changes to it (caveats, zap) reach the tap.
if [[ -f "$TAPDIR/$CASK" ]]; then
  sed -e "s/__VERSION__/$VERSION/" -e "s/__SHA256__/$SHA/" packaging/repeat-and-crop.rb.template > "$TAPDIR/$CASK"
  MESSAGE="repeat-and-crop $VERSION"
else
  sed -e "s/__VERSION__/$VERSION/" -e "s/__SHA256__/$SHA/" packaging/repeat-and-crop.rb.template > "$TAPDIR/$CASK"
  grep -q "^## Repeat & Crop" "$TAPDIR/README.md" || cat packaging/tap-readme-section.md >> "$TAPDIR/README.md"
  git -C "$TAPDIR" add "$CASK" README.md
  MESSAGE="Add repeat-and-crop $VERSION"
fi
if command -v brew >/dev/null; then
  HOMEBREW_NO_AUTO_UPDATE=1 brew style "$TAPDIR/$CASK" || die "cask style check failed (tap not pushed)"
fi
git -C "$TAPDIR" commit -q -am "$MESSAGE"
git -C "$TAPDIR" push -q
rm -rf "$TAPDIR"

print "Released $VERSION: https://github.com/$REPO/releases/tag/v$VERSION"
print "Homebrew: brew install --cask repeat-and-crop"
