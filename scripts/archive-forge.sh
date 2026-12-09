#!/usr/bin/env bash
#
# Archive ForgeSwift and export an App Store Connect IPA.
#
# Uses ForgeSwift/ExportOptions.plist (method app-store-connect, team
# L85K85Q7MB, automatic signing). Signing uses the Apple account on this Mac;
# -allowProvisioningUpdates lets Xcode create or download the profiles the
# archive and export need instead of failing on a Mac that has none cached.
# CI does not run this script. Output lands in build/, which is gitignored.
#
# The repo entitlement aps-environment stays "development" so local debug push
# still works. Xcode rewrites it to production on an App Store archive. This
# script checks the exported app and exits 1 if the IPA is still development.
# The IPA is left in place either way.

set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"

archive="$root/build/ForgeSwift.xcarchive"
export_dir="$root/build/export"
plist="$root/ForgeSwift/ExportOptions.plist"

rm -rf "$archive" "$export_dir"

xcodebuild \
    -project ForgeSwift/ForgeSwift.xcodeproj \
    -scheme ForgeSwift \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -archivePath "$archive" \
    -allowProvisioningUpdates \
    archive

xcodebuild \
    -exportArchive \
    -archivePath "$archive" \
    -exportPath "$export_dir" \
    -exportOptionsPlist "$plist" \
    -allowProvisioningUpdates

ipa=$(find "$export_dir" -name '*.ipa' -print -quit)
if [[ -z "$ipa" ]]; then
    echo "export finished but no IPA was written in $export_dir" >&2
    exit 1
fi

inspect=$(mktemp -d)
trap 'rm -rf "$inspect"' EXIT
unzip -q "$ipa" -d "$inspect"
app=$(find "$inspect/Payload" -name '*.app' -maxdepth 1 -print -quit)
entitlements=$(codesign -d --entitlements :- "$app" 2>/dev/null || true)

echo "IPA: $ipa"
if grep -q '<key>aps-environment</key>' <<<"$entitlements" && grep -A1 '<key>aps-environment</key>' <<<"$entitlements" | grep -q '<string>production</string>'; then
    echo "aps-environment: production"
    exit 0
fi

echo "aps-environment is not production. Do not upload this IPA for TestFlight." >&2
echo "$entitlements" >&2
exit 1
