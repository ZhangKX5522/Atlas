#!/bin/zsh
# Runs this one executable with outbound IP denied. No global networking settings are changed.
set -euo pipefail
atlas_root=$(cd "$(dirname "$0")/.." && pwd)
release_app=${1:-"$atlas_root/.build/release/Build/Products/Release/Atlas.app"}
[[ -d "$release_app" ]] || { print -u2 "未找到 Atlas.app。请传入发布版应用路径。"; exit 1; }
release_app=${release_app:A}
atlas_tmp=$(mktemp -d "${TMPDIR:-/tmp}/atlas-offline.XXXXXX")
trap 'rm -rf "$atlas_tmp"' EXIT
map_image=${2:-"$atlas_tmp/Footprints.png"}
check_bundle="$atlas_tmp/AtlasOffline.app/Contents"
mkdir -p "$check_bundle/MacOS" "$atlas_tmp/Sources"
ln -s "$release_app/Contents/Resources" "$check_bundle/Resources"
cat > "$check_bundle/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>AtlasOffline</string>
<key>CFBundleIdentifier</key><string>studio.atlasjournal.offline-check</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
cp "$atlas_root"/Atlas/Geography/*.swift "$atlas_root"/Atlas/Library/*.swift \
   "$atlas_root"/Atlas/Map/*.swift "$atlas_root"/Atlas/DesignSystem/*.swift \
   "$atlas_root"/Atlas/Journal/JournalIndex.swift "$atlas_root"/Tools/Offline/OfflineCheck.swift "$atlas_tmp/Sources"
xcrun swiftc -swift-version 6 -O "$atlas_tmp"/Sources/*.swift -o "$check_bundle/MacOS/AtlasOffline"
/usr/bin/sandbox-exec -p '(version 1)(allow default)(deny network-outbound (remote ip))' \
    "$check_bundle/MacOS/AtlasOffline" "$release_app" "$map_image"
