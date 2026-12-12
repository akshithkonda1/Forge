#!/bin/sh
# Archive ForgeSwift for App Store Connect and export an uploadable IPA.
#
# Requires Xcode, an Apple Development team membership for L85K85Q7MB, and
# an App ID that already has the entitlements in ForgeSwift.entitlements
# (HealthKit, clinical records, MusicKit, the app group). Remote push and
# iCloud are not part of this build.
#
# The Dummy orchestra is stripped from this archive. ARIA stays on the
# on-device coach.

set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
ARCHIVE="$ROOT/build/ForgeSwift.xcarchive"
EXPORT="$ROOT/build/app-store"

xcodebuild \
  -project "$ROOT/ForgeSwift/ForgeSwift.xcodeproj" \
  -scheme ForgeSwift \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE" \
  archive \
  FORGE_DUMMY_ORCHESTRA_CONDITION=

xcodebuild \
  -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportPath "$EXPORT" \
  -exportOptionsPlist "$ROOT/ForgeSwift/ExportOptions.plist"

echo "Exported to $EXPORT"
