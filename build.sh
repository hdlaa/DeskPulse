#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"

# SwiftPM owns compilation. Assemble the native .app separately for Launch Services.
swift build -c release --product DeskPulse -Xswiftc -warnings-as-errors
bin="$(swift build -c release --show-bin-path)"
staging="$(mktemp -d "$PWD/.build/package.XXXXXX")"
function cleanPackagingDirectory {
    if [[ -d "$staging/previous.app" && ! -e DeskPulse.app ]]; then
        mv "$staging/previous.app" DeskPulse.app || return 1
    fi
    rm -rf "$staging"
}
trap cleanPackagingDirectory EXIT
app="$staging/DeskPulse.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
# Existing local installations can keep their preferences under the original ID.
if [[ -f .bundle-id ]]; then
    plutil -replace CFBundleIdentifier -string "$(<.bundle-id)" "$app/Contents/Info.plist"
fi
plutil -lint "$app/Contents/Info.plist"
xcrun swift Tools/Icon.swift "$staging/AppIcon.iconset"
iconutil -c icns "$staging/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
install -m 755 "$bin/DeskPulse" "$app/Contents/MacOS/DeskPulse"
codesign --force --sign - "$app"
codesign --verify --strict "$app"

# Keep the last working bundle until its replacement is built and signed.
if [[ -e DeskPulse.app ]]; then
    [[ -f DeskPulse.app/Contents/MacOS/DeskPulse && ! -L DeskPulse.app ]] || {
        echo "无法替换现有路径 DeskPulse.app，请检查后重试。" >&2
        exit 1
    }
    mv DeskPulse.app "$staging/previous.app"
fi
mv "$app" DeskPulse.app
echo "已生成 $PWD/DeskPulse.app"
