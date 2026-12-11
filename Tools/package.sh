#!/bin/zsh
set -euo pipefail
project="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project"
mkdir -p .build/package Delivery
stage="$(mktemp -d "$project/.build/package/staging.XXXXXX")"
cleanup() {
  if mount | grep -Fq " on $stage/mounted "; then hdiutil detach "$stage/mounted" -quiet || return; fi
  rm -rf "$stage"
}
trap cleanup EXIT
xcodebuild -project Atlas.xcodeproj -scheme Atlas -configuration Release -derivedDataPath .build/release \
  ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO build
app=".build/release/Build/Products/Release/Atlas.app"
version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")"
image_name="Atlas-$version.dmg"
codesign --verify --deep --strict "$app"
architectures="$(lipo -archs "$app/Contents/MacOS/Atlas")"
[[ " $architectures " == *" arm64 "* && " $architectures " == *" x86_64 "* ]]
mkdir -p "$stage/disk" "$stage/mounted"
ditto "$app" "$stage/disk/Atlas.app"
# Distribution ad-hoc signing uses exactly the app's declared sandbox permissions.
codesign --force --sign - --options runtime --timestamp=none --entitlements Config/Atlas.entitlements "$stage/disk/Atlas.app"
codesign --verify --strict --deep "$stage/disk/Atlas.app"
ln -s /Applications "$stage/disk/Applications"
hdiutil create -volname Atlas -srcfolder "$stage/disk" -fs HFS+ -format UDZO "$stage/$image_name"
hdiutil verify "$stage/$image_name"
hdiutil attach -readonly -nobrowse -mountpoint "$stage/mounted" "$stage/$image_name" -quiet
codesign --verify --strict --deep "$stage/mounted/Atlas.app"
cmp "$stage/disk/Atlas.app/Contents/MacOS/Atlas" "$stage/mounted/Atlas.app/Contents/MacOS/Atlas"
test "$(readlink "$stage/mounted/Applications")" = /Applications
hdiutil detach "$stage/mounted" -quiet
# Only replace previous products after the new disk image has been mounted and verified.
if [[ -d Delivery/Atlas.app ]]; then mv Delivery/Atlas.app "$stage/previous.app"; fi
mv "$stage/disk/Atlas.app" Delivery/Atlas.app
mv -f "$stage/$image_name" "Delivery/$image_name"
(cd Delivery && shasum -a 256 Atlas-*.dmg > SHA256SUMS.txt)
