#!/usr/bin/env bash
# Builds NotchDeck with SwiftPM and wraps it into build/NotchDeck.app.
# No Xcode needed — the Command Line Tools are enough.
#
#   Scripts/bundle.sh                           # release build
#   CONFIG=debug Scripts/bundle.sh              # debug build
#   SIGN_IDENTITY="My Cert" Scripts/bundle.sh   # sign with a real identity
#   ARCHS="arm64" Scripts/bundle.sh             # faster, Apple silicon only
#   VERIFY_DR=1 Scripts/bundle.sh               # fail unless the signature matches releases
#   Scripts/bundle.sh --verify-dr [path.app]    # only check an existing app (default build/NotchDeck.app)
#
# Release builds (see docs/RELEASING.md) also set SIGN_KEYCHAIN, SIGN_KEYCHAIN_PASSWORD
# and OUTPUT_ZIP (the zip's path, default build/NotchDeck.zip).
#
# By default the app is a universal binary (Apple silicon + Intel).
# Output: build/NotchDeck.app and build/NotchDeck.zip (the zip is what gets released).
#
# The app is assembled and signed in a temporary folder first. Folders synced by
# iCloud Drive (e.g. Documents) keep re-adding Finder metadata to .app bundles,
# which codesign rejects, so signing inside the project folder can fail at random.
#
# Ad-hoc signing (the default) works, but macOS forgets granted permissions
# (Accessibility, Calendar) after each rebuild because the signature changes.
# Run Scripts/setup-signing.sh once to create a local certificate; this script
# then picks it up automatically and every build keeps the same signature.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# Every release must carry the same designated requirement as the last one, or
# macOS forgets Accessibility and the other permissions for every user.
# Scripts/designated-requirement.txt holds the one users already trust.
verify_dr() {
    local app="$1" expected actual
    expected="$(tr -d '\n' < "$ROOT/Scripts/designated-requirement.txt")"
    # Ad-hoc signatures print an implicit requirement as "# designated => cdhash …".
    actual="$(codesign -d -r- "$app" 2>&1 | sed -n 's/^#* *designated => //p')"
    if [[ "$actual" != "$expected" ]]; then
        echo "!! Designated requirement mismatch for $app" >&2
        echo "   expected: $expected" >&2
        echo "   actual:   ${actual:-<none>}" >&2
        echo "   Users would lose Accessibility. Sign with the release identity (docs/RELEASING.md)." >&2
        return 1
    fi
    echo "==> Designated requirement matches releases"
}

if [[ "${1:-}" == "--verify-dr" ]]; then
    verify_dr "${2:-$ROOT/build/NotchDeck.app}"
    exit
fi

CONFIG="${CONFIG:-release}"
SIGN_KEYCHAIN="${SIGN_KEYCHAIN:-}"
SIGNING_ENV="$HOME/Library/Application Support/NotchDeck-dev/signing.env"
if [[ -z "${SIGN_IDENTITY:-}" && -f "$SIGNING_ENV" ]]; then
    # Written by Scripts/setup-signing.sh (read as data, not executed).
    while IFS='=' read -r key value; do
        case "$key" in
            NOTCHDECK_SIGN_IDENTITY) SIGN_IDENTITY="$value" ;;
            NOTCHDECK_SIGN_KEYCHAIN) SIGN_KEYCHAIN="$value" ;;
        esac
    done < "$SIGNING_ENV"
    if [[ -n "$SIGN_KEYCHAIN" && ! -f "$SIGN_KEYCHAIN" ]]; then
        echo "!! $SIGN_KEYCHAIN is missing: signing ad hoc (run Scripts/setup-signing.sh again)"
        SIGN_IDENTITY="" SIGN_KEYCHAIN=""
    fi
fi
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
ARCHS="${ARCHS:-arm64 x86_64}"
MIN_MACOS="14.0"
BUILD="$ROOT/build"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/notchdeck-bundle.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/NotchDeck.app"
FINAL_APP="$BUILD/NotchDeck.app"
ZIP="${OUTPUT_ZIP:-$BUILD/NotchDeck.zip}"
ADAPTER_SRC="$ROOT/Vendor/mediaremote-adapter"
ADAPTER_BUILD="$BUILD/mediaremote-adapter"

# Build each architecture in its own scratch folder, then merge with lipo.
SLICES=()
BIN_DIRS=()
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
    BIN_DIRS+=("$BIN_DIR")
done

echo "==> Assembling NotchDeck.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "${SLICES[@]}" -output "$APP/Contents/MacOS/NotchDeck"
echo "    architectures: $(lipo -archs "$APP/Contents/MacOS/NotchDeck")"
cp "$ROOT/Sources/NotchDeck/Resources/Info.plist" "$APP/Contents/Info.plist"

# Sparkle (auto-updates). The framework is already universal, so it's copied as is.
# NotchDeck isn't sandboxed, so Sparkle's optional XPC services aren't needed.
SPARKLE_SRC="${BIN_DIRS[0]}/Sparkle.framework"
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
if [[ ! -d "$SPARKLE_SRC" ]]; then
    echo "!! $SPARKLE_SRC is missing (swift package resolve?)" >&2
    exit 1
fi
mkdir -p "$APP/Contents/Frameworks"
ditto "$SPARKLE_SRC" "$SPARKLE"
rm -rf "$SPARKLE/Versions/B/XPCServices" "$SPARKLE/XPCServices"
if ! otool -l "$APP/Contents/MacOS/NotchDeck" | grep -q "@executable_path/../Frameworks"; then
    install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/NotchDeck"
fi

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

CODESIGN=(codesign --force --sign "$SIGN_IDENTITY")
if [[ -n "$SIGN_KEYCHAIN" ]]; then
    security unlock-keychain -p "${SIGN_KEYCHAIN_PASSWORD:-}" "$SIGN_KEYCHAIN"
    CODESIGN+=(--keychain "$SIGN_KEYCHAIN")
    echo "==> Signing with the NotchDeck certificate"
else
    echo "==> Signing (identity: $SIGN_IDENTITY)"
fi
# codesign rejects Finder info / resource forks; strip extended attributes first.
xattr -cr "$APP"
if [[ -d "$APP/Contents/Resources/MediaRemoteAdapter" ]]; then
    find "$APP/Contents/Resources/MediaRemoteAdapter" -maxdepth 1 \
        \( -name "*.framework" -o -name "MediaRemoteAdapterTestClient" \) \
        -exec "${CODESIGN[@]}" {} \;
fi
# Sparkle's helpers first (inside-out), all with the app's identity.
"${CODESIGN[@]}" "$SPARKLE/Versions/B/Autoupdate"
"${CODESIGN[@]}" "$SPARKLE/Versions/B/Updater.app"
"${CODESIGN[@]}" "$SPARKLE"
"${CODESIGN[@]}" "$APP"
codesign --verify --strict "$APP"
if [[ "${VERIFY_DR:-}" == "1" ]]; then
    verify_dr "$APP"
fi

echo "==> Packaging"
mkdir -p "$(dirname "$ZIP")"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
rm -rf "$FINAL_APP"
ditto "$APP" "$FINAL_APP"

echo "==> Done: $FINAL_APP and $ZIP"
