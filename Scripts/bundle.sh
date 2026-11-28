#!/usr/bin/env bash
# Builds NotchDeck with SwiftPM and wraps it into build/NotchDeck.app.
# No Xcode needed — the Command Line Tools are enough.
#
#   Scripts/bundle.sh                           # release build
#   CONFIG=debug Scripts/bundle.sh              # debug build
#   SIGN_IDENTITY="My Cert" Scripts/bundle.sh   # sign with a real identity
#   ARCHS="arm64" Scripts/bundle.sh             # faster, Apple silicon only
#
# By default the app is a universal binary (Apple silicon + Intel).
# Output: build/NotchDeck.app and build/NotchDeck.zip (the zip is what gets released).
#
# The app is assembled and signed in a temporary folder first. Folders synced by
# iCloud Drive (e.g. Documents) keep re-adding Finder metadata to .app bundles,
# which codesign rejects, so signing inside the project folder can fail at random.
#
# Ad-hoc signing (the default) works, but macOS may forget granted permissions
# (Accessibility, Calendar) after each rebuild because the signature changes.
# A self-signed "Code Signing" certificate from Keychain Access avoids that.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${CONFIG:-release}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
ARCHS="${ARCHS:-arm64 x86_64}"
MIN_MACOS="14.0"
BUILD="$ROOT/build"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/notchdeck-bundle.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/NotchDeck.app"
FINAL_APP="$BUILD/NotchDeck.app"
ZIP="$BUILD/NotchDeck.zip"
ADAPTER_SRC="$ROOT/Vendor/mediaremote-adapter"
ADAPTER_BUILD="$BUILD/mediaremote-adapter"

# Build each architecture in its own scratch folder, then merge with lipo.
SLICES=()
for ARCH in $ARCHS; do
    echo "==> Building NotchDeck ($CONFIG, $ARCH)"
    SCRATCH="$ROOT/.build/$ARCH"
    swift build -c "$CONFIG" --package-path "$ROOT" --scratch-path "$SCRATCH" \
        --triple "$ARCH-apple-macosx$MIN_MACOS"
    BIN_DIR="$(swift build -c "$CONFIG" --package-path "$ROOT" --scratch-path "$SCRATCH" \
        --triple "$ARCH-apple-macosx$MIN_MACOS" --show-bin-path)"
    mkdir -p "$BUILD/slices"
    cp "$BIN_DIR/NotchDeck" "$BUILD/slices/NotchDeck-$ARCH"
    SLICES+=("$BUILD/slices/NotchDeck-$ARCH")
done

echo "==> Assembling NotchDeck.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "${SLICES[@]}" -output "$APP/Contents/MacOS/NotchDeck"
echo "    architectures: $(lipo -archs "$APP/Contents/MacOS/NotchDeck")"
cp "$ROOT/Sources/NotchDeck/Resources/Info.plist" "$APP/Contents/Info.plist"

ICON="$ROOT/Sources/NotchDeck/Resources/AppIcon.icns"
if [[ ! -f "$ICON" ]]; then
    echo "==> Generating app icon"
    rm -rf "$BUILD/AppIcon.iconset"
    swift "$ROOT/Scripts/make-icon.swift" "$BUILD/AppIcon.iconset"
    iconutil -c icns "$BUILD/AppIcon.iconset" -o "$ICON"
fi
cp "$ICON" "$APP/Contents/Resources/AppIcon.icns"

# Now Playing helper (optional; without it NotchDeck falls back to AppleScript).
if [[ -f "$ADAPTER_SRC/CMakeLists.txt" ]]; then
    if command -v cmake >/dev/null 2>&1; then
        echo "==> Building mediaremote-adapter"
        cmake -S "$ADAPTER_SRC" -B "$ADAPTER_BUILD" -DCMAKE_BUILD_TYPE=Release >/dev/null
        cmake --build "$ADAPTER_BUILD" --config Release >/dev/null
        DEST="$APP/Contents/Resources/MediaRemoteAdapter"
        mkdir -p "$DEST"
        cp "$ADAPTER_SRC/bin/mediaremote-adapter.pl" "$DEST/"
        cp -R "$ADAPTER_BUILD/MediaRemoteAdapter.framework" "$DEST/"
        if [[ -f "$ADAPTER_BUILD/MediaRemoteAdapterTestClient" ]]; then
            cp "$ADAPTER_BUILD/MediaRemoteAdapterTestClient" "$DEST/"
        fi
        cp "$ADAPTER_SRC/LICENSE" "$DEST/LICENSE-mediaremote-adapter.txt"
    else
        echo "!! cmake not found: skipping mediaremote-adapter (install with: brew install cmake)"
    fi
else
    echo "!! Vendor/mediaremote-adapter missing (run: git submodule update --init)"
fi

echo "==> Signing (identity: $SIGN_IDENTITY)"
# codesign rejects Finder info / resource forks; strip extended attributes first.
xattr -cr "$APP"
if [[ -d "$APP/Contents/Resources/MediaRemoteAdapter" ]]; then
    find "$APP/Contents/Resources/MediaRemoteAdapter" -maxdepth 1 \
        \( -name "*.framework" -o -name "MediaRemoteAdapterTestClient" \) \
        -exec codesign --force --sign "$SIGN_IDENTITY" {} \;
fi
codesign --force --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --strict "$APP"

echo "==> Packaging"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
rm -rf "$FINAL_APP"
ditto "$APP" "$FINAL_APP"

echo "==> Done: $FINAL_APP and $ZIP"
