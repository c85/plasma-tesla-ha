#!/bin/sh
# Build "Tesla Status.app" (Apple silicon) and zip it.
# Needs Xcode or the Xcode command line tools on macOS 14+.
#   VERSION=2.2.0 macos/build.sh   ->   macos/build/TeslaStatus-macOS.zip
#   macos/build.sh --install       ->   also copy it to /Applications and restart it
set -eu
INSTALL=0
for a in "$@"; do
    case "$a" in
        --install) INSTALL=1 ;;
        *) echo "usage: $0 [--install]" >&2; exit 2 ;;
    esac
done
cd "$(dirname "$0")"
VERSION=${VERSION:-0.0.0}
swift build -c release --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)/TeslaStatus"

APP="build/Tesla Status.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/TeslaStatus"
sed "s/__VERSION__/$VERSION/g" Info.plist > "$APP/Contents/Info.plist"

# App icon, drawn by the app's own code (no image files in the repo).
if "$BIN" --render-icon build/icon.png; then
    mkdir -p build/AppIcon.iconset
    for s in 16 32 128 256 512; do
        sips -z $s $s build/icon.png --out "build/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
        d=$((s * 2))
        sips -z $d $d build/icon.png --out "build/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
    done
    iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
else
    echo "warning: no app icon" >&2
fi

# Ad-hoc signature: enough to run on Apple silicon. Not notarized, so the
# first launch needs right-click > Open (see README).
# Finder or iCloud Drive can tag the bundle with extended attributes, which
# codesign refuses ("resource fork, Finder information... not allowed").
xattr -cr "$APP"
codesign --force --sign - "$APP"
(cd build && ditto -c -k --keepParent "Tesla Status.app" TeslaStatus-macOS.zip)
echo "built macos/build/TeslaStatus-macOS.zip"

if [ "$INSTALL" = 1 ]; then
    DEST="/Applications/Tesla Status.app"
    pkill -x TeslaStatus 2>/dev/null && sleep 1 || true
    rm -rf "$DEST"
    # Copy without iCloud/Finder attributes, which break the signature check.
    ditto --noextattr --noqtn "$APP" "$DEST"
    xattr -cr "$DEST"
    codesign --verify --strict "$DEST"
    open "$DEST"
    echo "installed and started $DEST"
fi
