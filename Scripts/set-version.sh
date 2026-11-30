#!/usr/bin/env bash
# Keeps the version number the same in both apps.
#
#   Scripts/set-version.sh 0.3.0            # write it everywhere
#   Scripts/set-version.sh 0.4.0-beta.1     # a beta (prerelease) version
#   Scripts/set-version.sh --check v0.3.0   # exit 1 if any file disagrees (used by release.yml)
#   Scripts/set-version.sh --print          # show what the files say now
#
# Files it owns:
#   Sources/NotchDeck/Resources/Info.plist   CFBundleShortVersionString = 0.3.0
#                                            CFBundleVersion            = build number (see below)
#   windows/NotchDeck/NotchDeck.csproj       <Version>0.3.0</Version>
#   windows/NotchDeck/app.manifest           assemblyIdentity version="0.3.0.0"
#
# The build number only ever goes up, because Sparkle compares it:
#   (major*10000 + minor*100 + patch) * 100 + N    for X.Y.Z-beta.N (N = 1…98)
#   (major*10000 + minor*100 + patch) * 100 + 99   for the final X.Y.Z
# So 0.3.0 → 30099, 0.4.0-beta.1 → 40001, 0.4.0 → 40099. Minor, patch ≤ 99.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PLIST="$ROOT/Sources/NotchDeck/Resources/Info.plist"
CSPROJ="$ROOT/windows/NotchDeck/NotchDeck.csproj"
MANIFEST="$ROOT/windows/NotchDeck/app.manifest"

usage() { sed -n '2,7p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }

# Sets VERSION, CORE, BUILD from a "v0.3.0" / "0.4.0-beta.1" string, or fails.
parse() {
    local raw="${1#v}"
    if [[ ! "$raw" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)(-beta\.([0-9]+))?$ ]]; then
        echo "error: '$1' is not a version like 0.3.0 or 0.4.0-beta.1" >&2
        exit 2
    fi
    local major="${BASH_REMATCH[1]}" minor="${BASH_REMATCH[2]}" patch="${BASH_REMATCH[3]}"
    local beta="${BASH_REMATCH[5]:-}"
    major=$((10#$major)) minor=$((10#$minor)) patch=$((10#$patch))
    if (( minor > 99 || patch > 99 )); then
        echo "error: minor and patch must be 99 or less" >&2; exit 2
    fi
    local suffix=99
    if [[ -n "$beta" ]]; then
        suffix=$((10#$beta))
        if (( suffix < 1 || suffix > 98 )); then
            echo "error: beta number must be 1…98" >&2; exit 2
        fi
    fi
    CORE="$major.$minor.$patch"
    VERSION="$CORE${beta:+-beta.$suffix}"
    BUILD=$(( (major * 10000 + minor * 100 + patch) * 100 + suffix ))
}

plist_get() { /usr/libexec/PlistBuddy -c "Print :$1" "$PLIST"; }
csproj_get() { sed -n 's:.*<Version>\(.*\)</Version>.*:\1:p' "$CSPROJ" | head -1; }
manifest_get() { sed -n 's:.*<assemblyIdentity version="\([^"]*\)".*:\1:p' "$MANIFEST" | head -1; }

print_current() {
    echo "Info.plist   CFBundleShortVersionString = $(plist_get CFBundleShortVersionString)"
    echo "Info.plist   CFBundleVersion            = $(plist_get CFBundleVersion)"
    echo "csproj       Version                    = $(csproj_get)"
    echo "app.manifest assemblyIdentity version   = $(manifest_get)"
}

case "${1:-}" in
    ""|-h|--help) usage ;;
    --print) print_current; exit 0 ;;
    --check)
        [[ -n "${2:-}" ]] || usage
        parse "$2"
        fail=0
        expect() {  # name, actual, wanted
            if [[ "$2" != "$3" ]]; then
                echo "mismatch: $1 is '$2', expected '$3'" >&2
                fail=1
            fi
        }
        expect "Info.plist CFBundleShortVersionString" "$(plist_get CFBundleShortVersionString)" "$VERSION"
        expect "Info.plist CFBundleVersion" "$(plist_get CFBundleVersion)" "$BUILD"
        expect "NotchDeck.csproj Version" "$(csproj_get)" "$VERSION"
        expect "app.manifest assemblyIdentity version" "$(manifest_get)" "$CORE.0"
        if (( fail )); then
            echo "Run: Scripts/set-version.sh $VERSION   (then commit before tagging)" >&2
            exit 1
        fi
        echo "Version $VERSION (build $BUILD) matches in all files."
        exit 0
        ;;
    -*) usage ;;
esac

parse "$1"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD" "$PLIST"
perl -pi -e "s{<Version>[^<]*</Version>}{<Version>$VERSION</Version>}" "$CSPROJ"
perl -pi -e "s{(<assemblyIdentity version=\")[^\"]*(\")}{\${1}$CORE.0\${2}}" "$MANIFEST"
print_current
