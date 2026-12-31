#!/bin/bash
# Build a local macOS app with the keyboard collection helper.
# Ad-hoc signing needs no keychain identity; a signing identity can be supplied explicitly.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/version.sh"
source "$ROOT/scripts/macos-toolchain.sh"
PACKAGE="$ROOT/apps/toccata-studio"
SIGN_IDENTITY="${TOCCATA_SIGN_IDENTITY:--}"
CACHE="$ROOT/.build"
APP_NAME="Toccata"
BUNDLE_ID="com.toccata.studio"
SWIFT_OPTIONS=(--package-path "$PACKAGE" --sdk "$SDKROOT" --build-system "$TOCCATA_SWIFT_BUILD_SYSTEM"
               --configuration release --disable-sandbox --cache-path "$CACHE/spm-cache")
if [[ $# == 1 && "$1" == --test ]]; then
    APP_NAME="Toccata Test"
    BUNDLE_ID="com.toccata.studio.test"
    SWIFT_OPTIONS+=(--scratch-path "$CACHE/test-app" -Xswiftc -DTOCCATA_TEST_APP)
elif [[ $# != 0 ]]; then
    printf 'Usage: ./scripts/build-app.sh [--test]\n' >&2
    exit 2
fi
SIGN_REQUIREMENTS="=designated => identifier \"$BUNDLE_ID\""
mkdir -p "$CACHE/clang-cache" "$CACHE/swift-cache" "$CACHE/spm-cache" "$ROOT/dist"
export CLANG_MODULE_CACHE_PATH="$CACHE/clang-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$CACHE/swift-cache"
"$ROOT/scripts/sync-assets.sh"

cargo build --manifest-path "$ROOT/Cargo.toml" --release --locked
swift build "${SWIFT_OPTIONS[@]}"
BIN_DIR="$(swift build "${SWIFT_OPTIONS[@]}" --show-bin-path)"
verify_toccata_macos_sdk "$BIN_DIR/toccata-studio" "$ROOT/target/release/toccata-core"
STAGING="$(mktemp -d "$ROOT/dist/.Toccata.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT
APP="$STAGING/$APP_NAME.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/toccata-studio" "$APP/Contents/MacOS/Toccata"
cp "$ROOT/target/release/toccata-core" "$APP/Contents/MacOS/toccata-core"
cp -R "$BIN_DIR/toccata-studio_toccata-studio.bundle" "$APP/Contents/Resources/"
cp "$PACKAGE/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp -R "$ROOT/shared/macos-localization/"*.lproj "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Toccata</string>
<key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
<key>CFBundleName</key><string>$APP_NAME</string>
<key>CFBundleDisplayName</key><string>$APP_NAME</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>zh-Hans</string></array>
<key>CFBundleShortVersionString</key><string>$TOCCATA_VERSION</string>
<key>CFBundleVersion</key><string>$TOCCATA_BUILD</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
<key>DTSDKName</key><string>macosx$TOCCATA_MACOS_SDK_VERSION</string>
<key>NSInputMonitoringUsageDescription</key><string>Toccata needs input monitoring to estimate keyboard activity, count key presses, and measure app activity. Key codes and activity records are stored only on this Mac.</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSSupportsAutomaticTermination</key><false/>
<key>NSSupportsSuddenTermination</key><false/>
</dict></plist>
PLIST
codesign --force --sign "$SIGN_IDENTITY" --identifier "$BUNDLE_ID" --requirements "$SIGN_REQUIREMENTS" "$APP/Contents/MacOS/toccata-core"
codesign --force --sign "$SIGN_IDENTITY" --requirements "$SIGN_REQUIREMENTS" "$APP"
codesign --verify --deep --strict "$APP"
rm -rf "$ROOT/dist/$APP_NAME.app"
mv "$APP" "$ROOT/dist/$APP_NAME.app"
echo "Built: $ROOT/dist/$APP_NAME.app"
