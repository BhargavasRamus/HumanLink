#!/bin/bash
set -euo pipefail
if [ "$#" -ne 2 ] || [ "$1" != --team ] || [[ ! "$2" =~ ^[A-Z0-9]{10}$ ]]; then
    echo "Usage: $0 --team TEAMID (find your free Personal Team in Xcode > Settings > Accounts)" >&2
    exit 2
fi
SIGNING_TEAM="$2"
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
BUILD_ROOT="${HUMANTRAIL_IPHONE_BUILD_ROOT:-${TMPDIR:-/private/tmp}/HumanTrail-iPhone-trial}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
mkdir -p "$BUILD_ROOT"
if ! xcodebuild -project "$PROJECT_ROOT/HumanTrail.xcodeproj" -scheme HumanTrail -configuration Debug \
    -destination 'generic/platform=iOS' -derivedDataPath "$BUILD_ROOT" \
    -xcconfig "$PROJECT_ROOT/Trial.xcconfig" DEVELOPMENT_TEAM="$SIGNING_TEAM" -allowProvisioningUpdates \
    build > "$BUILD_ROOT/build.log" 2>&1; then
    tail -80 "$BUILD_ROOT/build.log"
    exit 1
fi
APP="$BUILD_ROOT/Build/Products/Debug-iphoneos/HumanTrail.app"
# A successful compilation alone does not prove a trusted device signature.
codesign --verify --deep --strict "$APP"
echo "Built $APP"
echo "Install from Xcode's Devices and Simulators window. Use the same Apple Account and iCloud Passwords & Keychain on both devices."
