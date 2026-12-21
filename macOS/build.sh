#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release --product Overlay
app="dist/Usage Overlay.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
cp "$(swift build -c release --show-bin-path)/Overlay" "$app/Contents/MacOS/"
cp ../src/UsageOverlay/Assets/Logos/{codex,cursor}.png ../docs/images/providers/claude.png "$app/Contents/Resources/"
cp Info.plist "$app/Contents/"
icons=".build/Overlay.iconset"
mkdir -p "$icons"
for n in 16 32 128 256 512; do
    for scale in 1 2; do
        size=$((n * scale))
        suffix=""
        if [[ $scale == 2 ]]; then suffix="@2x"; fi
        sips -s format png ../assets/icon.svg --resampleHeightWidth "$size" "$size" --out "$icons/icon_${n}x${n}$suffix.png" >/dev/null
    done
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/Overlay.icns"
# Remove linker debug paths before signing the distributable.
strip -S "$app/Contents/MacOS/Overlay"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
ditto -c -k --norsrc --noextattr --noacl --keepParent "$app" "dist/Usage-Overlay-macOS-$(uname -m).zip"
