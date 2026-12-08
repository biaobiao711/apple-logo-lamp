#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")" && pwd)"
app_path="${1:-$project_dir/../output/Apple 标志灯.app}"
build_dir="$(mktemp -d "${TMPDIR:-/tmp}/apple-logo-lamp-build.XXXXXX")"
trap '/bin/rm -rf "$build_dir"' EXIT
bundle="$build_dir/Apple 标志灯.app"
contents="$bundle/Contents"

mkdir -p "$contents/MacOS" "$contents/Resources"
/usr/bin/xcrun clang -fobjc-arc -Os -Wall -Wextra -Werror \
    -framework Foundation -framework CoreGraphics -framework CoreText -framework ImageIO \
    "$project_dir/RenderIcon.m" -o "$build_dir/render-icon"
"$build_dir/render-icon" "$build_dir/Lamp.png" \
    "$contents/Resources/MenuAppleOff.png" "$contents/Resources/MenuAppleOn.png"
/usr/bin/sips -s format icns "$build_dir/Lamp.png" --out "$contents/Resources/Lamp.icns" >/dev/null

/usr/bin/xcrun clang -arch arm64 -mmacosx-version-min=14.0 -fobjc-arc \
    -Os -Wall -Wextra -Werror -Wl,-dead_strip \
    -framework AppKit -framework Foundation -framework Carbon -framework CoreGraphics \
    "$project_dir/AppleLogoLamp.m" "$project_dir/LampShortcut.m" "$project_dir/NotchOverlay.m" \
    -o "$contents/MacOS/AppleLogoLamp"
/usr/bin/install -m 0644 "$project_dir/Info.plist" "$contents/Info.plist"
/usr/bin/plutil -lint "$contents/Info.plist"

# Sign the bundle before copying it to a workspace that may add Finder metadata.
/usr/bin/codesign --force --sign - "$bundle"
/usr/bin/codesign --verify --strict "$bundle"
mkdir -p "$app_path"
/bin/cp -R -X "$bundle/." "$app_path"
/usr/bin/codesign --verify "$app_path"
