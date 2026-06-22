#!/bin/sh

set -eu

APP=${1:-"$HOME/Downloads/Hermes.app"}
ZIP=${2:-"$HOME/Downloads/Hermes-1.3.2d1-fixed.zip"}

BUILD_DIR=$(xcodebuild \
    -project Hermes.xcodeproj \
    -scheme Hermes \
    -configuration Release \
    -showBuildSettings 2>/dev/null | \
    awk '/^    BUILD_DIR = / { print $3; exit }')
SOURCE=${SOURCE_EXECUTABLE:-"$BUILD_DIR/Release/Hermes.app/Contents/MacOS/Hermes"}
EXECUTABLE="$APP/Contents/MacOS/Hermes"

if [ ! -d "$APP/Contents/MacOS" ]; then
    echo "Extracted app bundle not found: $APP" >&2
    exit 1
fi

if [ ! -f "$EXECUTABLE" ]; then
    if [ ! -f "$SOURCE" ]; then
        echo "Release executable not found: $SOURCE" >&2
        echo "Build it first with: make CONFIGURATION=Release hermes" >&2
        exit 1
    fi

    ditto "$SOURCE" "$EXECUTABLE"
    chmod 755 "$EXECUTABLE"
fi

xattr -cr "$APP"

if ! codesign --verify --deep --strict "$APP" 2>/dev/null; then
    codesign --force --deep --sign - "$APP"
fi
codesign --verify --deep --strict --verbose=2 "$APP"

rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

unzip -t "$ZIP" >/dev/null
unzip -l "$ZIP" | grep -F "$(basename "$APP")/Contents/MacOS/Hermes"

echo "Created: $ZIP"
