#!/bin/bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
CHECK_ROOT="$(mktemp -d "${TMPDIR:-/private/tmp}/HumanTrail-validation.XXXXXX")"
CHECK_ROOT="$(cd "$CHECK_ROOT" && pwd -P)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
SOURCES=("$PROJECT_ROOT"/*.swift)
for platform in macOS 'iOS Simulator'; do
    echo "Building Release for ${platform}…"
    if ! xcodebuild -project "$PROJECT_ROOT/HumanTrail.xcodeproj" -scheme HumanTrail -configuration Release \
        -destination "generic/platform=$platform" -derivedDataPath "$CHECK_ROOT/$platform" CODE_SIGNING_ALLOWED=NO \
        build > "$CHECK_ROOT/build-$platform.log" 2>&1; then
        tail -80 "$CHECK_ROOT/build-$platform.log"
        exit 1
    fi
done
for check in JournalLayoutChecks JournalProductionChecks JournalArchiveChecks JournalReadingChecks JournalInteractionChecks JournalBoardChecks JournalThreadChecks JournalTrashChecks JournalStorageChecks JournalSecurityChecks JournalPageChecks JournalPaginationChecks JournalViewportChecks JournalSuggestionChecks JournalProviderChecks JournalConnectionSyncChecks JournalDevicePairingChecks JournalExportChecks; do
    echo "Checking ${check}…"
    xcrun --sdk macosx swiftc -sdk "$(xcrun --sdk macosx --show-sdk-path)" -D EXPORT_CHECK -Onone -whole-module-optimization -parse-as-library -module-cache-path "$CHECK_ROOT/ModuleCache" \
        "${SOURCES[@]}" "$PROJECT_ROOT/Tests/$check.swift" \
        -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$PROJECT_ROOT/Tests/CheckInfo.plist" -o "$CHECK_ROOT/$check"
    if [ "$check" = JournalExportChecks ] || [ "$check" = JournalPageChecks ]; then
        "$CHECK_ROOT/$check" "$CHECK_ROOT/Exports"
    else
        "$CHECK_ROOT/$check"
    fi
done
echo "Release builds and all checks passed. Results: $CHECK_ROOT"
