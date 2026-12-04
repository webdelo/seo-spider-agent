#!/bin/zsh
set -euo pipefail

project_root="$(cd "$(dirname "$0")/.." && pwd)"
# Certificate SHA-1 avoids locale-dependent spelling of the Romanian Ș.
identity="67BB530A99900B3EDD7C94CAB03536277D4F7C2F"
notary_profile="${SEOSPIDER_NOTARY_PROFILE:-SEOSpiderNotary}"
release_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$project_root/AppBundle/Info.plist")"
timestamp="$(date +%Y%m%d-%H%M%S)"
stage_root="$(mktemp -d "${TMPDIR%/}/seospider-release.XXXXXX")"
app="$stage_root/SEOSpiderAgent.app"
output="/Users/daniilspara/Downloads/SEOSpiderAgent-${release_version}-arm64-${timestamp}.dmg"

cleanup() { /bin/rm -rf "$stage_root"; }
trap cleanup EXIT

cd "$project_root"
swift build -c release

mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp AppBundle/Info.plist "$app/Contents/Info.plist"
cp AppBundle/Assets/ShareSpider.icns "$app/Contents/Resources/ShareSpider.icns"
cp .build/release/SEOSpiderAgent "$app/Contents/MacOS/SEOSpiderAgent"
ditto .build/arm64-apple-macosx/release/SEOSpiderAgent_ShareSpider.bundle "$app/Contents/Resources/SEOSpiderAgent_ShareSpider.bundle"

# Resources occasionally originate from browsers and can carry quarantine,
# provenance or Finder access-control attributes.  They are not part of the
# application payload and must not be shipped inside a signed app: on another
# Mac nested quarantine metadata can make LaunchServices refuse the bundle
# even when the outer Developer ID signature is valid.
xattr -cr "$app"

# Sign every Mach-O payload before its enclosing bundle/app.  The linguistic
# runtime contains Python extensions (.so); signing only Node left those files
# unsigned and Apple correctly rejected notarization.
runtime_bundle="$app/Contents/Resources/SEOSpiderAgent_ShareSpider.bundle"
while IFS= read -r -d '' binary; do
  if file -b "$binary" | grep -q 'Mach-O'; then
    codesign --force --timestamp --options runtime --sign "$identity" "$binary"
  fi
done < <(find "$runtime_bundle" -type f -print0)

# The embedded Node executable requires its own minimal hardened-runtime
# permissions. Never grant get-task-allow in a distribution build.
codesign --force --timestamp --options runtime --entitlements AppBundle/NodeRuntime.entitlements --sign "$identity" "$runtime_bundle/Runtime/node"
codesign --force --timestamp --options runtime --sign "$identity" "$app"
codesign --verify --deep --strict --verbose=2 "$app"

hdiutil create -volname "SEOSpiderAgent" -srcfolder "$app" -ov -format UDZO "$output"

# A Developer ID signature identifies the publisher; notarization is the
# separate Apple malware scan required for a clean Gatekeeper installation.
# Credentials live in the login keychain, never in this repository or script.
if ! xcrun notarytool history --keychain-profile "$notary_profile" >/dev/null 2>&1; then
  echo "Missing notarization profile '$notary_profile'." >&2
  echo "Store it with: xcrun notarytool store-credentials $notary_profile --apple-id <Apple-ID> --team-id 9794ZH676C" >&2
  exit 1
fi
xcrun notarytool submit "$output" --keychain-profile "$notary_profile" --wait
xcrun stapler staple "$output"
xcrun stapler validate "$output"
echo "$output"
