#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
WORKING_LOCATION="$(pwd)"

APPLICATION_NAME=Topi
PROJECT_NAME=Topi

BUILD_DIR="$WORKING_LOCATION/build"
DERIVED_DATA_PATH="$BUILD_DIR/DerivedDataApp"
STAGE_DIR="$BUILD_DIR/stage"
OUTPUT_APP_PATH="$STAGE_DIR/$APPLICATION_NAME.app"
PAYLOAD_DIR="$STAGE_DIR/Payload"
IPA_PATH="$BUILD_DIR/$APPLICATION_NAME.ipa"

# Remove any stray extra Mach-O binary inside a framework. iOS and sideloading
# tools expect exactly one executable per framework, matching CFBundleExecutable
sanitize_framework_binaries() {
    local app="$1"
    local fwdir="$app/Frameworks"
    [ -d "$fwdir" ] || return 0
    for fw in "$fwdir"/*.framework; do
        [ -d "$fw" ] || continue
        local exe
        exe="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$fw/Info.plist" 2>/dev/null)"
        [ -n "$exe" ] || continue
        for f in "$fw"/*; do
            [ -f "$f" ] || continue
            [ "$(basename "$f")" = "$exe" ] && continue
            if file "$f" 2>/dev/null | grep -q "Mach-O"; then
                echo "Removing stray binary $(basename "$f") from $(basename "$fw")"
                rm -f "$f"
            fi
        done
    done
}

mkdir -p "$BUILD_DIR"
mkdir -p "$STAGE_DIR"

cd "$BUILD_DIR"

XCODEBUILD_ACTION="${XCODEBUILD_ACTION:-build}"
if [ "${CLEAN_BUILD:-0}" = "1" ]; then
    XCODEBUILD_ACTION="clean build"
fi

# Optional version overrides, e.g. CURRENT_PROJECT_VERSION=42 ./build_ipa.sh
XCODE_VERSION_ARGS=()
if [ -n "${CURRENT_PROJECT_VERSION:-}" ]; then
    XCODE_VERSION_ARGS+=("CURRENT_PROJECT_VERSION=$CURRENT_PROJECT_VERSION")
fi
if [ -n "${MARKETING_VERSION:-}" ]; then
    XCODE_VERSION_ARGS+=("MARKETING_VERSION=$MARKETING_VERSION")
fi

# shellcheck disable=SC2086
# Empty arrays + `set -u` explode on macOS bash 3.2; expand only when populated.
xcodebuild -project "$WORKING_LOCATION/$PROJECT_NAME.xcodeproj" \
    -scheme "$APPLICATION_NAME" \
    -configuration Release \
    -derivedDataPath "$DERIVED_DATA_PATH" \
    -destination 'generic/platform=iOS' \
    $XCODEBUILD_ACTION \
    SKIP_SWIFTLINT=YES \
    CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGN_ENTITLEMENTS="" CODE_SIGNING_ALLOWED="NO" \
    ${XCODE_VERSION_ARGS[@]+"${XCODE_VERSION_ARGS[@]}"}

DD_APP_PATH="$DERIVED_DATA_PATH/Build/Products/Release-iphoneos/$APPLICATION_NAME.app"

if [ ! -d "$DD_APP_PATH" ]; then
    echo "Error: built app not found at $DD_APP_PATH"
    exit 1
fi

rm -rf "$OUTPUT_APP_PATH"
cp -r "$DD_APP_PATH" "$OUTPUT_APP_PATH"

# Strip any leftover duplicate/extra Mach-O binaries from embedded frameworks
sanitize_framework_binaries "$OUTPUT_APP_PATH"

codesign --remove "$OUTPUT_APP_PATH" || true
rm -rf "$OUTPUT_APP_PATH/_CodeSignature"
rm -rf "$OUTPUT_APP_PATH/embedded.mobileprovision"

rm -rf "$PAYLOAD_DIR"
mkdir -p "$PAYLOAD_DIR"
cp -r "$OUTPUT_APP_PATH" "$PAYLOAD_DIR/$APPLICATION_NAME.app"

if [ -f "$PAYLOAD_DIR/$APPLICATION_NAME.app/$APPLICATION_NAME" ]; then
    strip "$PAYLOAD_DIR/$APPLICATION_NAME.app/$APPLICATION_NAME"
fi

cd "$STAGE_DIR"
rm -f "$IPA_PATH"
zip -qr "$IPA_PATH" "Payload"

rm -rf "$PAYLOAD_DIR"

echo "IPA created at $IPA_PATH"
