#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="ScopedFile"
VERSION="1.0"
BUILD="$ROOT/build"
APP="$BUILD/Payload/$APP_NAME.app"

if [ -z "${SDK:-}" ] || [ ! -d "$SDK" ]; then
    if [ -d "/opt/theos/sdks/iPhoneOS14.5.sdk" ]; then
        SDK="/opt/theos/sdks/iPhoneOS14.5.sdk"
    elif command -v xcrun >/dev/null 2>&1; then
        SDK="$(xcrun --sdk iphoneos --show-sdk-path 2>/dev/null || true)"
    fi
fi

echo "[*] SDK: ${SDK:-none}"
[ -n "${SDK:-}" ] && [ -d "$SDK" ] || { echo "[!] SDK missing. Install Xcode or set SDK=/path/to/iPhoneOS.sdk"; exit 1; }

rm -rf "$BUILD"
mkdir -p "$APP"
OBJ_DIR="$BUILD/obj"
mkdir -p "$OBJ_DIR"

echo "[*] Compiling ScopedFile..."

SOURCES=(
    "$ROOT/ScopedFilza/main.m"
    "$ROOT/ScopedFilza/AppDelegate.m"
    "$ROOT/ScopedFilza/BookmarkListController.mm"
    "$ROOT/ScopedFilza/PatchManagerController.m"
    "$ROOT/ScopedFilza/FileBrowserController.m"
    "$ROOT/ScopedFilza/FileViewerController.m"
    "$ROOT/ScopedFilza/PreloadManager.m"
    "$ROOT/ScopedFilza/ScopeManager.m"
    "$ROOT/ScopedFilza/Localization.m"
    "$ROOT/ScopedFilza/WQAccess.m"
    "$ROOT/ScopedFilza/Hotd0gShim.m"
    "$ROOT/ScopedFilza/WQCore.m"
    "$ROOT/ScopedFilza/WQAccessSafety.m"
    "$ROOT/ScopedFilza/WQLocalization.m"
    "$ROOT/ScopedFilza/WQLaunchServices.m"
)

OBJS=()

for SRC in "${SOURCES[@]}"; do
    BASE="$(basename "$SRC")"
    OBJ="$OBJ_DIR/${BASE}.o"
    echo "    [+] Compiling $BASE..."
    if [[ "$SRC" == *.mm ]]; then
        clang \
            -target arm64-apple-ios15.0 \
            -isysroot "$SDK" \
            -I"$ROOT/ScopedFilza" \
            -fobjc-arc -fblocks -O2 -std=c++17 \
            -Wall -Wno-unused-parameter -Wno-deprecated-declarations \
            -c "$SRC" -o "$OBJ"
    else
        clang \
            -target arm64-apple-ios15.0 \
            -isysroot "$SDK" \
            -I"$ROOT/ScopedFilza" \
            -fobjc-arc -fblocks -O2 \
            -Wall -Wno-unused-parameter -Wno-deprecated-declarations \
            -c "$SRC" -o "$OBJ"
    fi
    OBJS+=("$OBJ")
done

echo "[*] Linking $APP_NAME..."
clang \
    -target arm64-apple-ios15.0 \
    -isysroot "$SDK" \
    -fobjc-arc \
    -framework UIKit \
    -framework Foundation \
    -framework CoreFoundation \
    -framework CoreGraphics \
    -framework Security \
    -framework QuartzCore \
    -framework CoreServices \
    -weak_framework FileProvider \
    -lz \
    -lc++ \
    "${OBJS[@]}" \
    -o "$APP/$APP_NAME"

cp "$ROOT/ScopedFilza/Info.plist" "$APP/Info.plist"
if command -v plutil >/dev/null 2>&1; then
    plutil -convert binary1 "$APP/Info.plist"
fi

echo "[*] Signing..."
ENTITLEMENTS="$ROOT/ScopedFilza/ScopedFilza.entitlements"
if command -v ldid >/dev/null 2>&1; then
    ldid -S"$ENTITLEMENTS" "$APP/$APP_NAME"
fi
if command -v codesign >/dev/null 2>&1; then
    codesign -f -s "-" --entitlements "$ENTITLEMENTS" "$APP"
fi

echo "[*] Packing IPA..."
(cd "$BUILD" && zip -qry "$APP_NAME.ipa" Payload)
echo "[*] Done: $BUILD/$APP_NAME.ipa"
