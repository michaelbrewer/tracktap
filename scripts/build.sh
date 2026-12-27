#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/dist"
APP="$DIST/TrackTap.app"

INSTALL=false
MAKE_DMG=false
UNIVERSAL=false

for arg in "$@"; do
    case "$arg" in
        --install) INSTALL=true ;;
        --dmg) MAKE_DMG=true ;;
        --universal) UNIVERSAL=true ;;
        -h|--help)
            echo "Usage: $0 [--install] [--dmg] [--universal]"
            echo "  --install    Install TrackTap.app to /Applications and launch it"
            echo "  --dmg        Package dist/TrackTap-<version>.dmg + .sha256 (notarizes if NOTARY_PROFILE is set)"
            echo "  --universal  Build universal binary (arm64 + x86_64)"
            echo "Env: VERSION, BUILD_NUMBER, SIGN_IDENTITY, NOTARY_PROFILE"
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            exit 1
            ;;
    esac
done

VERSION="${VERSION:-$(tr -d '[:space:]' < "$ROOT/VERSION")}"
BUILD_NUMBER="${BUILD_NUMBER:-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$ROOT/Resources/Info.plist")}"

# Generate AppIcon.icns if missing
if [[ ! -f "$ROOT/Resources/AppIcon.icns" ]]; then
    swift "$ROOT/scripts/make-icon.swift" "$ROOT/Resources/AppIcon.icns" "$ROOT/Resources/AppIcon-1024.png"
fi

# Resolve signing identity:
# - For --dmg: prefer Developer ID Application; otherwise ad-hoc (-) so DMGs never ship signed with a personal Apple Development cert.
# - For local build/--install: prefer Apple Development (keeps Accessibility permission across rebuilds), then Developer ID, then ad-hoc (-).
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
    IDENTITIES="$(security find-identity -v -p codesigning 2>/dev/null || true)"
    if $MAKE_DMG; then
        SIGN_IDENTITY="$(printf '%s\n' "$IDENTITIES" | awk -F'"' '/Developer ID Application:/ {print $2; exit}')"
    else
        SIGN_IDENTITY="$(printf '%s\n' "$IDENTITIES" | awk -F'"' '/Apple Development:/ {print $2; exit}')"
        if [[ -z "${SIGN_IDENTITY:-}" ]]; then
            SIGN_IDENTITY="$(printf '%s\n' "$IDENTITIES" | awk -F'"' '/Developer ID Application:/ {print $2; exit}')"
        fi
    fi
    if [[ -z "${SIGN_IDENTITY:-}" ]]; then
        SIGN_IDENTITY="-"
    fi
fi

if [[ -n "${NOTARY_PROFILE:-}" && "$SIGN_IDENTITY" != Developer\ ID\ Application:* ]]; then
    echo "Error: NOTARY_PROFILE requires a 'Developer ID Application:' SIGN_IDENTITY (got: $SIGN_IDENTITY)" >&2
    exit 1
fi

mkdir -p "$DIST"

echo "Building release binary (version $VERSION, universal=$UNIVERSAL)..."
if $UNIVERSAL; then
    swift build -c release --arch arm64 --arch x86_64 --package-path "$ROOT"
    BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --package-path "$ROOT" --show-bin-path)"
else
    swift build -c release --package-path "$ROOT"
    BIN_DIR="$(swift build -c release --package-path "$ROOT" --show-bin-path)"
fi

echo "Assembling $APP..."
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN_DIR/TrackTap" "$APP/Contents/MacOS/TrackTap"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
if [[ -f "$ROOT/LICENSE" ]]; then
    cp "$ROOT/LICENSE" "$APP/Contents/Resources/LICENSE"
fi

/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP/Contents/Info.plist"

SIGN_ARGS=(--force --deep --sign "$SIGN_IDENTITY")
if [[ "$SIGN_IDENTITY" != "-" ]]; then
    SIGN_ARGS+=(--options runtime --timestamp)
fi

echo "Signing with: $SIGN_IDENTITY"
codesign "${SIGN_ARGS[@]}" "$APP"
codesign --verify --deep --strict "$APP"
echo "Built and signed: $APP"

if $MAKE_DMG; then
    DMG_PATH="$DIST/TrackTap-${VERSION}.dmg"
    STAGING="$(mktemp -d)"
    trap 'rm -rf "$STAGING"' EXIT

    ditto "$APP" "$STAGING/TrackTap.app"
    ln -s /Applications "$STAGING/Applications"
    rm -f "$DMG_PATH" "${DMG_PATH}.sha256"
    hdiutil create -volname "TrackTap" -srcfolder "$STAGING" -ov -format UDZO "$DMG_PATH" >/dev/null

    if [[ "$SIGN_IDENTITY" != "-" ]]; then
        codesign --force --sign "$SIGN_IDENTITY" --timestamp "$DMG_PATH"
    fi
    if [[ -n "${NOTARY_PROFILE:-}" ]]; then
        echo "Submitting $DMG_PATH for notarization..."
        xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
        xcrun stapler staple "$DMG_PATH"
        xcrun stapler validate "$DMG_PATH"
    fi

    (cd "$DIST" && shasum -a 256 "$(basename "$DMG_PATH")" > "$(basename "$DMG_PATH").sha256")
    echo "Packaged DMG: $DMG_PATH"
fi

if $INSTALL; then
    TARGET="/Applications/TrackTap.app"
    echo "Installing to $TARGET..."
    pkill -x TrackTap 2>/dev/null || true
    for _ in {1..30}; do
        pgrep -x TrackTap >/dev/null 2>&1 || break
        sleep 0.1
    done
    rm -rf "$TARGET"
    ditto "$APP" "$TARGET"
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$TARGET"
    open -a "$TARGET"
    echo "Installed and launched $TARGET"
fi
