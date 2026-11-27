#!/bin/bash
# Builds a ClipSlots release: dist/ClipSlots-<version>.dmg and dist/ClipSlots-<version>.zip
#
#   scripts/release.sh          Developer ID signed + notarized + stapled (for distribution)
#   scripts/release.sh --dev    Signed with your development certificate, not notarized
#                               (for testing the DMG on this Mac only)
#
# One-time setup for a distribution build:
#   1. A "Developer ID Application" certificate in your login keychain
#      (Xcode → Settings → Accounts → Manage Certificates → + → Developer ID Application).
#   2. Notary credentials saved in the keychain under the profile name "ClipSlots":
#        xcrun notarytool store-credentials ClipSlots \
#          --apple-id <your Apple ID> --team-id <team ID> --password <app-specific password>
#      (or set NOTARY_PROFILE to use another profile name).
#
# Work happens in a temporary folder outside the project: building inside a synced folder
# such as ~/Documents can add file attributes that break code signing.

set -euo pipefail

MODE=distribution
if [[ "${1:-}" == "--dev" ]]; then
  MODE=dev
elif [[ $# -gt 0 ]]; then
  echo "usage: $0 [--dev]" >&2
  exit 2
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT="$ROOT/ClipSlots.xcodeproj"
SCHEME=ClipSlots
NOTARY_PROFILE="${NOTARY_PROFILE:-ClipSlots}"
DIST="$ROOT/dist"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/clipslots-release.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

step() { printf '\n==> %s\n' "$*"; }
fail() { printf 'error: %s\n' "$*" >&2; exit 1; }

# Xcode, not the Command Line Tools, must be selected.
xcodebuild -version >/dev/null 2>&1 || fail "xcodebuild needs Xcode: sudo xcode-select -s /Applications/Xcode.app/Contents/Developer"

settings="$(xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release -showBuildSettings 2>/dev/null)"
VERSION="$(awk '/ MARKETING_VERSION = /{print $3; exit}' <<<"$settings")"
BUILD="$(awk '/ CURRENT_PROJECT_VERSION = /{print $3; exit}' <<<"$settings")"
TEAM_ID="$(awk '/ DEVELOPMENT_TEAM = /{print $3; exit}' <<<"$settings")"
[[ -n "$VERSION" && -n "$TEAM_ID" ]] || fail "couldn't read version / team from the project"

if [[ "$MODE" == distribution ]]; then
  security find-identity -v -p codesigning | grep -q "Developer ID Application" \
    || fail "no 'Developer ID Application' certificate in the keychain (see setup at the top of this script), or run with --dev"
  xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 \
    || fail "notary profile '$NOTARY_PROFILE' not found (see setup at the top of this script)"
fi

NAME="ClipSlots-$VERSION"
[[ "$MODE" == dev ]] && NAME="$NAME-dev"
echo "ClipSlots $VERSION ($BUILD), team $TEAM_ID, $MODE build"

step "Running tests"
xcodebuild -project "$PROJECT" -scheme "$SCHEME" -destination 'platform=macOS' \
  -derivedDataPath "$WORK/DerivedData" test -quiet

step "Archiving"
xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
  -derivedDataPath "$WORK/DerivedData" -archivePath "$WORK/ClipSlots.xcarchive" archive -quiet

step "Exporting app"
APP="$WORK/export/ClipSlots.app"
if [[ "$MODE" == distribution ]]; then
  cat >"$WORK/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>developer-id</string>
  <key>signingStyle</key><string>automatic</string>
  <key>teamID</key><string>$TEAM_ID</string>
</dict>
</plist>
EOF
  xcodebuild -exportArchive -archivePath "$WORK/ClipSlots.xcarchive" \
    -exportOptionsPlist "$WORK/ExportOptions.plist" -exportPath "$WORK/export" -quiet
else
  mkdir -p "$WORK/export"
  ditto "$WORK/ClipSlots.xcarchive/Products/Applications/ClipSlots.app" "$APP"
fi

step "Checking signature"
codesign --verify --deep --strict --verbose=2 "$APP"
codesign -dv "$APP" 2>&1 | grep -E "^(Authority|TeamIdentifier|Runtime)" | head -3

notarize() { # file
  xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait
}

if [[ "$MODE" == distribution ]]; then
  step "Notarizing app"
  ditto -c -k --keepParent "$APP" "$WORK/notarize-app.zip"
  notarize "$WORK/notarize-app.zip"
  xcrun stapler staple "$APP"
fi

step "Building zip"
ditto -c -k --keepParent "$APP" "$WORK/$NAME.zip"

step "Building DMG"
STAGING="$WORK/dmg"
mkdir -p "$STAGING"
ditto "$APP" "$STAGING/ClipSlots.app"
ln -s /Applications "$STAGING/Applications"
hdiutil create -volname "ClipSlots" -srcfolder "$STAGING" -fs HFS+ -format UDZO -ov "$WORK/$NAME.dmg" -quiet

if [[ "$MODE" == distribution ]]; then
  IDENTITY="$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/{print $2; exit}')"
  codesign --sign "$IDENTITY" --timestamp "$WORK/$NAME.dmg"
  step "Notarizing DMG"
  notarize "$WORK/$NAME.dmg"
  xcrun stapler staple "$WORK/$NAME.dmg"

  step "Gatekeeper check"
  spctl --assess --type execute --verbose=2 "$APP"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$WORK/$NAME.dmg"
fi

mkdir -p "$DIST"
cp "$WORK/$NAME.dmg" "$WORK/$NAME.zip" "$DIST/"
step "Done"
ls -lh "$DIST/$NAME.dmg" "$DIST/$NAME.zip"
if [[ "$MODE" == dev ]]; then
  echo "Dev build: not notarized, so other Macs will block it. Use it on this Mac only."
fi
