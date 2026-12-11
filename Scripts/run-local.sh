#!/bin/bash
set -euo pipefail
BUILD_ONLY=false
SIGNING_TEAM=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        --build-only) BUILD_ONLY=true; shift ;;
        --team)
            if [ "$#" -lt 2 ] || [[ ! "$2" =~ ^[A-Z0-9]{10}$ ]]; then
                echo "--team requires the 10-character Personal Team or developer Team ID from Xcode." >&2
                exit 2
            fi
            SIGNING_TEAM="$2"; shift 2 ;;
        *) echo "Usage: $0 [--build-only] [--team TEAMID]" >&2; exit 2 ;;
    esac
done
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
BUILD_KEY="$(printf '%s' "$PROJECT_ROOT" | shasum -a 256)"
BUILD_KEY="${BUILD_KEY%% *}"
BUILD_ROOT="${HUMANTRAIL_LOCAL_BUILD_ROOT:-${TMPDIR:-/private/tmp}/HumanTrailLocal-${BUILD_KEY:0:12}}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
mkdir -p "$BUILD_ROOT"
SIGNING_ARGS=(CODE_SIGNING_ALLOWED=NO INFOPLIST_KEY_HumanTrailAISharingEnabled=NO)
if [ -n "$SIGNING_TEAM" ]; then
    SIGNING_ARGS=(-xcconfig "$PROJECT_ROOT/Trial.xcconfig" DEVELOPMENT_TEAM="$SIGNING_TEAM" -allowProvisioningUpdates)
fi
echo "Building HumanTrail Local…"
if ! xcodebuild -project "$PROJECT_ROOT/HumanTrail.xcodeproj" -scheme HumanTrail -configuration Debug \
    -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$BUILD_ROOT" \
    "${SIGNING_ARGS[@]}" ENABLE_DEBUG_DYLIB=NO PRODUCT_BUNDLE_IDENTIFIER=private.humantrail.local PRODUCT_NAME=HumanTrailLocal \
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
if [ -z "$SIGNING_TEAM" ]; then
    codesign --force --deep --options runtime --sign - --identifier private.humantrail.local "$APP"
fi
codesign --verify --deep --strict "$APP"
if [ "$BUILD_ONLY" = true ]; then
    echo "Built $APP"
else
    echo "Opening $APP"
    open "$APP"
fi
