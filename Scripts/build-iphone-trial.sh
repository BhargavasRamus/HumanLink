#!/bin/bash
set -euo pipefail
if [ "$#" -ne 2 ] || [ "$1" != --team ] || [[ ! "$2" =~ ^[A-Z0-9]{10}$ ]]; then
    echo "Usage: $0 --team TEAMID (find your free Personal Team in Xcode > Settings > Accounts)" >&2
    exit 2
fi
SIGNING_TEAM="$2"
TRIAL_BUILD_VERSION="${HUMANTRAIL_TRIAL_BUILD_VERSION:-1}"
if [[ ! "$TRIAL_BUILD_VERSION" =~ ^[0-9]+([.][0-9]+){0,2}$ ]]; then
    echo "HUMANTRAIL_TRIAL_BUILD_VERSION must be a numeric bundle build version." >&2
    exit 2
fi
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
BUILD_KEY="$(printf '%s' "$PROJECT_ROOT" | shasum -a 256)"
BUILD_KEY="${BUILD_KEY%% *}"
BUILD_ROOT="${HUMANTRAIL_IPHONE_BUILD_ROOT:-${TMPDIR:-/private/tmp}/HumanTrail-iPhone-trial-${BUILD_KEY:0:12}}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
mkdir -p "$BUILD_ROOT"
if ! xcodebuild -project "$PROJECT_ROOT/HumanTrail.xcodeproj" -scheme HumanTrail -configuration Debug \
    -destination 'generic/platform=iOS' -derivedDataPath "$BUILD_ROOT" \
    -xcconfig "$PROJECT_ROOT/Trial.xcconfig" DEVELOPMENT_TEAM="$SIGNING_TEAM" CURRENT_PROJECT_VERSION="$TRIAL_BUILD_VERSION" \
    -allowProvisioningUpdates \
    build > "$BUILD_ROOT/build.log" 2>&1; then
    tail -80 "$BUILD_ROOT/build.log"
    exit 1
fi
APP="$BUILD_ROOT/Build/Products/Debug-iphoneos/HumanTrail.app"
# A successful compilation alone does not prove a trusted device signature.
codesign --verify --deep --strict "$APP"
echo "Built $APP"
echo "Install from Xcode's Devices and Simulators window. Use the same Apple Account and iCloud Passwords & Keychain on both devices."
