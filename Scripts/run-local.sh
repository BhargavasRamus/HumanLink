#!/bin/bash
set -euo pipefail
BUILD_ONLY=false
if [ "${1:-}" = --build-only ]; then
    BUILD_ONLY=true
elif [ "$#" -gt 0 ]; then
    echo "Usage: $0 [--build-only]" >&2
    exit 2
fi
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
BUILD_ROOT="${HUMANTRAIL_LOCAL_BUILD_ROOT:-${TMPDIR:-/private/tmp}/HumanTrailLocal-build}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
mkdir -p "$BUILD_ROOT"
echo "Building HumanTrail Local…"
if ! xcodebuild -project "$PROJECT_ROOT/HumanTrail.xcodeproj" -scheme HumanTrail -configuration Debug \
    -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$BUILD_ROOT" \
    CODE_SIGNING_ALLOWED=NO ENABLE_DEBUG_DYLIB=NO PRODUCT_BUNDLE_IDENTIFIER=private.humantrail.local PRODUCT_NAME=HumanTrailLocal \
    INFOPLIST_KEY_CFBundleDisplayName='HumanTrail Local' INFOPLIST_KEY_HumanTrailICloudEnabled=NO \
    SWIFT_ACTIVE_COMPILATION_CONDITIONS='DEBUG LOCAL_DEVELOPMENT' \
    build > "$BUILD_ROOT/build.log" 2>&1; then
    tail -80 "$BUILD_ROOT/build.log"
    exit 1
fi
APP="$BUILD_ROOT/Build/Products/Debug/HumanTrailLocal.app"
# Finder metadata copied into build products prevents resource sealing. Remove
# only those two attributes from this generated bundle before signing it.
xattr -r -d com.apple.FinderInfo "$APP" 2>/dev/null || true
xattr -r -d com.apple.ResourceFork "$APP" 2>/dev/null || true
codesign --force --deep --options runtime --sign - --identifier private.humantrail.local "$APP"
codesign --verify --deep --strict "$APP"
if [ "$BUILD_ONLY" = true ]; then
    echo "Built $APP"
else
    echo "Opening $APP"
    open "$APP"
fi
